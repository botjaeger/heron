using System.Text;
using System.Text.RegularExpressions;

namespace Heron.Probe;

// Pure parsing and arithmetic. Nothing here calls Windows, so the tests run on any system.
// The rule for every function: a value that is not known is null, never 0.

public sealed record BatteryState(int? Percent, bool? OnAC, bool? Charging, TimeSpan? Left);
/// The two capacities have no unit when Relative is true, so only their ratio means something.
public sealed record BatteryCapacity(uint FullCharge, uint Design, bool Relative);
public sealed record GpuAdapter(ulong Luid, string Name, ulong DedicatedTotal, bool Software);
public sealed record Gpu(string? Name, double? Load, ulong? DedicatedUsed, ulong? DedicatedTotal);
public sealed record Volume(string Name, string? Label, ulong Total, ulong Free);
public sealed record DiskRate(string Name, double Read, double Write);
/// The model and the kind ("NVMe SSD") of the disk that a drive letter is on.
public sealed record DriveModel(string? Model, string? Kind, bool External);
/// Speed is in millions of transfers per second, which shops and firmware call MHz.
public sealed record MemoryModule(string? Slot, ulong Bytes, string? Kind, int? Speed, string? Maker, string? Part);
public sealed record ProcessSample(uint Pid, string Name, ulong? CpuTicks, ulong? Memory);
public sealed record ProcessGroup(string Name, int Count, double? Cpu, ulong? Memory, uint LargestPid);

public static class ProbeMath
{
    // MARK: Rates and percentages

    /// The growth of a counter. A counter that went backwards was reset: there is no answer.
    /// Every counter the probe reads is 64 bits wide, so a lower value is never a normal wrap.
    public static ulong? Delta(ulong before, ulong after) => after >= before ? after - before : null;

    public static double? PerSecond(ulong before, ulong after, double seconds) =>
        seconds > 0 && double.IsFinite(seconds) && Delta(before, after) is { } d ? d / seconds : null;

    /// Part of whole, in percent, held between 0 and 100.
    public static double? Percent(double part, double whole) =>
        whole > 0 && double.IsFinite(part) && double.IsFinite(whole) ? Math.Clamp(part / whole * 100, 0, 100) : null;

    /// GetSystemTimes counts the idle time inside the kernel time.
    public static double? CpuLoad(
        (ulong Idle, ulong Kernel, ulong User) before, (ulong Idle, ulong Kernel, ulong User) after)
    {
        if (Delta(before.Idle, after.Idle) is not { } idle || Delta(before.Kernel, after.Kernel) is not { } kernel
            || Delta(before.User, after.User) is not { } user) return null;
        double all = (double)kernel + user;
        return Percent(all - idle, all);
    }

    /// The two parts of the CPU load: the programs, and Windows itself.
    public static (double User, double System)? CpuParts(
        (ulong Idle, ulong Kernel, ulong User) before, (ulong Idle, ulong Kernel, ulong User) after)
    {
        if (Delta(before.Idle, after.Idle) is not { } idle || Delta(before.Kernel, after.Kernel) is not { } kernel
            || Delta(before.User, after.User) is not { } user) return null;
        double all = (double)kernel + user;
        return Percent(user, all) is { } programs && Percent((double)kernel - idle, all) is { } system ? (programs, system) : null;
    }

    /// The loads of the single processors, in order. Instances are "group,number"; "_Total" rows are sums.
    public static IReadOnlyList<double> CoreLoads(IEnumerable<KeyValuePair<string, double>> instances)
    {
        var cores = new List<(int Group, int Number, double Load)>();
        foreach (var (name, load) in instances)
        {
            var parts = name.Split(',');
            if (parts.Length == 2 && int.TryParse(parts[0], out var group) && int.TryParse(parts[1], out var number)
                && double.IsFinite(load))
                cores.Add((group, number, Math.Clamp(load, 0, 100)));
        }
        return cores.OrderBy(c => c.Group).ThenBy(c => c.Number).Select(c => c.Load).ToList();
    }

    // MARK: Firmware table

    sealed record Structure(int Type, byte[] Data, List<string> Texts)
    {
        /// The number of a text is in the structure; 0 and a number that is too high mean "no text".
        public string? Text(int at) => at < Data.Length && Data[at] is > 0 and var i && i <= Texts.Count ? RealName(Texts[i - 1]) : null;
        public int Word(int at) => at + 2 <= Data.Length ? BitConverter.ToUInt16(Data, at) : 0;
    }

