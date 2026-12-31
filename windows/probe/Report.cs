using System.Globalization;

namespace Heron.Probe;

/// Everything one run read. A null or an empty list is a reading this PC did not give.
public sealed record Readings
{
    public string? CpuName { get; init; }
    public int? CpuCores { get; init; }
    public double? CpuLoad { get; init; }
    public (double User, double System)? CpuParts { get; init; }
    public IReadOnlyList<double> CoreLoads { get; init; } = [];
    public IReadOnlyList<Gpu> Gpus { get; init; } = [];
    public (ulong Total, ulong Used)? Memory { get; init; }
    public (ulong Used, ulong Limit)? Commit { get; init; }
    public IReadOnlyList<MemoryModule> Modules { get; init; } = [];
    public IReadOnlyList<Volume> Volumes { get; init; } = [];
    public IReadOnlyDictionary<string, DriveModel> Drives { get; init; } = new Dictionary<string, DriveModel>();
    public IReadOnlyDictionary<string, DiskRate> DriveRates { get; init; } = new Dictionary<string, DiskRate>();
    public IReadOnlyList<DiskRate> DiskRates { get; init; } = [];
    public (string Name, string? Adapter)? Network { get; init; }
    public (double Down, double Up)? NetworkRate { get; init; }
    public BatteryState? Battery { get; init; }
    public IReadOnlyList<BatteryCapacity> BatteryCapacities { get; init; } = [];
    public TimeSpan? Uptime { get; init; }
    public IReadOnlyList<ProcessGroup> TopCpu { get; init; } = [];
    public IReadOnlyList<ProcessGroup> TopMemory { get; init; } = [];
    /// File name of a program to the name its maker gave it ("chrome.exe" to "Google Chrome").
    public IReadOnlyDictionary<string, string> ProgramNames { get; init; } = new Dictionary<string, string>();
}

/// Turns the readings into lines. A missing reading makes no line; its name goes into the last line.
public static class Report
{
    // Not here, on purpose:
    // - Temperatures and fan speeds. No documented user-mode API gives them reliably on a consumer PC.
    // - The CPU clock. PROCESSOR_POWER_INFORMATION.CurrentMhz is documented as the maximum clock times the
    //   throttle, so it is not the measured clock.
    //   https://learn.microsoft.com/en-us/windows/win32/power/processor-power-information-str
    public static IReadOnlyList<string> Lines(Readings r)
    {
        var lines = new List<string>();
        var missing = new List<string>();

        void Add(string name, string? line) { if (line is null) missing.Add(name); else lines.Add(line); }

        Add("CPU name", r.CpuName is { } cpu ? $"CPU: {cpu}" : null);
        Add("CPU cores", r.CpuCores is { } cores ? $"CPU cores: {cores}" : null);
        Add("CPU load", r.CpuLoad is { } load ? $"CPU load: {Percent(load)}" : null);
        Add("CPU load parts", r.CpuParts is { } parts ? $"CPU load parts: user {Percent(parts.User)}, system {Percent(parts.System)}" : null);
        Add("load of each core", r.CoreLoads.Count > 0
            ? "Load of each core: " + string.Join(" ", r.CoreLoads.Select((c, i) => $"{i}={c.ToString("0", Invariant)}%")) : null);

        if (r.Gpus.Count == 0) missing.Add("GPU");
        for (var i = 0; i < r.Gpus.Count; i++)
        {
            var gpu = r.Gpus[i];
            var title = r.Gpus.Count == 1 ? "GPU" : $"GPU {i}";
            Add($"{title} name", gpu.Name is { } n ? $"{title}: {n}" : null);
            Add($"{title} load", gpu.Load is { } l ? $"{title} load: {Percent(l)}" : null);
            Add($"{title} dedicated memory", gpu.DedicatedUsed is { } used
                ? $"{title} dedicated memory: {Bytes(used)} used" + (gpu.DedicatedTotal is { } t ? $" of {Bytes(t)}" : "") : null);
        }

        Add("memory", r.Memory is { } m ? $"Memory: {Bytes(m.Used)} used of {Bytes(m.Total)}" : null);
        Add("committed memory", r.Commit is { } c2 ? $"Committed memory: {Bytes(c2.Used)} of {Bytes(c2.Limit)}" : null);

        if (r.Modules.Count == 0) missing.Add("memory modules");
        foreach (var x in r.Modules)
            lines.Add("Memory module: " + string.Join(", ", new[] { x.Slot, Bytes(x.Bytes), x.Kind, x.Speed is { } mhz ? $"{mhz.ToString(Invariant)} MHz" : null, x.Maker, x.Part }.OfType<string>()));

        if (r.Volumes.Count == 0) missing.Add("volumes");
        foreach (var v in r.Volumes)
            lines.Add($"Volume {v.Name}{(v.Label is { } label ? $" \"{label}\":" : "")} {Bytes(v.Free)} free of {Bytes(v.Total)}");

