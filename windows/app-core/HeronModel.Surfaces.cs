namespace Heron.Core;

/// <summary>The names of the graphs in the history.</summary>
internal static class Graph
{
    public const string Cpu = "cpu", CpuUser = "cpuUser", CpuSystem = "cpuSystem", Gpu = "gpu", GpuMemory = "gpuMemory", Memory = "memory",
        Cached = "memoryCached", Committed = "memoryCommitted", Download = "download", Upload = "upload",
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

    /// <summary>The time that the graphs of the overview show.</summary>
    private const int CardBars = 60;

    public PcSummary Pc => new(_pcName, Join(
        _snapshot?.Cpu is { } c ? $"{c.Logical} threads" : null, _snapshot?.Memory is { } m ? Text.Bytes(m.Total) : null), Uptime);

    private static string? Join(params string?[] parts) => string.Join(" · ", parts.Where(p => p is not null)) is { Length: > 0 } text ? text : null;

    // MARK: Warnings

    private Level LevelOf(Section section) => section switch
    {
        Section.Cpu when _snapshot?.Cpu is not null && Text.IsBusy(_history.LowestLastMinute(Graph.Cpu)) => Level.Warning,
        Section.Gpu when _snapshot?.Gpu is not null && Text.IsBusy(_history.LowestLastMinute(Graph.Gpu)) => Level.Warning,
        Section.Disk when FullDrives.Count > 0 => Level.Warning,
        Section.Battery when _snapshot?.Battery is { } b && Text.IsLow(b) => Level.Warning,
        Section.Ai when AiLines.Count > 0 => AiLines.Max(l => l.Level),
        _ => Level.Normal,
    };

    /// <summary>The parts of this PC that need a look. A hidden section does not count: the user cannot see it.</summary>
    private List<(Section Section, string Text)> Problems(IReadOnlyList<Section> hidden) => [.. _settings.Order.Except(hidden)
        .Where(s => s != Section.Ai && LevelOf(s) > Level.Normal).Select(s => (s, s switch
        {
            Section.Cpu => "CPU busy for a minute",
            Section.Gpu => "GPU busy for a minute",
            Section.Disk => FullText,
            _ => "Battery low",
        }))];

    // MARK: Overview

    public Overview Overview
    {
        get
        {
            // The AI limits have their own pill, on their card.
            var problems = Problems(_settings.Hidden);
            var status = !HasReadings ? "" : problems.Count == 0 ? AllNormal : problems[0].Text;
            return new(_pcName, Uptime, status, Math.Max(0, problems.Count - 1), problems.Count > 0 ? Level.Warning : Level.Normal, HasReadings
                ? [.. _settings.Order.Except(_settings.Hidden).Select(Card).OfType<Card>()] : []);
        }
    }

    private const string AllNormal = "All normal";