    /// The structures of a raw SMBIOS table (DMTF DSP0134).
    /// Takes the whole buffer of GetSystemFirmwareTable('RSMB'): 8 bytes of header, then the structures.
    /// A broken table gives the structures before the break.
    static List<Structure> Structures(ReadOnlySpan<byte> raw)
    {
        const int endOfTable = 127;
        var all = new List<Structure>();
        if (raw.Length < 8) return all;
        var length = BitConverter.ToUInt32(raw[4..8]);
        var table = raw[8..];
        if (length < table.Length) table = table[..(int)length];

        var at = 0;
        while (at + 4 <= table.Length)
        {
            int type = table[at], size = table[at + 1];
            if (size < 4 || at + size > table.Length || type == endOfTable) return all;
            // The texts follow the structure. Each ends with a zero; one more zero ends the set.
            var texts = new List<string>();
            var p = at + size;
            while (p < table.Length && table[p] != 0)
            {
                var end = table[p..].IndexOf((byte)0);
                if (end < 0) return all;
                texts.Add(Encoding.Latin1.GetString(table.Slice(p, end)));
                p += end + 1;
            }
            all.Add(new(type, table.Slice(at, size).ToArray(), texts));
            p += texts.Count == 0 ? 2 : 1;
            at = p;
        }
        return all;
    }

    const int Processor = 4, MemoryDevice = 17;

    static IEnumerable<Structure> FittedProcessors(ReadOnlySpan<byte> raw)
    {
        const int status = 0x18, fitted = 0x40;
        return Structures(raw).Where(s => s.Type == Processor && s.Data.Length > status && (s.Data[status] & fitted) != 0);
    }

    /// The "Processor Version" text of the first fitted processor.
    public static string? CpuName(ReadOnlySpan<byte> raw) => FittedProcessors(raw).Select(s => s.Text(0x10)).FirstOrDefault(n => n is not null);

    /// The cores of all fitted processors. 0 means "unknown"; 255 means that the number is in the second field.
    public static int? CpuCores(ReadOnlySpan<byte> raw)
    {
        const int count = 0x23, count2 = 0x2A;
        var all = FittedProcessors(raw).Select(s => s.Data.Length <= count ? 0 : s.Data[count] == 255 ? s.Word(count2) : s.Data[count]).ToList();
        // One that is missing would make the sum wrong.
        return all.Count > 0 && all.All(c => c is > 0 and < 65535) ? all.Sum() : null;
    }

    /// The fitted memory modules. The serial number is in the table too: it is never read.
    public static IReadOnlyList<MemoryModule> MemoryModules(ReadOnlySpan<byte> raw)
    {
        const int size = 0x0C, slot = 0x10, type = 0x12, speed = 0x15, maker = 0x17, part = 0x1A, longSize = 0x1C, setSpeed = 0x20;
        var modules = new List<MemoryModule>();
        foreach (var s in Structures(raw).Where(s => s.Type == MemoryDevice))
        {
            // 0 is an empty slot, 0xFFFF an unknown size. 0x7FFF: the size is in the long field. The top bit: KB, not MB.
            var field = s.Word(size);
            ulong bytes = field switch
            {
                0 or 0xFFFF => 0,
                0x7FFF => s.Data.Length >= longSize + 4 ? (ulong)(BitConverter.ToUInt32(s.Data, longSize) & 0x7FFFFFFF) << 20 : 0,
                _ => (field & 0x8000) != 0 ? (ulong)(field & 0x7FFF) << 10 : (ulong)field << 20,
            };
            if (bytes == 0) continue;
            string? kind = s.Data.Length > type ? s.Data[type] switch
            {
                0x18 => "DDR3", 0x1A => "DDR4", 0x1D => "LPDDR3", 0x1E => "LPDDR4", 0x22 => "DDR5", 0x23 => "LPDDR5", _ => null,
            } : null;
            // The speed that the PC runs it at comes before the highest one of the module.
            int? mhz = s.Word(setSpeed) is > 0 and < 65535 and var set ? set : s.Word(speed) is > 0 and < 65535 and var top ? top : null;
            // Some firmware gives the number of the maker, not its name.
            var by = s.Text(maker) is { } m && !Regex.IsMatch(m, "^(0x)?[0-9A-Fa-f]{4,}$") ? m : null;
            modules.Add(new(s.Text(slot), bytes, kind, mhz, by, s.Text(part)));
        }
        return modules;
    }

    /// Some firmware leaves a filler text in the field. A filler is not a name.
    static string? RealName(string text)
    {
        var name = Regex.Replace(text, @"\s+", " ").Trim();
        string[] fillers = ["to be filled", "not specified", "not available", "unknown", "none", "n/a", "default string", "o.e.m"];
        return name.Length == 0 || fillers.Any(f => name.StartsWith(f, StringComparison.OrdinalIgnoreCase)) ? null : name;
    }

