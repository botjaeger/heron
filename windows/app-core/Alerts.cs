namespace Heron.Core;

internal sealed record FiredAlert(string Title, string Body, Section Section);

/// <summary>Decides when a rule for this PC fires: once when it held for its time, then only after the value
/// was good again and ten minutes passed. The caller gives the time.</summary>
internal sealed class AlertEngine
{
    private static readonly TimeSpan Cooldown = TimeSpan.FromMinutes(10);

    public static IReadOnlyList<Rule> Defaults { get; } =
    [
        new("cpu", RuleMetric.CpuLoad, 90, 60, null, true),
        new("memory", RuleMetric.MemoryUsed, 90, 60, null, true),
        new("disk", RuleMetric.DiskFree, 10, 0, "C:", true),
        new("battery", RuleMetric.Battery, 10, 0, null, true),
    ];

    private readonly Dictionary<string, DateTimeOffset> _since = [], _fired = [];
    private readonly HashSet<string> _armed = [];
    private readonly Dictionary<string, Rule> _rules = [];
    private DateTimeOffset? _last;

    /// <summary>A rule on programs holds now: its text will name the program that uses the most.</summary>
    public bool WantsProcesses => _since.Keys.Any(id => _rules[id].Metric is RuleMetric.CpuLoad or RuleMetric.MemoryUsed);

    /// <param name="gap">After a longer pause (sleep), "for 1 min" starts again.</param>
    /// <param name="cooldown">False: a rule fires each time its value goes over the limit again.</param>
    public IReadOnlyList<FiredAlert> Evaluate(IReadOnlyList<Rule> rules, Snapshot s, TimeSpan gap, bool cooldown = true)
    {
        var now = s.At;
        if (_last is { } last && (now - last > gap || now < last)) _since.Clear();
        _last = now;
        foreach (var id in _rules.Keys.Except(rules.Select(r => r.Id)).ToList()) Forget(id);
        List<FiredAlert> fired = [];
        foreach (var rule in rules)
        {
            // A changed limit is a new rule.
            if (_rules.TryGetValue(rule.Id, out var was) && was with { On = rule.On } != rule) Forget(rule.Id);
            _rules[rule.Id] = rule;
            if (!rule.On || Value(rule, s) is not { } value) { _since.Remove(rule.Id); continue; }
            if (IsBelow(rule.Metric) ? value >= rule.Threshold : value <= rule.Threshold)
            {
                _since.Remove(rule.Id);
                _armed.Add(rule.Id);
                continue;
            }
            _since.TryAdd(rule.Id, now);
            var ready = !_fired.TryGetValue(rule.Id, out var before)
                // Before now: the clock was set back, so the time that passed is not known.
                || _armed.Contains(rule.Id) && (!cooldown || now - before >= Cooldown || now < before);
            if (!ready || now - _since[rule.Id] < TimeSpan.FromSeconds(rule.Seconds)) continue;
            _fired[rule.Id] = now;
            _armed.Remove(rule.Id);
            fired.Add(new(Heading(rule, value), Body(rule, value, s), SectionOf(rule.Metric)));
        }
        return fired;
    }

    private void Forget(string id) { _since.Remove(id); _fired.Remove(id); _armed.Remove(id); _rules.Remove(id); }

    private static bool IsBelow(RuleMetric m) => m is RuleMetric.DiskFree or RuleMetric.Battery;

    public static Section SectionOf(RuleMetric m) => m switch
    {
        RuleMetric.CpuLoad => Section.Cpu,
        RuleMetric.GpuLoad => Section.Gpu,
        RuleMetric.MemoryUsed => Section.Memory,
        RuleMetric.DiskFree => Section.Disk,
        _ => Section.Battery,
    };

    /// <summary>The value in the unit of the threshold: %, or GB as File Explorer counts them.</summary>
    private static double? Value(Rule rule, Snapshot s) => rule.Metric switch
    {
        RuleMetric.CpuLoad => s.Cpu?.Percent,
        RuleMetric.GpuLoad => s.Gpu?.Percent,
        RuleMetric.MemoryUsed => s.Memory is { } m ? 100.0 * m.Used / m.Total : null,
        RuleMetric.DiskFree => Drive(rule, s) is { } v ? (double)v.Free / Text.DiskGigabyte : null,
        _ => s.Battery?.Percent,
    };