    private Card? Card(Section section)
    {
        if (section == Section.Ai) return AiCard();
        if (Numbers(section) is not { } n) return null;
        var s = _snapshot!;
        var card = new Card(section, Title(section), Text.Figure(n.Hero), n.Fraction, null, null, LevelOf(section));
        var span = _settings.GraphTime;
        switch (section)
        {
            case Section.Cpu:
                var now = _time.GetUtcNow();
                var system = _history.Parts(Graph.CpuSystem, span, CardBars, now);
                return card with
                {
                    Fraction = null, Note = CpuNote(s.Cpu!),
                    Bars = [.. _history.Parts(Graph.Cpu, span, CardBars, now).Select((all, i) => ((all ?? 0) / 100, Math.Min(all ?? 0, system[i] ?? 0) / 100))],
                    Parts = s.Cpu is { User: { } user, System: { } windows } ? [new("User", Text.Percent(user)), new("System", Text.Percent(windows))] : [],
                };
            case Section.Gpu:
                return card with
                {
                    Fraction = null, Note = s.Gpu!.Name is { } gpu ? PartNames.Gpu(gpu) : null, Parts = GpuMemory(s.Gpu) is { } inUse ? [new("Memory", inUse)] : [],
                    Spark = ShareChart(span, "GPU", Graph.Gpu),
                };
            case Section.Memory:
                var m = s.Memory!;
                var (used, total) = (Text.Bytes(m.Used), Text.Bytes(m.Total));
                var figure = Text.Of(used, total);
                var end = figure.IndexOf(" of ", StringComparison.Ordinal);
                return card with { Figure = new(figure[..end], figure[end..]), Note = Modules(m), Parts = MemoryParts(m) };
            case Section.Network:
                var (down, up) = (NetRate(s.Network!.DownPerSecond), NetRate(s.Network.UpPerSecond));
                return card with { Figure = new($"↓ {down}"), Note = Join(s.Network.Name, s.Network.Adapter is { } adapter ? PartNames.Adapter(adapter) : null), Second = $"↑ {up}", Spark = RateChart(span, NetRate, ("Download", Graph.Download), ("Upload", Graph.Upload)) };
            case Section.Disk:
                var shown = OnCard;
                var foot = Rates(s.Disk!.ReadPerSecond, s.Disk.WritePerSecond);
                if (shown.Count > 1)
                    return card with
                    {
                        Figure = null, Fraction = null, Foot = foot, Drives = [.. shown.Select(Drive)],
                        Note = shown.Count < AllDrives.Count ? $"{shown.Count} of {AllDrives.Count} drives" : $"{shown.Count} drives",
                    };
                var only = Drive(shown[0]);
                return card with
                {
                    Figure = new(only.Free, $" free of {only.Total}"), Fraction = only.Used, Note = Join(only.Name, only.About), Foot = foot,
                };
            default:
                var b = s.Battery!;
                return card with { Note = Left(b) is { } left ? $"About {left} left" : Power(b) };
        }
    }

    /// <summary>"Ryzen 5 3600 · 12 threads".</summary>
    private static string CpuNote(CpuReading c) => c.Name is { } name ? $"{PartNames.Cpu(name)} · {c.Logical} threads" : Threads(c);

    /// <summary>"DDR4 · 3600 MHz · 2 × 8 GB"; what the firmware does not tell is not there.</summary>
    private static string Modules(MemoryReading m)
    {
        if (m.Modules.Count == 0) return $"{Text.Bytes(m.Total)} installed";
        var sizes = m.Modules.GroupBy(x => x.Bytes).OrderByDescending(g => g.Key).Select(g => $"{g.Count()} × {Whole(g.Key)}");
        return Join(Kind(m), Speed(m), string.Join(" + ", sizes))!;
    }

    private static string? Kind(MemoryReading m) => m.Modules.Select(x => x.Kind).Distinct().ToList() is [{ } one] ? one : null;
    /// <summary>All modules run at the speed of the slowest one.</summary>
    private static string? Speed(MemoryReading m) => m.Modules.Min(x => x.Speed) is { } speed ? $"{speed} MHz" : null;

    /// <summary>A module has a whole number of GB: "16 GB".</summary>
    private static string Whole(ulong bytes) => bytes >= 1UL << 30 && bytes % (1UL << 30) == 0 ? $"{bytes >> 30} GB" : Text.Bytes(bytes);

    private static PageGroup? Made(Section section, Snapshot s)
    {
        if (section == Section.Gpu && s.Gpu!.Others.Count > 0)
            return new(s.Gpu.Others.Count == 1 ? "Other GPU" : "Other GPUs", null, [.. s.Gpu.Others.Select(o => new PageRow(PartNames.Gpu(o.Name), Text.Percent(o.Percent)))]);
        if (section != Section.Memory || s.Memory!.Modules is not { Count: > 0 } modules) return null;
        List<PageRow> rows = [];
        if (string.Join(", ", new[] { Kind(s.Memory), Speed(s.Memory) }.OfType<string>()) is { Length: > 0 } kind) rows.Add(new("Kind", kind));
        rows.AddRange(modules.Select((x, i) => new PageRow(x.Slot is { } slot ? PartNames.Slot(slot) : $"Module {i + 1}", Join(Whole(x.Bytes), x.Maker is null ? x.Part : Join(PartNames.Maker(x.Maker), x.Part))!)));
        return new("Modules", null, rows);
    }