    // MARK: GPU

    static readonly Regex EngineName = new(
        @"^pid_\d+_luid_0x([0-9a-f]+)_0x([0-9a-f]+)_phys_(\d+)_eng_(\d+)(_|$)", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    static readonly Regex MemoryName = new(
        @"^luid_0x([0-9a-f]+)_0x([0-9a-f]+)_phys_(\d+)(_|$)", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    static ulong? Luid(Match m) =>
        uint.TryParse(m.Groups[1].Value, System.Globalization.NumberStyles.HexNumber, null, out var high)
        && uint.TryParse(m.Groups[2].Value, System.Globalization.NumberStyles.HexNumber, null, out var low)
            ? (ulong)high << 32 | low : null;

    /// The load of each adapter. One engine is shared by many processes: add their parts.
    /// The adapter is as busy as its busiest engine, the way Task Manager shows it.
    public static Dictionary<ulong, double> GpuLoads(IEnumerable<KeyValuePair<string, double>> instances)
    {
        var engines = new Dictionary<(ulong Luid, string Phys, string Engine), double>();
        foreach (var (name, value) in instances)
        {
            var m = EngineName.Match(name);
            if (!m.Success || Luid(m) is not { } luid || !double.IsFinite(value) || value < 0) continue;
            var key = (luid, m.Groups[3].Value, m.Groups[4].Value);
            engines[key] = engines.GetValueOrDefault(key) + value;
        }
        return engines.GroupBy(e => e.Key.Luid).ToDictionary(g => g.Key, g => Math.Min(100, g.Max(e => e.Value)));
    }

    public static Dictionary<ulong, ulong> GpuMemory(IEnumerable<KeyValuePair<string, double>> instances)
    {
        var used = new Dictionary<ulong, ulong>();
        foreach (var (name, value) in instances)
        {
            var m = MemoryName.Match(name);
            if (!m.Success || Luid(m) is not { } luid || !double.IsFinite(value) || value < 0) continue;
            used[luid] = used.GetValueOrDefault(luid) + (ulong)value;
        }
        return used;
    }

    /// Joins the adapters with their counters. `adapters` is null when DXGI gave no list: the counters
    /// then stand alone, without a name. A software adapter is not a GPU.
    public static IReadOnlyList<Gpu> Gpus(
        IReadOnlyList<GpuAdapter>? adapters, Dictionary<ulong, double> loads, Dictionary<ulong, ulong> memory)
    {
        if (adapters is null)
            return loads.Keys.Union(memory.Keys).Order()
                .Select(id => new Gpu(null, Find(loads, id), Find(memory, id), null)).ToList();
        return adapters.Where(a => !a.Software).DistinctBy(a => a.Luid)
            .Select(a => new Gpu(
                a.Name.Trim() is { Length: > 0 } n ? n : null, Find(loads, a.Luid),
                // No memory of its own: the "dedicated" counter says nothing about this adapter.
                a.DedicatedTotal > 0 ? Find(memory, a.Luid) : null, a.DedicatedTotal > 0 ? a.DedicatedTotal : null))
            .ToList();
    }

    static T? Find<T>(Dictionary<ulong, T> values, ulong id) where T : struct => values.TryGetValue(id, out var v) ? v : null;

    // MARK: Disks

    /// A volume with no size (a card reader, a locked drive) is no reading.
    public static Volume? MakeVolume(string root, string? label, ulong total, ulong free) =>
        total == 0 || free > total ? null : new(root.TrimEnd('\\'), string.IsNullOrWhiteSpace(label) ? null : label.Trim(), total, free);

    /// Joins the read and write counters. An instance is "0 C: D:": the disk number, then its letters.
    /// "_Total" is their sum and comes first.
    public static IReadOnlyList<DiskRate> DiskRates(
        IEnumerable<KeyValuePair<string, double>> read, IEnumerable<KeyValuePair<string, double>> write)
    {
        var writes = new Dictionary<string, double>();
        foreach (var (name, value) in write) writes[name] = value;
        var rates = new List<(int Order, DiskRate Rate)>();
        foreach (var (name, value) in read)
        {
            if (!writes.TryGetValue(name, out var w) || !double.IsFinite(value) || !double.IsFinite(w) || value < 0 || w < 0) continue;
            if (name == "_Total") { rates.Add((-1, new("all disks", value, w))); continue; }
            var parts = name.Split(' ', 2);
            if (!int.TryParse(parts[0], out var number)) continue;
            rates.Add((number, new(parts.Length == 2 ? $"disk {number} ({parts[1]})" : $"disk {number}", value, w)));
        }
        return rates.OrderBy(r => r.Order).Select(r => r.Rate).ToList();
    }

    /// The rate of each drive letter. The other instances ("_Total", "HarddiskVolume4") have no letter.
    public static Dictionary<string, DiskRate> DriveRates(
        IEnumerable<KeyValuePair<string, double>> read, IEnumerable<KeyValuePair<string, double>> write)
    {
        var writes = new Dictionary<string, double>();
        foreach (var (name, value) in write) writes[name] = value;
        var rates = new Dictionary<string, DiskRate>(StringComparer.OrdinalIgnoreCase);
        foreach (var (name, value) in read)
            if (name.Length == 2 && char.IsAsciiLetter(name[0]) && name[1] == ':' && writes.TryGetValue(name, out var w)
                && double.IsFinite(value) && double.IsFinite(w) && value >= 0 && w >= 0)
                rates[name] = new(name.ToUpperInvariant(), value, w);
        return rates;
    }

    /// Reads STORAGE_DEVICE_DESCRIPTOR, and what the disk says of its seek time. The texts are at places given in the
    /// structure; 0 means "no text". Its serial number is in there too: it is never read.
    public static DriveModel Drive(ReadOnlySpan<byte> d, bool? seeks)
    {
        const int removable = 10, vendorAt = 12, productAt = 16, busAt = 28;
        const int usb = 7, sata = 11, nvme = 17;
        if (d.Length < busAt + 4) return new(null, null, false);
        static string? Text(ReadOnlySpan<byte> d, int field)
        {
            var at = BitConverter.ToUInt32(d[field..]);
            if (at < 32 || at >= d.Length) return null;
            var text = d[(int)at..];
            var end = text.IndexOf((byte)0);
            return end < 0 ? null : RealName(Encoding.Latin1.GetString(text[..end]));
        }
        string? vendor = Text(d, vendorAt), product = Text(d, productAt);
        // Windows puts the bus in the field of the maker when the disk gives none.
        if (vendor is "ATA" or "NVMe" or "SCSI" or "USB") vendor = null;
        var model = product is null ? vendor : vendor is null || product.StartsWith(vendor, StringComparison.OrdinalIgnoreCase) ? product : $"{vendor} {product}";
        var bus = BitConverter.ToInt32(d[busAt..]);
        var kind = bus switch
        {
            nvme => "NVMe SSD",
            sata => seeks switch { false => "SATA SSD", true => "Hard drive", _ => null },
            usb => seeks switch { false => "USB SSD", true => "USB hard drive", _ => "USB drive" },
            _ => seeks switch { false => "SSD", true => "Hard drive", _ => null },
        };
        return new(model, kind, bus == usb || d[removable] != 0);
    }

    // MARK: Battery

    /// Reads the fields of SYSTEM_POWER_STATUS. 255 and 0xFFFFFFFF mean "unknown"; flag 128 means "no battery".
    /// Returns null when there is no battery, or when nothing about it is known.
    public static BatteryState? Battery(byte acLine, byte flag, byte percent, uint lifeSeconds)
    {
        const byte unknown = 255, noBattery = 128, isCharging = 8;
        // 255 holds the "no battery" bit too, so "unknown" is tested first.
        if (flag != unknown && (flag & noBattery) != 0) return null;
        int? charge = percent <= 100 ? percent : null;
        bool? charging = flag == unknown ? null : (flag & isCharging) != 0;
        if (charge is null && charging is null) return null;
        bool? onAC = acLine switch { 0 => false, 1 => true, _ => null };
        // On AC power there is no "time left". A 0 is a value that is not ready yet.
        TimeSpan? left = onAC == false && lifeSeconds is not (0 or uint.MaxValue) ? TimeSpan.FromSeconds(lifeSeconds) : null;
        return new(charge, onAC, charging, left);
    }

    /// Reads the fields of BATTERY_INFORMATION. 0xFFFFFFFF means "unknown".
    public static BatteryCapacity? Capacity(uint capabilities, uint fullCharge, uint design)
    {
        const uint systemBattery = 0x80000000, relative = 0x40000000, shortTerm = 0x20000000;
        // A short-term battery is a UPS, not the battery of this PC.
        if ((capabilities & systemBattery) == 0 || (capabilities & shortTerm) != 0) return null;
        if (fullCharge is 0 or uint.MaxValue || design is 0 or uint.MaxValue) return null;
        return new(fullCharge, design, (capabilities & relative) != 0);
    }

    // MARK: Processes

    /// Puts the columns of one collection side by side. The columns list the same processes in the same order.
    /// Columns that do not match would mix up two processes, so they give nothing.
    public static IReadOnlyList<ProcessSample>? JoinProcesses(
        IReadOnlyList<KeyValuePair<string, ulong?>> ids, IReadOnlyList<KeyValuePair<string, ulong?>> cpu,
        IReadOnlyList<KeyValuePair<string, ulong?>>? memory, IReadOnlyDictionary<uint, string> fileNames)
    {
        if (!SameNames(ids, cpu)) return null;
        if (memory is not null && !SameNames(ids, memory)) memory = null;
        var rows = new List<ProcessSample>();
        for (var i = 0; i < ids.Count; i++)
        {
            // Process 0 is the idle process, and the "_Total" row has the id 0 too.
            if (ids[i].Value is not (> 0 and <= uint.MaxValue) || ids[i].Key == "_Total") continue;
            var pid = (uint)ids[i].Value!.Value;
            var name = fileNames.TryGetValue(pid, out var file) && file.Length > 0 ? file : WithoutIndex(ids[i].Key);
            rows.Add(new(pid, name, cpu[i].Value, memory?[i].Value));
        }
        return rows;
    }

    static bool SameNames(IReadOnlyList<KeyValuePair<string, ulong?>> a, IReadOnlyList<KeyValuePair<string, ulong?>> b) =>
        a.Count == b.Count && a.Zip(b).All(p => p.First.Key == p.Second.Key);

    /// "chrome#12" is the thirteenth process with the name "chrome".
    public static string WithoutIndex(string instance) => Regex.Replace(instance, @"#\d+$", "");

    /// One row for each program: all processes with the same file name together.
    /// CPU is the share of the whole PC (all processors), as in Task Manager. `CpuTicks` are 100 ns.
    public static IReadOnlyList<ProcessGroup> GroupProcesses(
        IReadOnlyList<ProcessSample> before, IReadOnlyList<ProcessSample> after, double seconds, int processors)
    {
        var earlier = new Dictionary<uint, ProcessSample>();
        foreach (var p in before) earlier[p.Pid] = p;
        return after.GroupBy(p => p.Name, StringComparer.OrdinalIgnoreCase).Select(group =>
        {
            double? cpu = null;
            ulong? memory = null;
            foreach (var p in group)
            {
                if (p.Memory is { } m) memory = (memory ?? 0) + m;
                // A new process, or an id that another program had before, has no first sample.
                if (processors > 0 && earlier.TryGetValue(p.Pid, out var old) && old.Name.Equals(p.Name, StringComparison.OrdinalIgnoreCase)
                    && old.CpuTicks is { } first && p.CpuTicks is { } last && PerSecond(first, last, seconds) is { } rate)
                    cpu = (cpu ?? 0) + rate / 10_000_000 / processors * 100;
            }
            return new ProcessGroup(
                group.First().Name, group.Count(), cpu is { } c ? Math.Min(100, c) : null, memory,
                group.MaxBy(p => p.Memory ?? 0)!.Pid);
        }).ToList();
    }

    public static IReadOnlyList<ProcessGroup> TopByCpu(IEnumerable<ProcessGroup> groups, int count) =>
        groups.Where(g => g.Cpu > 0).OrderByDescending(g => g.Cpu).ThenBy(g => g.Name, StringComparer.Ordinal).Take(count).ToList();

    public static IReadOnlyList<ProcessGroup> TopByMemory(IEnumerable<ProcessGroup> groups, int count) =>
        groups.Where(g => g.Memory > 0).OrderByDescending(g => g.Memory).ThenBy(g => g.Name, StringComparer.Ordinal).Take(count).ToList();

    // MARK: Privacy

    static readonly Regex Address = new(
        @"(?<![0-9.])(?:\d{1,3}\.){3}\d{1,3}(?![0-9.])|(?<![0-9a-z])(?:[0-9a-f]{2}-){5}[0-9a-f]{2}(?![0-9a-z])|(?<![0-9a-z:])(?:[0-9a-f]{0,4}:){2,}[0-9a-f]{0,4}(?![0-9a-z:])",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    /// Hides the private words (user name, computer name) and any IP or MAC address in a line.
    /// A volume label or a network name is text that a person wrote, so it can hold them.
    public static string Private(string line, IEnumerable<string> secrets)
    {
        foreach (var secret in secrets.Where(s => !string.IsNullOrWhiteSpace(s)).OrderByDescending(s => s.Length))
            line = Regex.Replace(
                line, $@"(?<![\p{{L}}\p{{N}}]){Regex.Escape(secret)}(?![\p{{L}}\p{{N}}])", "[hidden]",
                RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        return Address.Replace(line, "[hidden]");
    }
}
