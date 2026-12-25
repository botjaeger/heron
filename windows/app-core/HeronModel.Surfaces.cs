namespace Heron.Core;

/// <summary>The names of the graphs in the history.</summary>
internal static class Graph
{
    public const string Cpu = "cpu", Gpu = "gpu", Memory = "memory", Download = "download", Upload = "upload",
        DiskRead = "diskRead", DiskWrite = "diskWrite", Battery = "battery";
    public static string Processor(int number) => $"cpu:{number}";
    public static string Ai(AiLine line) => $"ai:{line.Id}";
}

// What each surface shows of the hardware. One reading has one text: the cards, the details, the home page
// and the tray all take it from here.
public sealed partial class HeronModel
{
    private double Now => Text.Seconds(_time.GetUtcNow());
    private Style Style => Style.Of(_system, _time);

    public bool HasReadings => _snapshot is not null;

    private static double Share(MemoryReading m) => 100.0 * m.Used / m.Total;
    private static double Share(VolumeReading v) => 100.0 * (v.Total - v.Free) / v.Total;

    private string? Uptime => _snapshot?.Uptime is { } up ? $"up {Text.Uptime(up)}" : null;

    public PcSummary Pc => new(_pcName, Join(
        _snapshot?.Cpu is { } c ? $"{c.Logical} threads" : null, _snapshot?.Memory is { } m ? Text.Bytes(m.Total) : null), Uptime);

    private static string? Join(params string?[] parts) => string.Join(" · ", parts.Where(p => p is not null)) is { Length: > 0 } text ? text : null;

    // MARK: Warnings

    private Level LevelOf(Section section) => section switch
    {
        Section.Cpu when _snapshot?.Cpu is not null && Text.IsBusy(_history.LowestLastMinute(Graph.Cpu)) => Level.Warning,
        Section.Gpu when _snapshot?.Gpu is not null && Text.IsBusy(_history.LowestLastMinute(Graph.Gpu)) => Level.Warning,
        Section.Disk when _snapshot?.Disk?.System() is { } v && Text.IsNearlyFull(v) => Level.Warning,
        Section.Battery when _snapshot?.Battery is { } b && Text.IsLow(b) => Level.Warning,
        Section.Ai when AiLines.Count > 0 => AiLines.Max(l => l.Level),
        _ => Level.Normal,
    };

    /// <summary>What needs a look, the worst first. A hidden section does not count: the user cannot see it.</summary>
    private List<(string Text, Level Level)> Problems()
    {
        List<(string, Level)> found = [];
        foreach (var section in _settings.Order.Except(_settings.Hidden))
        {
            if (LevelOf(section) is not (> Level.Normal and var level)) continue;
            if (section == Section.Ai) found.AddRange(AiLines.Where(l => l.Level > Level.Normal).Select(l => ($"{l.Short} {l.Value}", l.Level)));
            else found.Add((section switch
            {
                Section.Cpu => "CPU is busy",
                Section.Gpu => "GPU is busy",
                Section.Disk => $"{_snapshot!.Disk!.System()!.Name} is nearly full",
                _ => "Battery is low",
            }, level));
        }
        return [.. found.OrderByDescending(p => p.Item2)];
    }

    private (string Text, Level Level) Status() => Problems() switch
    {
        [] => (HasReadings ? "All good" : "", Level.Normal),
        [var one] => one,
        var all => ($"{all.Count} need a look", all[0].Level),
    };

    // MARK: Overview

    public Overview Overview
    {
        get
        {
            var (status, level) = Status();
            return new(_pcName, Uptime, status, level, HasReadings
                ? [.. _settings.Order.Except(_settings.Hidden).Select(Card).OfType<Card>()] : []);
        }
    }

    private Card? Card(Section section)
    {
        if (section == Section.Ai) return AiCard();
        if (Numbers(section) is not { } n) return null;
        return new(section, Title(section), n.Card, n.Fraction, section == Section.Cpu ? _history.Bars(Graph.Cpu, _snapshot!.At) : null,
            n.FootLeft, n.FootRight, [], LevelOf(section));
    }

    private static string Title(Section section) => section switch
    {
        Section.Cpu => "CPU",
        Section.Gpu => "GPU",
        Section.Ai => "AI usage",
        _ => section.ToString(),
    };

    /// <summary>Hero is the one number of the section; Short is it with its name, for the tooltip.</summary>
    private sealed record Texts(
        Figure Card, double? Fraction, string? FootLeft, string? FootRight, string Hero, string HeroNote, string? Tile, string Short);