    /// <summary>What is in the memory. Windows does not always give the cached part: then the rest is one part.</summary>
    private static List<Row> MemoryParts(MemoryReading m)
    {
        List<Row> rows = [new("In use", Text.Bytes(m.Used))];
        if (m.Cached is { } cached && cached <= m.Total - m.Used)
        {
            rows.Add(new("Cached", Text.Bytes(cached)));
            rows.Add(new("Free", Text.Bytes(m.Total - m.Used - cached)));
        }
        else rows.Add(new("Available", Text.Bytes(m.Total - m.Used)));
        return rows;
    }

    private static string Title(Section section) => section switch
    {
        Section.Cpu => "CPU",
        Section.Gpu => "GPU",
        Section.Ai => "AI Usage",
        _ => section.ToString(),
    };

    /// <summary>Hero is the one number of the section; Short is it with its name, for the tooltip.</summary>
    private sealed record Texts(double? Fraction, string Hero, string HeroNote, string? Tile, string Short);

    private Texts? Numbers(Section section)
    {
        var s = _snapshot;
        switch (section)
        {
            case Section.Cpu when s?.Cpu is { } c:
                var cpu = Text.Percent(c.Percent);
                return new(c.Percent / 100, cpu, "all cores", UserAndSystem(c) ?? Threads(c), $"CPU {cpu}");
            case Section.Gpu when s?.Gpu is { } g:
                var gpu = Text.Percent(g.Percent);
                return new(g.Percent / 100, gpu, "busiest engine", GpuMemory(g) is { } used ? $"{used} memory" : g.Name, $"GPU {gpu}");
            case Section.Memory when s?.Memory is { } m:
                var share = Text.Percent(Share(m));
                var (inUse, total) = (Text.Bytes(m.Used), Text.Bytes(m.Total));
                return new(Share(m) / 100, share, Text.Of(inUse, total), $"{share} of {total}", $"Memory {share}");
            case Section.Network when s?.Network is { } n:
                var (down, up) = (NetRate(n.DownPerSecond), NetRate(n.UpPerSecond));
                return new(null, down, "download", $"Upload {up}", $"↓ {down} ↑ {up}");
            case Section.Disk when MainDrive is { } v:
                var free = Text.DiskBytes(v.Free);
                return new(Share(v) / 100, free, $"free on {v.Name}", AllDrives.Count > 1 ? $"Free on {v.Name}, of {Text.DiskBytes(v.Total)}" : $"Free of {Text.DiskBytes(v.Total)}", $"{v.Name} {free} free");
            case Section.Battery when s?.Battery is { } b:
                var (charge, left) = (Text.Percent(b.Percent), Left(b));
                return new(b.Percent / 100, charge, left is null ? Power(b).ToLowerInvariant() : $"{left} left",
                    left is null ? Power(b) : $"{Power(b)}, {left} left", $"Battery {charge}");
            default: return null;
        }
    }