        foreach (var v in r.Volumes)
        {
            Add($"model of {v.Name[..1]}", r.Drives.GetValueOrDefault(v.Name) is { } d
                ? $"Drive {v.Name[..1]}: {string.Join(", ", new[] { d.Model, d.Kind, d.External ? "external" : null }.OfType<string>())}" : null);
            Add($"rate of {v.Name[..1]}", r.DriveRates.GetValueOrDefault(v.Name) is { } rate
                ? $"Drive {v.Name[..1]}: read {Bytes(rate.Read)}/s, write {Bytes(rate.Write)}/s" : null);
        }

        if (r.DiskRates.Count == 0) missing.Add("disk rate");
        foreach (var d in r.DiskRates)
            lines.Add($"Disk rate, {d.Name}: read {Bytes(d.Read)}/s, write {Bytes(d.Write)}/s");

        Add("network", r.Network is { } net ? $"Network: {net.Name}{(net.Adapter is { } a ? $" ({a})" : "")}" : null);
        if (r.Network is not null)
            Add("network rate", r.NetworkRate is { } rate
                ? $"Network rate: down {Bytes(rate.Down)}/s ({Bits(rate.Down)}), up {Bytes(rate.Up)}/s ({Bits(rate.Up)})" : null);

        if (r.Battery is null && r.BatteryCapacities.Count == 0) missing.Add("battery");
        else
        {
            Add("battery charge", r.Battery?.Percent is { } p ? $"Battery: {p}%" : null);
            Add("power source", r.Battery?.OnAC is { } ac ? $"On AC power: {YesNo(ac)}" : null);
            Add("battery charging", r.Battery?.Charging is { } charging ? $"Battery charging: {YesNo(charging)}" : null);
            Add("battery time left", r.Battery?.Left is { } left ? $"Battery time left: {Duration(left)}" : null);
            if (r.BatteryCapacities.Count == 0) missing.Add("battery capacity");
            for (var i = 0; i < r.BatteryCapacities.Count; i++)
            {
                var b = r.BatteryCapacities[i];
                var title = r.BatteryCapacities.Count == 1 ? "Battery" : $"Battery {i + 1}";
                var share = Percent((double)b.FullCharge / b.Design * 100);
                lines.Add($"{title} full charge: {share} of the design capacity"
                    + (b.Relative ? "" : $" ({b.FullCharge.ToString(Invariant)} of {b.Design.ToString(Invariant)} mWh)"));
            }
        }

        Add("uptime", r.Uptime is { } up ? $"Up time: {Duration(up)}" : null);

        string Program(ProcessGroup g)
        {
            var name = r.ProgramNames.TryGetValue(g.Name, out var friendly) ? $"{friendly} ({g.Name})" : g.Name;
            return g.Count > 1 ? $"{name}, {g.Count} processes" : name;
        }

        if (r.TopCpu.Count == 0) missing.Add("top programs by CPU");
        else lines.Add("Top programs by CPU:");
        foreach (var g in r.TopCpu) lines.Add($"  {Percent(g.Cpu!.Value)}  {Program(g)}");
        if (r.TopMemory.Count == 0) missing.Add("top programs by memory");
        else lines.Add("Top programs by memory:");
        foreach (var g in r.TopMemory) lines.Add($"  {Bytes(g.Memory!.Value)}  {Program(g)}");

        if (missing.Count > 0) lines.Add("Not available on this PC: " + string.Join(", ", missing));
        return lines;
    }

    static readonly CultureInfo Invariant = CultureInfo.InvariantCulture;

    static string Percent(double v) => v.ToString("0.0", Invariant) + "%";
    static string YesNo(bool v) => v ? "yes" : "no";

    /// 1 KB is 1024 bytes, as in Task Manager.
    public static string Bytes(double v)
    {
        string[] units = ["B", "KB", "MB", "GB", "TB"];
        var i = 0;
        while (v >= 1024 && i < units.Length - 1) { v /= 1024; i++; }
        return v.ToString(i == 0 ? "0" : i < 3 ? "0.0" : "0.00", Invariant) + " " + units[i];
    }

    /// Network speed in bits, 1 kbit is 1000 bits, as in Task Manager.
    public static string Bits(double bytes)
    {
        var bits = bytes * 8;
        return bits >= 1_000_000 ? (bits / 1_000_000).ToString("0.0", Invariant) + " Mbps" : (bits / 1000).ToString("0.0", Invariant) + " Kbps";
    }

    public static string Duration(TimeSpan t) =>
        t.Days > 0 ? $"{t.Days} d {t.Hours} h {t.Minutes} min" : t.Hours > 0 ? $"{t.Hours} h {t.Minutes} min" : $"{t.Minutes} min";
}