    private Texts? Numbers(Section section)
    {
        var s = _snapshot;
        switch (section)
        {
            case Section.Cpu when s?.Cpu is { } c:
                var cpu = Text.Percent(c.Percent);
                return new(Text.Figure(cpu), c.Percent / 100, $"{c.Logical} logical processors", c.Ghz is { } ghz ? Text.Gigahertz(ghz) : null,
                    cpu, "all cores", Threads(c), $"CPU {cpu}");
            case Section.Gpu when s?.Gpu is { } g:
                var gpu = Text.Percent(g.Percent);
                var used = GpuMemory(g);
                return new(Text.Figure(gpu), g.Percent / 100, g.Name, used, gpu, "busiest engine", used is null ? g.Name : $"{used} memory", $"GPU {gpu}");
            case Section.Memory when s?.Memory is { } m:
                var share = Text.Percent(Share(m));
                var (inUse, total) = (Text.Bytes(m.Used), Text.Bytes(m.Total));
                return new(Text.Figure(Text.Of(inUse, total, " / ")), Share(m) / 100, Committed(m) is { } committed ? $"Committed {committed}" : null, $"{share} used",
                    share, Text.Of(inUse, total), Text.Of(inUse, total), $"Memory {share}");
            case Section.Network when s?.Network is { } n:
                var (down, up) = (NetRate(n.DownPerSecond), NetRate(n.UpPerSecond));
                var figure = Text.Figure(down);
                return new(figure with { Value = $"↓ {figure.Value}" }, null, n.Name, $"↑ {up}", down, "download", $"↑ {up} · {n.Name}", $"↓ {down} ↑ {up}");
            case Section.Disk when s?.Disk is { } d && d.System() is { } v:
                var (taken, size, free) = (Text.DiskBytes(v.Total - v.Free), Text.DiskBytes(v.Total), Text.DiskBytes(v.Free));
                return new(Text.Figure(Text.Of(taken, size)), Share(v) / 100,
                    Join(d.ReadPerSecond is { } r ? $"Read {Text.Rate(r)}" : null, d.WritePerSecond is { } w ? $"Write {Text.Rate(w)}" : null),
                    $"{free} free", free, $"free on {v.Name}", $"free of {size}", $"{v.Name} {free} free");
            case Section.Battery when s?.Battery is { } b:
                var charge = Text.Percent(b.Percent);
                var left = Left(b);
                var health = b.HealthPercent is { } h ? Text.Percent(h) : null;
                return new(Text.Figure(charge), b.Percent / 100, left is null ? Power(b) : $"About {left} left", health is null ? null : $"Health {health}",
                    charge, left is null ? Power(b).ToLowerInvariant() : $"{left} left",
                    Join(left is null ? Power(b) : $"{left} left", health is null ? null : $"health {health}"), $"Battery {charge}");
            default: return null;
        }
    }

    private string NetRate(double bytesPerSecond) => Text.Rate(bytesPerSecond, _settings.NetworkInBits);

    private static string Threads(CpuReading c) => c.Cores is { } cores ? $"{cores} cores · {c.Logical} threads" : $"{c.Logical} threads";

    private static string? GpuMemory(GpuReading g) => (g.MemoryUsed, g.MemoryTotal) switch
    {
        ({ } used, { } total) => Text.Of(Text.Bytes(used), Text.Bytes(total)),
        ({ } used, null) => Text.Bytes(used),
        _ => null,
    };

    private static string? Committed(MemoryReading m) =>
        m is { CommitUsed: { } used, CommitLimit: { } limit } ? Text.Of(Text.Bytes(used), Text.Bytes(limit)) : null;

    private static string Power(BatteryReading b) => b.Charging ? "Charging" : b.PluggedIn ? "Plugged in" : "On battery";

    /// <summary>Windows can keep an old time for a short while after the charger is connected.</summary>
    private static string? Left(BatteryReading b) => b is { PluggedIn: false, Charging: false, Left: { TotalMinutes: >= 1 } left } ? Text.Minutes(left) : null;

    // MARK: Details