    private static string? UserAndSystem(CpuReading c) =>
        c is { User: { } user, System: { } system } ? $"User {Text.Percent(user)}, system {Text.Percent(system)}" : null;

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
                subtitle = s.Cpu!.Name ?? Threads(s.Cpu);
                chart = ShareChart(span, "CPU", Graph.Cpu);
                Row("User", s.Cpu.User is { } user ? Text.Percent(user) : null);
                Row("System", s.Cpu.System is { } system ? Text.Percent(system) : null);
                if (s.Cpu.Cores is { } cores) Row("Cores", $"{cores}, with {s.Cpu.Logical} threads");
                else if (s.Cpu.Name is not null) Row("Threads", $"{s.Cpu.Logical}");
                Row("Speed", s.Cpu.Ghz is { } ghz ? Text.Gigahertz(ghz) : null);
                if (_settings.ShowCores) processors = [.. (s.Cpu.Loads ?? []).Select((load, i) =>
                    new ProcessorView($"CPU {i}", Text.Percent(load), load / 100, ShareChart(span, $"CPU {i}", Graph.Processor(i))))];
                if (_settings.ShowCpuProcesses) processes = Top(p => p.CpuPercent is >= 0.5 and var c ? c : null, Text.Percent);
                break;
            case Section.Gpu:
                subtitle = s.Gpu!.Name ?? "Graphics card";
                chart = ShareChart(span, "GPU", Graph.Gpu);
                Row("Dedicated memory", GpuMemory(s.Gpu));
                break;
            case Section.Memory:
                var m = s.Memory!;
                subtitle = Modules(m);
                chart = ShareChart(span, "Memory", Graph.Memory);
                rows.AddRange(MemoryParts(m));
                Row("Committed", Committed(m));
                if (_settings.ShowMemoryProcesses) processes = Top(p => p.Bytes > 0 ? p.Bytes : null, v => Text.Bytes((ulong)v));
                break;
            case Section.Network:
                var net = s.Network!;
                subtitle = Join(net.Name, net.Adapter is { } card ? PartNames.Adapter(card) : null);
                chart = RateChart(span, NetRate, ("Download", Graph.Download), ("Upload", Graph.Upload));
                Row("Download", n.Hero);
                Row("Upload", NetRate(net.UpPerSecond));
                Row("Since Heron started", $"↓ {Text.Bytes((ulong)_received)} · ↑ {Text.Bytes((ulong)_sent)}");
                Row("Interface", net.Name);
                Row("Adapter", net.Adapter);
                break;
            case Section.Disk:
                var d = s.Disk!;
                subtitle = d.Volumes.Count == 1 ? "1 drive" : $"{d.Volumes.Count} drives";
                chart = RateChart(span, v => Text.Rate(v), ("Read", Graph.DiskRead), ("Write", Graph.DiskWrite));
                // The drives have a list of their own, so the large number is the rate.
                n = n with { Hero = d.ReadPerSecond is { } rate ? Text.Rate(rate) : "", HeroNote = "read" };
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
        return new(section, Title(section), subtitle, Text.Figure(n.Hero), n.HeroNote, chart, rows, processes, section == Section.Disk ? Level.Normal : LevelOf(section))
        {
            Drives = section == Section.Disk ? [.. AllDrives.Select(Drive)] : [], Made = Made(section, s),
            Processors = processors, About = About(section), Readings = Readings(section, span), Groups = Groups(section, processes),
        };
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
        return new(series, top(series.Max(s => s.Points.Max(p => p.Value ?? 0))), start, "Now", text)
        {
            MiddleLabel = span < TimeSpan.FromMinutes(2) ? $"{span.TotalSeconds / 2:0} s" : span <= TimeSpan.FromHours(1) ? $"{span.TotalMinutes / 2:0} min" : $"{span.TotalHours / 2:0.#} h",
        };
    }

    /// <summary>1, 2 or 5 and zeros, above the highest rate. Not under 100 KB/s: noise is no peak.</summary>
    private static double RoundTop(double highest)
    {
        double top = 100_000;
        for (var i = 0; top < highest; i++) top *= i % 3 == 1 ? 2.5 : 2;
        return top;
    }

    // MARK: The page of a section

    /// <summary>What this PC has, over the title of its page.</summary>
    private string? About(Section section) => section switch
    {
        Section.Cpu => _snapshot!.Cpu!.Name is { } name ? $"{name}, {_snapshot.Cpu.Logical} threads" : Threads(_snapshot.Cpu),
        Section.Gpu => _snapshot!.Gpu!.Name,
        Section.Memory => Join($"{Text.Bytes(_snapshot!.Memory!.Total)} installed", _snapshot.Memory.Modules.Count > 0 ? Modules(_snapshot.Memory) : null),
        Section.Disk when MainDrive is { } v => $"{(AllDrives.Count > 1 ? v.Name + " " : "")}{Text.DiskBytes(v.Free)} free of {Text.DiskBytes(v.Total)}",
        Section.Network => Join(_snapshot!.Network!.Name, _snapshot.Network.Adapter is { } adapter ? PartNames.Adapter(adapter) : null),
        Section.Battery => Power(_snapshot!.Battery!),
        _ => null,
    };

    /// <summary>The readings that have a history, the main one first.</summary>
    private IReadOnlyList<PageReading> Readings(Section section, TimeSpan span)
    {
        var s = _snapshot!;
        List<PageReading> all = [];
        void Add(string key, string? value, string? note, Chart? chart) { if (value is not null) all.Add(new(key, value, note, all.Count == 0 && section != Section.Disk ? LevelOf(section) : Level.Normal, chart)); }
        // A disk that is nearly full is no slow disk: its volumes have the warning.
        // The top of the chart is all the memory there is, so it reads in bytes.
        Chart? Bytes(string name, string graph, ulong whole) => Chart(span, [(name, graph)], whole / 100.0, _ => whole, v => Text.Bytes((ulong)v));
        switch (section)
        {
            case Section.Cpu:
                Add("All Cores", Text.Percent(s.Cpu!.Percent), UserAndSystem(s.Cpu), ShareChart(span, "All Cores", Graph.Cpu));
                Add("User", s.Cpu.User is { } user ? Text.Percent(user) : null, "Your programs", ShareChart(span, "User", Graph.CpuUser));
                Add("System", s.Cpu.System is { } system ? Text.Percent(system) : null, "Windows itself", ShareChart(span, "System", Graph.CpuSystem));
                break;
            case Section.Gpu:
                Add("Usage", Text.Percent(s.Gpu!.Percent), "The busiest engine", ShareChart(span, "Usage", Graph.Gpu));
                if (s.Gpu is { MemoryUsed: { } used, MemoryTotal: { } total })
                    Add("Memory", Text.Bytes(used), $"Of {Text.Bytes(total)}", Bytes("Memory", Graph.GpuMemory, total));
                break;
            case Section.Memory:
                var m = s.Memory!;
                Add("Used", Text.Bytes(m.Used), $"Of {Text.Bytes(m.Total)}", Bytes("Used", Graph.Memory, m.Total));
                Add("Cached", m.Cached is { } cached ? Text.Bytes(cached) : null, "Given back when needed", Bytes("Cached", Graph.Cached, m.Total));
                if (m is { CommitUsed: { } promised, CommitLimit: { } limit })
                    Add("Committed", Text.Bytes(promised), $"Of {Text.Bytes(limit)}, with the page file", Bytes("Committed", Graph.Committed, limit));
                break;
            case Section.Disk:
                Add("Read", s.Disk!.ReadPerSecond is { } read ? Text.Rate(read) : null, null, RateChart(span, v => Text.Rate(v), ("Read", Graph.DiskRead), ("Write", Graph.DiskWrite)));
                Add("Write", s.Disk.WritePerSecond is { } write ? Text.Rate(write) : null, null, RateChart(span, v => Text.Rate(v), ("Write", Graph.DiskWrite), ("Read", Graph.DiskRead)));
                break;
            case Section.Network:
                Add("Download", NetRate(s.Network!.DownPerSecond), null, RateChart(span, NetRate, ("Download", Graph.Download), ("Upload", Graph.Upload)));
                Add("Upload", NetRate(s.Network.UpPerSecond), null, RateChart(span, NetRate, ("Upload", Graph.Upload), ("Download", Graph.Download)));
                break;
            case Section.Battery:
                Add("Charge", Text.Percent(s.Battery!.Percent), Numbers(section)!.Tile, ShareChart(span, "Charge", Graph.Battery));
                break;
        }
        return all;
    }

    private IReadOnlyList<PageGroup> Groups(Section section, IReadOnlyList<ProcessRow> processes)
    {
        var s = _snapshot!;
        List<PageGroup> groups = [];
        void Add(string title, string? note, IEnumerable<PageRow?> rows) { if (rows.OfType<PageRow>().ToList() is { Count: > 0 } there) groups.Add(new(title, note, there)); }
        static PageRow? Fact(string key, string? value) => value is null ? null : new(key, value);
        var programs = processes.Select(p => new PageRow(p.Name, p.Value, null, p.Fraction));
        switch (section)
        {
            case Section.Cpu: Add("Top Processes", "Of the whole PC", programs); break;
            case Section.Memory:
                var m = s.Memory!;
                double Part(ulong bytes) => (double)bytes / m.Total;
                var rest = m.Total - m.Used;
                Add("What Fills It", Text.Bytes(m.Total), m.Cached is { } cached && cached <= rest
                    ? [new("In use", Text.Bytes(m.Used), null, Part(m.Used)), new("Cached", Text.Bytes(cached), null, Part(cached)), new("Free", Text.Bytes(rest - cached), null, Part(rest - cached))]
                    : [new("In use", Text.Bytes(m.Used), null, Part(m.Used)), new("Available", Text.Bytes(rest), null, Part(rest))]);
                Add("Largest Apps", null, programs);
                break;
            case Section.Disk:
                Add("Drives", s.Disk!.Volumes.Count > 1 ? $"{s.Disk.Volumes.Count} drives" : null, AllDrives.Select(Drive).Select(d => new PageRow(
                    d.Label is { } label ? $"{label} ({d.Name})" : d.Name, $"{d.Free} free of {d.Total}", Join(d.Hardware, d.Rates), d.Used, d.Level)));
                Add("Since Heron Started", null, [Fact("Read", s.Disk.ReadPerSecond is null ? null : Text.Bytes((ulong)_diskRead)),
                    Fact("Written", s.Disk.WritePerSecond is null ? null : Text.Bytes((ulong)_diskWritten))]);
                break;
            case Section.Network:
                Add("Connection", null, [Fact("Interface", s.Network!.Name), Fact("Adapter", s.Network.Adapter)]);
                Add("Since Heron Started", null, [Fact("Downloaded", Text.Bytes((ulong)_received)), Fact("Uploaded", Text.Bytes((ulong)_sent))]);
                break;
            case Section.Battery:
                var b = s.Battery!;
                Add("Battery", null, [Fact("Health", b.HealthPercent is { } health ? Text.Percent(health) : null),
                    Fact("Charge cycles", b.Cycles?.ToString(System.Globalization.CultureInfo.InvariantCulture))]);
                Add("Power", null, [Fact("Power", Power(b)), Fact("Time left", Left(b))]);
                break;
        }
        if (Made(section, s) is { } made) groups.Add(made);
        return groups;
    }

    // MARK: Home and tray

    private const int CrestParts = 24, TileParts = 16;
    private static readonly TimeSpan BatteryWave = TimeSpan.FromHours(3);

    public Home Home
    {
        get
        {
            var concerns = Problems(_settings.HiddenTiles).Select(p => (p.Section, Said: Say(p.Section))).ToList();
            List<Concern> also = [.. concerns.Skip(1).Select(c => c.Said.Concern), .. _settings.HiddenTiles.Contains(Section.Ai) ? [] : AiConcerns()];
            var tiles = Tiles.Where(t => !_settings.HiddenTiles.Contains(t.Section)).ToList();
            if (concerns.Count > 0)
            {
                var (section, (concern, chips, graph, span)) = concerns[0];
                return new(concern.Title, concern.Text, Level.Warning, section, graph is null ? null : ShareChart(span, Title(section), graph),
                    graph is null ? Flat(Numbers(section)!.Fraction ?? 0) : Wave(graph, span, CrestParts, 100), chips, also, tiles);
            }
            var cpu = Numbers(Section.Cpu);
            var sentence = Join(cpu is null ? null : $"CPU at {cpu.Hero}",
                _snapshot?.Memory is { } m ? $"{Text.Bytes(m.Total - m.Used)} of memory free" : null,
                Numbers(Section.Disk) is { } disk ? $"{disk.Hero} {disk.HeroNote}" : null) ?? "";
            return new(HasReadings ? AllNormal : "", sentence, Level.Normal, null, cpu is null ? null : ShareChart(History.Fine, "CPU", Graph.Cpu),
                cpu is null ? [] : Wave(Graph.Cpu, History.Fine, CrestParts, 100), cpu is null ? [] : [$"CPU {cpu.Hero} now", "Last 10 min"], also, tiles);
        }
    }

    /// <summary>What the page says about a part that needs a look. A graph of null has no history.</summary>
    private (Concern Concern, IReadOnlyList<string> Chips, string? Graph, TimeSpan Span) Say(Section section)
    {
        var n = Numbers(section)!;
        Concern Make(string title, string text) => new(section, title, text, Level.Warning);
        switch (section)
        {
            case Section.Cpu or Section.Gpu:
                var top = section == Section.Cpu ? _snapshot!.Processes.Where(p => p.CpuPercent > 0).MaxBy(p => p.CpuPercent) : null;
                return (Make($"{Title(section)} busy", $"The {Title(section)} is at {n.Hero}. It was busy for the whole last minute."
                        + (top is null ? "" : $" {top.Name} uses {Text.Percent(top.CpuPercent!.Value)} of the CPU.")),
                    [$"{Title(section)} {n.Hero} now", $"Busy from {Text.Percent(Text.BusyLoad * 100)} for a minute", "Last 10 min"],
                    section == Section.Cpu ? Graph.Cpu : Graph.Gpu, History.Fine);
            case Section.Disk:
                var v = MainDrive!;
                return (Make(FullText, $"{(v.Label is { } label ? $"{label} ({v.Name})" : v.Name)} has {n.Hero} free of {Text.DiskBytes(v.Total)}."
                    + string.Concat(FullDrives.Skip(1).Select(o => $" {o.Name} has {Text.DiskBytes(o.Free)} free."))),
                    [$"Used {Text.Percent(Share(v))} now", $"Nearly full under {Text.DiskBytes(Text.NearlyFullUnder(v))} free"], null, default);
            default:
                return (Make("Low battery", $"{n.Hero} left. The PC is not plugged in."),
                    [$"Charge {n.Hero} now", $"Low under {Text.Percent(Text.LowBattery * 100)}", "Last 3 hours"], Graph.Battery, BatteryWave);
        }
    }

    /// <summary>The wave of a graph, 0 to 1. With no full scale the busiest time reaches two thirds up, so the wave has room.
    /// It has only the times that were read: a pause, or the time before the first reading, is not a zero.</summary>
    private IReadOnlyList<double> Wave(string graph, TimeSpan span, int count, double? top)
    {
        var read = _history.Parts(graph, span, count, _time.GetUtcNow()).OfType<double>().ToList();
        if (read.Count == 0) return [];
        var full = top ?? Math.Max(0.0001, read.Max() * 1.5);
        List<double> wave = [.. read.Select(p => Math.Clamp(p / full, 0, 1))];
        return wave.Count == 1 ? Flat(wave[0]) : wave;
    }

    private static IReadOnlyList<double> Flat(double level) => [level, level];

    public IReadOnlyList<Section> Parts => [.. _settings.Order.Where(s => s == Section.Ai ? _ai.Accounts.Count > 0 : Numbers(s) is not null)];

    public IReadOnlyList<Tile> Tiles => HasReadings ? [.. _settings.Order.Select(Tile).OfType<Tile>()] : [];

    private Tile? Tile(Section section)
    {
        if (section == Section.Ai) return AiTile();
        if (Numbers(section) is not { } n) return null;
        var title = section switch { Section.Cpu => "Processor", Section.Gpu => "Graphics", Section.Disk => "Storage", _ => Title(section) };
        IReadOnlyList<double> Now(string graph, double? top) => Wave(graph, History.Fine, TileParts, top);
        return new(section, title, section == Section.Memory ? Text.Bytes(_snapshot!.Memory!.Used) : n.Hero, n.Tile, LevelOf(section), section switch
        {
            Section.Cpu => Now(Graph.Cpu, 100),
            Section.Gpu => Now(Graph.Gpu, 100),
            Section.Memory => Now(Graph.Memory, 100),
            Section.Network => Now(Graph.Download, null),
            Section.Disk => Now(Graph.DiskRead, null),
            _ => Now(Graph.Battery, 100),
        });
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
                TrayIcon.Ai => (first is null ? null : Text.Percent(first.Shown * 100), first?.Level ?? Level.Normal),
                _ => (null, Level.Normal),
            };
            // The Heron icon stands for all of them.
            if (text is null) level = Problems(_settings.Hidden).Count > 0 ? Level.Warning : _settings.Hidden.Contains(Section.Ai) ? Level.Normal : LevelOf(Section.Ai);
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