    private static VolumeReading? Drive(Rule rule, Snapshot s) =>
        rule.Volume is null ? s.Disk?.System() : s.Disk?.Volumes.FirstOrDefault(v => v.Name.Equals(rule.Volume, StringComparison.OrdinalIgnoreCase));

    /// <summary>"CPU load above 90% for 1 min", "Drive C: below 10 GB free".</summary>
    public static string Title(Rule rule)
    {
        var held = rule.Seconds <= 0 ? "" : rule.Seconds % 60 == 0 ? $" for {rule.Seconds / 60} min" : $" for {rule.Seconds} s";
        return rule.Metric switch
        {
            RuleMetric.DiskFree => $"{(rule.Volume is { } v ? $"Drive {v}" : "System drive")} below {Number(rule.Threshold)} GB free{held}",
            RuleMetric.Battery => $"Battery below {Number(rule.Threshold)}%{held}",
            _ => $"{Name(rule.Metric)} above {Number(rule.Threshold)}%{held}",
        };
    }

    /// <summary>The reading of a rule: "45%", "341 GB free".</summary>
    public static string? Now(Rule rule, Snapshot s) => Value(rule, s) is not { } value ? null
        : rule.Metric == RuleMetric.DiskFree ? $"{Text.DiskBytes(Drive(rule, s)!.Free)} free" : Text.Percent(value);

    private static string Name(RuleMetric m) => m switch
    {
        RuleMetric.CpuLoad => "CPU load",
        RuleMetric.GpuLoad => "GPU load",
        _ => "Memory used",
    };

    private static string Number(double value) => value.ToString("0.#", System.Globalization.CultureInfo.InvariantCulture);
    private static string Gigabytes(double value) => Text.DiskBytes((ulong)(value * Text.DiskGigabyte));

    private static string Heading(Rule rule, double value) => rule.Metric switch
    {
        RuleMetric.DiskFree => $"Drive {rule.Volume ?? ""}".TrimEnd() + $" almost full · {Gigabytes(value)} free",
        RuleMetric.Battery => $"Battery low · {Text.Percent(value)}",
        _ => $"{Name(rule.Metric)} high · {Text.Percent(value)}",
    };

    private static string Body(Rule rule, double value, Snapshot s)
    {
        var limit = $"Above {Number(rule.Threshold)}%{(rule.Seconds > 0 ? $" for {Spoken(rule.Seconds)}" : "")}.";
        switch (rule.Metric)
        {
            case RuleMetric.CpuLoad:
                var top = s.Processes.Where(p => p.CpuPercent > 0).MaxBy(p => p.CpuPercent);
                return limit + (top is null ? "" : $" Using the most: {top.Name} at {Text.Percent(top.CpuPercent!.Value)} of CPU.");
            case RuleMetric.MemoryUsed:
                var most = s.Processes.MaxBy(p => p.Bytes);
                return $"{Text.Of(Text.Bytes(s.Memory!.Used), Text.Bytes(s.Memory.Total))} in use."
                    + (most is null ? "" : $" Using the most: {most.Name} at {Text.Bytes(most.Bytes)}.");
            case RuleMetric.DiskFree:
                return $"{Gigabytes(value)} left on {rule.Volume ?? "the system drive"}. Empty the Recycle Bin or move large files to another drive.";
            case RuleMetric.Battery:
                if (s.Battery!.Charging) return "Charging now.";
                return (s.Battery.Left is { TotalMinutes: >= 1 } left ? $"About {Text.Minutes(left)} left. " : "") + "Connect the charger.";
            default: return limit;
        }
    }

    private static string Spoken(int seconds) => seconds switch
    {
        60 => "1 minute",
        1 => "1 second",
        _ => seconds % 60 == 0 ? $"{seconds / 60} minutes" : $"{seconds} seconds",
    };
}

internal static class Volumes
{
    /// <summary>The drive that the overview shows: C:, or the first one.</summary>
    public static VolumeReading? System(this DiskReading disk) => disk.Volumes.FirstOrDefault(v => v.Name == "C:") ?? disk.Volumes.FirstOrDefault();
}