    public Detail? Detail(Section section, TimeSpan span)
    {
        if (section == Section.Ai) return AiDetail(span);
        if (Numbers(section) is not { } n) return null;
        var s = _snapshot!;
        List<Row> rows = [];
        void Row(string key, string? value, Level level = Level.Normal) { if (value is not null) rows.Add(new(key, value, level)); }
        string? subtitle = null;
        Chart? chart = null;
        IReadOnlyList<ProcessRow> processes = [];
        IReadOnlyList<ProcessorView> processors = [];
        switch (section)
        {
            case Section.Cpu:
                subtitle = Threads(s.Cpu!);
                chart = ShareChart(span, "CPU", Graph.Cpu);
                Row("Processor", s.Cpu!.Name);
                Row("Speed", n.FootRight);
                processors = [.. (s.Cpu.Loads ?? []).Select((load, i) =>
                    new ProcessorView($"CPU {i}", Text.Percent(load), load / 100, ShareChart(span, $"CPU {i}", Graph.Processor(i))))];
                processes = Top(p => p.CpuPercent is >= 0.5 and var c ? c : null, Text.Percent);
                break;
            case Section.Gpu:
                subtitle = s.Gpu!.Name ?? "Graphics card";
                chart = ShareChart(span, "GPU", Graph.Gpu);
                Row("Dedicated memory", n.FootRight);
                break;
            case Section.Memory:
                var m = s.Memory!;
                subtitle = $"{Text.Bytes(m.Total)} installed";
                chart = ShareChart(span, "Memory", Graph.Memory);
                Row("In use", Text.Bytes(m.Used));
                Row("Cached", m.Cached is { } cached ? Text.Bytes(cached) : null);
                Row("Free", m.Cached <= m.Total - m.Used ? Text.Bytes(m.Total - m.Used - m.Cached.Value) : null);
                Row("Committed", Committed(m));
                processes = Top(p => p.Bytes > 0 ? p.Bytes : null, v => Text.Bytes((ulong)v));
                break;
            case Section.Network:
                var net = s.Network!;
                subtitle = net.Name;
                chart = RateChart(span, NetRate, ("Download", Graph.Download), ("Upload", Graph.Upload));
                Row("Download", n.Hero);
                Row("Upload", NetRate(net.UpPerSecond));
                Row("Since Heron started", $"↓ {Text.Bytes((ulong)_received)} · ↑ {Text.Bytes((ulong)_sent)}");
                Row("Interface", net.Name);
                Row("Adapter", net.Adapter);
                break;
            case Section.Disk:
                var d = s.Disk!;
                subtitle = d.Volumes.Count == 1 ? "1 volume" : $"{d.Volumes.Count} volumes";
                chart = RateChart(span, v => Text.Rate(v), ("Read", Graph.DiskRead), ("Write", Graph.DiskWrite));
                foreach (var v in d.Volumes)
                    Row(v.Label is { } label ? $"{label} ({v.Name})" : v.Name, $"{Text.DiskBytes(v.Free)} free of {Text.DiskBytes(v.Total)}",
                        Text.IsNearlyFull(v) ? Level.Warning : Level.Normal);
                Row("Read", d.ReadPerSecond is { } read ? Text.Rate(read) : null);
                Row("Write", d.WritePerSecond is { } write ? Text.Rate(write) : null);
                break;
            case Section.Battery:
                var b = s.Battery!;
                subtitle = Power(b);
                chart = ShareChart(span, "Battery", Graph.Battery);
                Row("Power", Power(b));
                Row("Time left", Left(b));
                Row("Health", b.HealthPercent is { } health ? Text.Percent(health) : null);
                Row("Charge cycles", b.Cycles?.ToString(System.Globalization.CultureInfo.InvariantCulture));
                break;
        }
        return new(section, Title(section), subtitle, Text.Figure(n.Hero), n.HeroNote, chart, rows, processes, LevelOf(section)) { Processors = processors };
    }

    /// <summary>The five programs that use the most; the first one fills the bar.</summary>
    private IReadOnlyList<ProcessRow> Top(Func<ProcessUse, double?> value, Func<double, string> text)
    {
        var top = _snapshot!.Processes.Select(p => (Process: p, Value: value(p) ?? 0)).Where(p => p.Value > 0)
            .OrderByDescending(p => p.Value).ThenBy(p => p.Process.Name, StringComparer.Ordinal).Take(5).ToList();
        return [.. top.Select(p => new ProcessRow(
            p.Process.Count > 1 ? $"{p.Process.Name} ({p.Process.Count})" : p.Process.Name, text(p.Value), p.Value / top[0].Value))];
    }

    // MARK: Charts

    private Chart? ShareChart(TimeSpan span, string name, string graph) =>
        Chart(span, [(name, graph)], 0.01, _ => 1, v => Text.Percent(v * 100));

    private Chart? RateChart(TimeSpan span, Func<double, string> text, params (string, string)[] graphs) => Chart(span, graphs, 1, RoundTop, text);

    private Chart? Chart(TimeSpan span, (string Name, string Graph)[] graphs, double scale, Func<double, double> top, Func<double, string> text)
    {
        var series = graphs.Select(g => new Series(g.Name, [.. _history.Points(g.Graph, span, _time.GetUtcNow()).Select(p => p with { Value = p.Value * scale })]))
            .Where(s => s.Points.Count > 0).ToList();
        if (series.Count == 0) return null;
        var start = span < TimeSpan.FromHours(1) ? $"{span.TotalMinutes:0} min ago" : $"{span.TotalHours:0} h ago";
        return new(series, top(series.Max(s => s.Points.Max(p => p.Value ?? 0))), start, "Now", text);
    }

    /// <summary>1, 2 or 5 and zeros, above the highest rate. Not under 100 KB/s: noise is no peak.</summary>
    private static double RoundTop(double highest)
    {
        double top = 100_000;
        for (var i = 0; top < highest; i++) top *= i % 3 == 1 ? 2.5 : 2;
        return top;
    }

    // MARK: Home and tray

    public Home Home
    {
        get
        {
            var (status, level) = Status();
            var cpu = Numbers(Section.Cpu);
            var sentence = Join(cpu is null ? null : $"CPU at {cpu.Hero}",
                _snapshot?.Memory is { } m ? $"{Text.Bytes(m.Total - m.Used)} of memory free" : null,
                Numbers(Section.Disk) is { } disk ? $"{disk.Hero} {disk.HeroNote}" : null) ?? "";
            Section[] tiles = [Section.Cpu, Section.Gpu, Section.Memory, Section.Disk, Section.Network, Section.Battery];
            return new(status, sentence, level, cpu is null ? null : ShareChart(History.Fine, "CPU", Graph.Cpu),
                cpu is null ? [] : [$"CPU {cpu.Hero} now", "Last 10 min"], [.. tiles.Select(Tile).OfType<Card>()]);
        }
    }

    private Card? Tile(Section section)
    {
        if (Numbers(section) is not { } n) return null;
        var title = section switch { Section.Cpu => "Processor", Section.Gpu => "Graphics", Section.Disk => "Storage", _ => Title(section) };
        // The network has no full scale: its bar is a part of the highest rate in the last 10 minutes.
        var fraction = section == Section.Network && RateChart(History.Fine, NetRate, ("Download", Graph.Download)) is { } chart
            ? _snapshot!.Network!.DownPerSecond / chart.Max : n.Fraction;
        return new(section, title, Text.Figure(n.Hero), fraction, null, n.Tile, null, [], LevelOf(section))
        {
            // The bar of a disk is its used space, and that has no history.
            Spark = section switch
            {
                Section.Cpu => ShareChart(History.Fine, title, Graph.Cpu),
                Section.Gpu => ShareChart(History.Fine, title, Graph.Gpu),
                Section.Memory => ShareChart(History.Fine, title, Graph.Memory),
                Section.Network => RateChart(History.Fine, NetRate, ("Download", Graph.Download)),
                Section.Battery => ShareChart(History.Fine, title, Graph.Battery),
                _ => null,
            },
        };
    }

    public Tray Tray
    {
        get
        {
            var first = AiLines.FirstOrDefault();
            var (text, level) = _settings.TrayIcon switch
            {
                TrayIcon.Cpu => (Numbers(Section.Cpu)?.Hero, LevelOf(Section.Cpu)),
                TrayIcon.Memory => (Numbers(Section.Memory)?.Hero, LevelOf(Section.Memory)),
                TrayIcon.Ai => (first is null ? null : Text.Percent(first.Left * 100), first?.Level ?? Level.Normal),
                _ => (null, Level.Normal),
            };
            // The Heron icon stands for all of them.
            if (text is null) level = Status().Level;
            // Windows cuts a tooltip after 127 characters: leave out the last parts whole.
            var tooltip = "Heron";
            foreach (var part in _settings.Tooltip.Select(s => s == Section.Ai ? first is null ? null : $"{first.Short} {first.Value}" : Numbers(s)?.Short))
            {
                if (part is not null && tooltip.Length + part.Length + 3 <= 127) tooltip += $" · {part}";
            }
            return new(text?.TrimEnd('%'), _settings.RedWarnings ? level : Level.Normal, tooltip);
        }
    }
}
