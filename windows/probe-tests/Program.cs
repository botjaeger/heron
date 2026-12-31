using System.Reflection;
using System.Runtime.InteropServices;
using Heron.Probe;

// A small console test with no test framework: every public static method of `Cases` is one case.
// Run: dotnet run --project windows/probe-tests
// The exit code is 1 when a case fails.

var failed = 0;
var cases = typeof(Cases).GetMethods(BindingFlags.Public | BindingFlags.Static | BindingFlags.DeclaredOnly);
foreach (var test in cases)
{
    try { test.Invoke(null, null); Console.WriteLine($"PASS {test.Name}"); }
    catch (TargetInvocationException e) { failed++; Console.WriteLine($"FAIL {test.Name}: {e.InnerException!.Message}"); }
}
Console.WriteLine($"{cases.Length} cases, {failed} failed");
return failed == 0 && cases.Length > 0 ? 0 : 1;

static class Check
{
    public static void Equal<T>(T expected, T actual, string what = "")
    {
        if (!EqualityComparer<T>.Default.Equals(expected, actual))
            throw new Exception($"{what} expected <{expected?.ToString() ?? "null"}>, got <{actual?.ToString() ?? "null"}>".Trim());
    }

    public static void Near(double expected, double? actual)
    {
        if (actual is not { } v || Math.Abs(v - expected) > 1e-6) throw new Exception($"expected <{expected}>, got <{actual?.ToString() ?? "null"}>");
    }

    public static void Sequence<T>(IEnumerable<T> expected, IEnumerable<T> actual) =>
        Equal(string.Join(" | ", expected), string.Join(" | ", actual));
}

static class Cases
{
    const uint Unknown = 0xFFFFFFFF, SystemBattery = 0x80000000, Relative = 0x40000000, Ups = 0x20000000;

    static KeyValuePair<string, double> V(string name, double value) => new(name, value);
    static KeyValuePair<string, ulong?> R(string name, ulong? value) => new(name, value);

    // MARK: Missing readings make no line

    public static void AnEmptyPcPrintsOnlyTheMissingLine() =>
        Check.Sequence(
            ["Not available on this PC: CPU name, CPU cores, CPU load, CPU load parts, load of each core, GPU, memory, committed memory, memory modules, volumes, disk rate, "
                + "network, battery, uptime, top programs by CPU, top programs by memory"], Report.Lines(new Readings()));

    public static void ADesktopWithoutBatteryHasNoBatteryLine()
    {
        var lines = Report.Lines(Full() with { Battery = ProbeMath.Battery(1, 128, 255, Unknown), BatteryCapacities = [] });
        Check.Equal(false, lines.Any(l => l.StartsWith("Battery") || l.StartsWith("On AC")), "battery line");
        Check.Equal("Not available on this PC: battery", lines[^1]);
    }

    public static void UnknownBatteryFieldsAreLeftOut()
    {
        var state = ProbeMath.Battery(255, 255, 57, Unknown);
        Check.Equal(new BatteryState(57, null, null, null), state);
        var lines = Report.Lines(Full() with { Battery = state, BatteryCapacities = [] });
        Check.Sequence(["Battery: 57%"], lines.Where(l => l.StartsWith("Battery") || l.StartsWith("On AC")));
        Check.Equal("Not available on this PC: power source, battery charging, battery time left, battery capacity", lines[^1]);
    }

    public static void NoGpuCountersKeepsTheNameAndPrintsNoLoad()
    {
        var gpus = ProbeMath.Gpus([new(7, "Card", 1024, false)], ProbeMath.GpuLoads([]), ProbeMath.GpuMemory([]));
        var lines = Report.Lines(Full() with { Gpus = gpus });
        Check.Sequence(["GPU: Card"], lines.Where(l => l.StartsWith("GPU")));
        Check.Equal("Not available on this PC: GPU load, GPU dedicated memory", lines[^1]);
    }

    public static void NoGpuAtAllPrintsNoGpuLine()
    {
        // The software adapter of Windows is not a GPU, also when it has counters.
        var gpus = ProbeMath.Gpus([new(9, "Microsoft Basic Render Driver", 0, true)], new() { [9] = 3 }, new() { [9] = 0 });
        Check.Equal(0, gpus.Count);
        var lines = Report.Lines(Full() with { Gpus = gpus });
        Check.Equal(false, lines.Any(l => l.StartsWith("GPU")), "GPU line");
        Check.Equal("Not available on this PC: GPU", lines[^1]);
    }

    public static void ANetworkWithNoRateKeepsItsName()
    {
        var lines = Report.Lines(Full() with { NetworkRate = null });
        Check.Sequence(["Network: Wi-Fi (Adapter)"], lines.Where(l => l.StartsWith("Network")));
        Check.Equal("Not available on this PC: network rate", lines[^1]);
    }

    public static void AFullPcHasNoMissingLineAndNoPlaceholder() =>
        Check.Sequence(
            [
                "CPU: Chip", "CPU cores: 8", "CPU load: 12.3%", "CPU load parts: user 10.0%, system 2.3%", "Load of each core: 0=1% 1=99%",
                "GPU: Card", "GPU load: 0.0%", "GPU dedicated memory: 1.00 GB used of 8.00 GB",
                "Memory: 6.00 GB used of 16.00 GB", "Committed memory: 9.00 GB of 20.00 GB", "Memory module: A2, 16.00 GB, DDR5, 6000 MHz, Maker, Part",
                "Volume C: \"Windows\": 100.00 GB free of 500.00 GB", "Drive C: Model, NVMe SSD", "Drive C: read 1.0 KB/s, write 0 B/s",
                "Disk rate, all disks: read 1.0 KB/s, write 0 B/s",
                "Network: Wi-Fi (Adapter)", "Network rate: down 122.1 KB/s (1.0 Mbps), up 125 B/s (1.0 Kbps)",
                "Battery: 80%", "On AC power: no", "Battery charging: no", "Battery time left: 1 h 30 min",
                "Battery full charge: 90.0% of the design capacity (45000 of 50000 mWh)",
                "Up time: 1 d 2 h 3 min",
                "Top programs by CPU:", "  5.0%  Browser (b.exe), 3 processes", "Top programs by memory:", "  512.0 MB  c.exe",
            ], Report.Lines(Full()));

    static Readings Full()
    {
        const ulong gb = 1UL << 30;
        return new()
        {
            CpuName = "Chip", CpuCores = 8, CpuLoad = 12.34, CpuParts = (10, 2.34), CoreLoads = [1, 99],
            Gpus = [new("Card", 0, gb, 8 * gb)],
            Memory = (16 * gb, 6 * gb), Commit = (9 * gb, 20 * gb), Modules = [new("A2", 16 * gb, "DDR5", 6000, "Maker", "Part")],
            Volumes = [new("C:", "Windows", 500 * gb, 100 * gb)], Drives = new Dictionary<string, DriveModel> { ["C:"] = new("Model", "NVMe SSD", false) },
            DriveRates = new Dictionary<string, DiskRate> { ["C:"] = new("C:", 1024, 0) }, DiskRates = [new("all disks", 1024, 0)],
            Network = ("Wi-Fi", "Adapter"), NetworkRate = (125_000, 125),
            Battery = new(80, false, false, TimeSpan.FromMinutes(90)), BatteryCapacities = [new(45000, 50000, false)],
            Uptime = new TimeSpan(1, 2, 3, 4),
            TopCpu = [new("b.exe", 3, 5, null, 1)], TopMemory = [new("c.exe", 1, null, gb / 2, 2)],
            ProgramNames = new Dictionary<string, string> { ["b.exe"] = "Browser" },
        };
    }

    // MARK: Battery

    public static void BatteryFlagsAreRead()
    {
        Check.Equal(new BatteryState(100, true, true, null), ProbeMath.Battery(1, 1 | 8, 100, Unknown));
        Check.Equal(new BatteryState(3, false, false, TimeSpan.FromSeconds(600)), ProbeMath.Battery(0, 4, 3, 600));
        Check.Equal(new BatteryState(0, false, false, null), ProbeMath.Battery(0, 4, 0, 0), "an empty battery is a real 0%");
    }

    public static void BatteryTimeNeedsBatteryPower()
    {
        Check.Equal(null, ProbeMath.Battery(1, 1, 90, 3600)!.Left, "on AC");
        Check.Equal(null, ProbeMath.Battery(255, 1, 90, 3600)!.Left, "power source unknown");
        Check.Equal(null, ProbeMath.Battery(0, 1, 90, Unknown)!.Left, "unknown time");
    }

    public static void ABatteryWithNothingKnownIsNoBattery()
    {
        Check.Equal(null, ProbeMath.Battery(255, 255, 255, Unknown));
        Check.Equal(null, ProbeMath.Battery(1, 128, 100, 0), "the no battery flag wins over a percent");
    }

    public static void BatteryCapacityNeedsBothValues()
    {
        Check.Equal(new BatteryCapacity(40, 50, false), ProbeMath.Capacity(SystemBattery, 40, 50));
        Check.Equal(new BatteryCapacity(40, 50, true), ProbeMath.Capacity(SystemBattery | Relative, 40, 50));
        Check.Equal(null, ProbeMath.Capacity(SystemBattery, Unknown, 50), "unknown full charge");
        Check.Equal(null, ProbeMath.Capacity(SystemBattery, 40, Unknown), "unknown design");
        Check.Equal(null, ProbeMath.Capacity(SystemBattery, 0, 50), "zero full charge");
        Check.Equal(null, ProbeMath.Capacity(SystemBattery, 40, 0), "zero design");
        Check.Equal(null, ProbeMath.Capacity(SystemBattery | Ups, 40, 50), "UPS");
        Check.Equal(null, ProbeMath.Capacity(0, 40, 50), "not a system battery");
    }

    // MARK: Rates

    public static void ACounterThatGoesBackwardsHasNoRate()
    {
        Check.Equal(null, ProbeMath.Delta(10, 9));
        Check.Equal(null, ProbeMath.PerSecond(10, 9, 1));
        Check.Equal(null, ProbeMath.PerSecond(ulong.MaxValue, 5, 1));
        Check.Equal(null, ProbeMath.CpuLoad((100, 200, 50), (90, 300, 60)), "idle");
        Check.Equal(null, ProbeMath.CpuLoad((100, 200, 50), (110, 190, 60)), "kernel");
        Check.Equal(null, ProbeMath.CpuLoad((100, 200, 50), (110, 300, 40)), "user");
    }

    public static void ZeroElapsedTimeHasNoRate()
    {
        Check.Equal(null, ProbeMath.PerSecond(1, 2, 0));
        Check.Equal(null, ProbeMath.PerSecond(1, 2, -1));
        Check.Equal(null, ProbeMath.PerSecond(1, 2, double.NaN));
        Check.Equal(null, ProbeMath.CpuLoad((1, 2, 3), (1, 2, 3)));
        var p = new ProcessSample(1, "a.exe", 5, 10);
        Check.Equal(null, ProbeMath.GroupProcesses([p], [p with { CpuTicks = 9 }], 0, 4)[0].Cpu);
    }

    public static void RatesAndLoadsAreRight()
    {
        Check.Near(500, ProbeMath.PerSecond(1000, 2000, 2));
        Check.Near(0, ProbeMath.PerSecond(1000, 1000, 1));
        // Kernel time holds the idle time: 100 of kernel, 80 of it idle, 100 of user. Busy is 120 of 200.
        Check.Near(60, ProbeMath.CpuLoad((0, 0, 0), (80, 100, 100)));
        Check.Near(0, ProbeMath.CpuLoad((0, 0, 0), (101, 100, 0)));
        // Its two parts: 100 of 200 for the programs, 20 of 200 for Windows. Together they are the load.
        Check.Equal((50.0, 10.0), ProbeMath.CpuParts((0, 0, 0), (80, 100, 100))!.Value);
        Check.Equal(null, ProbeMath.CpuParts((100, 200, 50), (110, 300, 40)), "a counter that goes back");
        Check.Equal(null, ProbeMath.Percent(1, 0));
    }

    public static void CoresAreSortedByNumberAndSumsAreLeftOut() =>
        Check.Sequence(
            [1.0, 2, 10, 100, 0],
            ProbeMath.CoreLoads([V("0,10", 10), V("0,2", 2), V("0,1", 1), V("0,_Total", 50), V("_Total", 50), V("1,1", -3), V("1,0", 104), V("1,2", double.NaN)]));

    // MARK: Disks

    public static void AVolumeWithNoSizeIsLeftOut()
    {
        Check.Equal(null, ProbeMath.MakeVolume(@"E:\", "Card", 0, 0));
        Check.Equal(null, ProbeMath.MakeVolume(@"E:\", "Card", 10, 11), "more free than total");
        Check.Equal(new Volume("C:", null, 10, 0), ProbeMath.MakeVolume(@"C:\", " ", 10, 0), "a full disk is a real 0");
    }

    public static void DiskRatesJoinBothCounters()
    {
        Check.Sequence(
            [new DiskRate("all disks", 5, 7), new DiskRate("disk 0 (C: D:)", 1, 2), new DiskRate("disk 2", 3, 4), new DiskRate("disk 10 (E:)", 0, 0)],
            ProbeMath.DiskRates(
                [V("10 E:", 0), V("0 C: D:", 1), V("2", 3), V("_Total", 5), V("3 F:", 1)],
                [V("0 C: D:", 2), V("2", 4), V("10 E:", 0), V("_Total", 7)]));
        Check.Equal(0, ProbeMath.DiskRates([], []).Count);
    }

    // MARK: GPU

    const string Luid = "luid_0x00000001_0x0000C5B2_phys_0";

    public static void GpuLoadIsTheBusiestEngineOverAllProcesses()
    {
        var loads = ProbeMath.GpuLoads([
            V($"pid_1_{Luid}_eng_0_engtype_3D", 20), V($"pid_22_{Luid}_eng_0_engtype_3D", 15), V($"pid_1_{Luid}_eng_1_engtype_Copy", 30),
            V("pid_1_luid_0x00000000_0x0000AAAA_phys_0_eng_0_engtype_3D", 90), V("pid_2_luid_0x00000000_0x0000aaaa_phys_0_eng_0_engtype_3D", 90),
            V("something else", 99), V($"pid_3_{Luid}_eng_0_engtype_3D", double.NaN)]);
        Check.Equal(2, loads.Count);
        Check.Near(35, loads[0x1_0000_C5B2]);
        Check.Near(100, loads[0xAAAA]);
    }

    public static void GpusAreJoinedByTheirId()
    {
        var memory = ProbeMath.GpuMemory([V(Luid, 1000), V("luid_0x00000000_0x00000005_phys_0", 7)]);
        var gpus = ProbeMath.Gpus(
            [new(5, "Shared", 0, false), new(0x1_0000_C5B2, "Card ", 4000, false), new(5, "Shared", 0, false)],
            new() { [0x1_0000_C5B2] = 40 }, memory);
        Check.Sequence([new Gpu("Shared", null, null, null), new Gpu("Card", 40, 1000, 4000)], gpus);
        // DXGI failed: the counters stay, with no name.
        Check.Sequence([new Gpu(null, null, 7, null), new Gpu(null, 40, 1000, null)], ProbeMath.Gpus(null, new() { [0x1_0000_C5B2] = 40 }, memory));
    }

    // MARK: Processes

    public static void ProcessesAreGroupedByFileName()
    {
        var names = new Dictionary<uint, string> { [10] = "chrome.exe", [11] = "Chrome.exe", [12] = "code.exe" };
        IReadOnlyList<ProcessSample> Sample(ulong a, ulong b, ulong c, ulong d) => ProbeMath.JoinProcesses(
            [R("Idle", 0), R("chrome", 10), R("chrome#1", 11), R("code", 12), R("other#2", 13), R("_Total", 0)],
            [R("Idle", 999), R("chrome", a), R("chrome#1", b), R("code", c), R("other#2", d), R("_Total", 999)],
            [R("Idle", 1), R("chrome", 100), R("chrome#1", 200), R("code", 50), R("other#2", 5), R("_Total", 999)], names)!;
        // Two processors for one second hold 20 000 000 ticks of 100 ns.
        var groups = ProbeMath.GroupProcesses(Sample(0, 0, 100, 0), Sample(2_000_000, 4_000_000, 90, 0), 1, 2);
        Check.Sequence(["chrome.exe", "code.exe", "other"], groups.Select(g => g.Name));
        Check.Near(30, groups[0].Cpu);
        Check.Equal(2, groups[0].Count);
        Check.Equal(300UL, groups[0].Memory);
        Check.Equal(11u, groups[0].LargestPid);
        Check.Equal(null, groups[1].Cpu, "a counter that went backwards");
        Check.Sequence(["chrome.exe"], ProbeMath.TopByCpu(groups, 5).Select(g => g.Name));
        Check.Sequence(["chrome.exe", "code.exe"], ProbeMath.TopByMemory(groups, 2).Select(g => g.Name));
    }

    public static void AProcessWithoutAFirstSampleHasNoCpuValue()
    {
        var groups = ProbeMath.GroupProcesses(
            [new(5, "old.exe", 0, 1), new(7, "unread.exe", null, 1)],
            [new(5, "new.exe", 9_000_000, 1), new(6, "born.exe", 9_000_000, 1), new(7, "unread.exe", 9_000_000, 1)], 1, 1);
        Check.Equal(3, groups.Count);
        Check.Equal(true, groups.All(g => g.Cpu is null), "no CPU value");
    }

    public static void ColumnsThatDoNotMatchAreNotJoined()
    {
        var none = new Dictionary<uint, string>();
        Check.Equal(null, ProbeMath.JoinProcesses([R("a", 1), R("b", 2)], [R("a", 1)], null, none));
        Check.Equal(null, ProbeMath.JoinProcesses([R("a", 1), R("b", 2)], [R("b", 1), R("a", 1)], null, none));
        Check.Equal(null, ProbeMath.JoinProcesses([R("a", 1)], [R("a", 1)], [R("b", 1)], none)![0].Memory, "memory column");
        Check.Equal(0, ProbeMath.JoinProcesses([R("a", null)], [R("a", 1)], null, none)!.Count, "unknown id");
    }

    // MARK: CPU name

    static byte[] Smbios(byte status, params string[] texts)
    {
        var table = new List<byte> { 0, 4, 0, 0, 0, 0 }; // a structure without texts
        var cpu = new byte[0x1A];
        cpu[0] = 4; cpu[1] = 0x1A; cpu[0x10] = 2; cpu[0x18] = status;
        table.AddRange(cpu);
        foreach (var t in texts) { table.AddRange(t.Select(c => (byte)c)); table.Add(0); }
        table.Add(0);
        table.AddRange([127, 4, 0, 0, 0, 0]);
        return [0, 3, 0, 0, .. BitConverter.GetBytes(table.Count), .. table];
    }

    public static void TheCpuNameComesFromTheFittedProcessor()
    {
        Check.Equal("Chip(R) 9 HX", ProbeMath.CpuName(Smbios(0x41, "Socket", " Chip(R)  9 HX  ")));
        Check.Equal(null, ProbeMath.CpuName(Smbios(0x01, "Socket", "Chip")), "empty socket");
        Check.Equal(null, ProbeMath.CpuName(Smbios(0x41, "Socket", "To Be Filled By O.E.M.")), "filler");
        Check.Equal(null, ProbeMath.CpuName(Smbios(0x41, "Socket")), "missing text");
    }

    /// The bytes of one structure: its type, its size, the fields, then its texts.
    static byte[] Part(byte type, int size, Action<byte[]> fill, params string[] texts)
    {
        var data = new byte[size];
        (data[0], data[1]) = (type, (byte)size);
        fill(data);
        return [.. data, .. texts.SelectMany(t => t.Select(c => (byte)c).Append((byte)0)), .. texts.Length == 0 ? new byte[2] : new byte[1]];
    }

    static byte[] Table(params byte[][] parts) => [0, 3, 0, 0, .. BitConverter.GetBytes(parts.Sum(p => p.Length)), .. parts.SelectMany(p => p)];

    static byte[] Module(ushort size, byte type = 0x1A, ushort speed = 3600, ushort set = 3200, uint longSize = 0, params string[] texts) => Part(17, 0x22, d =>
    {
        BitConverter.TryWriteBytes(d.AsSpan(0x0C), size);
        (d[0x10], d[0x12], d[0x17], d[0x18], d[0x1A]) = (1, type, 2, 3, 4);
        BitConverter.TryWriteBytes(d.AsSpan(0x15), speed);
        BitConverter.TryWriteBytes(d.AsSpan(0x1C), longSize);
        BitConverter.TryWriteBytes(d.AsSpan(0x20), set);
    }, texts.Length > 0 ? texts : ["DIMM_A2", "Maker", "SERIAL-1", "PART-1  "]);

    public static void TheCoresAreTheSumOfTheFittedProcessors()
    {
        static byte[] Cpu(byte status, byte cores, ushort more = 0) => Part(4, 0x30, d =>
        {
            (d[0x18], d[0x23]) = (status, cores);
            BitConverter.TryWriteBytes(d.AsSpan(0x2A), more);
        });
        Check.Equal(6, ProbeMath.CpuCores(Table(Cpu(0x41, 6))));
        Check.Equal(12, ProbeMath.CpuCores(Table(Cpu(0x41, 6), Cpu(0x41, 6), Cpu(0x00, 6))), "two of three sockets");
        Check.Equal(300, ProbeMath.CpuCores(Table(Cpu(0x41, 255, 300))), "more than one byte holds");
        Check.Equal(null, ProbeMath.CpuCores(Table(Cpu(0x41, 6), Cpu(0x41, 0))), "one that is not known");
        Check.Equal(null, ProbeMath.CpuCores(Smbios(0x41, "Socket", "Chip")), "an old, short structure");
    }

    public static void EachFittedMemoryModuleIsRead()
    {
        const ulong gb = 1UL << 30;
        Check.Equal(new MemoryModule("DIMM_A2", 8 * gb, "DDR4", 3200, "Maker", "PART-1"), ProbeMath.MemoryModules(Table(Module(8192), Module(0))).Single(), "an empty slot is left out");
        Check.Equal((64 * gb, "DDR5"), (ProbeMath.MemoryModules(Table(Module(0x7FFF, type: 0x22, longSize: 65536)))[0].Bytes, ProbeMath.MemoryModules(Table(Module(0x7FFF, type: 0x22, longSize: 65536)))[0].Kind), "the long size");
        Check.Equal(512UL << 10, ProbeMath.MemoryModules(Table(Module(0x8200)))[0].Bytes, "a size in KB");
        Check.Equal(0, ProbeMath.MemoryModules(Table(Module(0xFFFF))).Count, "an unknown size");
        Check.Equal(3600, ProbeMath.MemoryModules(Table(Module(8192, set: 0)))[0].Speed, "no set speed");
        var plain = ProbeMath.MemoryModules(Table(Module(8192, type: 2, speed: 0, set: 0, texts: ["A", "04CD", "S", "Not Specified"])))[0];
        Check.Equal(new MemoryModule("A", 8 * gb, null, null, null, null), plain, "a number for the maker and a filler");
        Check.Equal(false, Report.Lines(Full() with { Modules = ProbeMath.MemoryModules(Table(Module(8192))) }).Any(l => l.Contains("SERIAL")), "the serial number");
    }

    // MARK: Drives

    static byte[] Descriptor(int bus, string? vendor, string? product, bool removable = false)
    {
        var texts = new List<byte>();
        uint Put(string? text) { if (text is null) return 0; var at = (uint)(40 + texts.Count); texts.AddRange(text.Select(c => (byte)c)); texts.Add(0); return at; }
        var (v, p, s) = (Put(vendor), Put(product), Put("SERIAL-1"));
        var head = new byte[40];
        head[10] = removable ? (byte)1 : (byte)0;
        BitConverter.TryWriteBytes(head.AsSpan(12), v);
        BitConverter.TryWriteBytes(head.AsSpan(16), p);
        BitConverter.TryWriteBytes(head.AsSpan(24), s);
        BitConverter.TryWriteBytes(head.AsSpan(28), bus);
        return [.. head, .. texts];
    }

    public static void ADriveHasItsModelAndItsKind()
    {
        Check.Equal(new DriveModel("Samsung SSD 990 PRO 1TB", "NVMe SSD", false), ProbeMath.Drive(Descriptor(17, null, "Samsung SSD 990 PRO 1TB   "), false));
        Check.Equal(new DriveModel("KINGSTON SA400", "SATA SSD", false), ProbeMath.Drive(Descriptor(11, "ATA     ", "KINGSTON SA400"), false));
        Check.Equal(new DriveModel("WDC WD10", "Hard drive", false), ProbeMath.Drive(Descriptor(11, null, "WDC WD10"), true));
        Check.Equal(new DriveModel("Seagate Expansion", "USB hard drive", true), ProbeMath.Drive(Descriptor(7, "Seagate ", "Expansion"), true));
        Check.Equal(new DriveModel("Disk", null, false), ProbeMath.Drive(Descriptor(11, null, "Disk"), null), "a SATA disk that does not say what it is");
        Check.Equal(new DriveModel(null, null, true), ProbeMath.Drive(Descriptor(12, null, null, removable: true), null));
        var whole = Descriptor(17, "Maker", "Model");
        for (var i = 0; i < whole.Length; i++) ProbeMath.Drive(whole.AsSpan(0, i), false);
        Check.Equal(false, ProbeMath.Drive(whole, false).ToString().Contains("SERIAL"), "the serial number");
    }

    public static void EachDriveLetterHasItsRate()
    {
        KeyValuePair<string, double>[] read = [new("_Total", 9), new("C:", 5), new("HarddiskVolume4", 1), new("D:", 0), new("E:", 3)], write = [new("_Total", 9), new("HarddiskVolume4", 1), new("C:", 7), new("D:", 0), new("E:", double.NaN)];
        Check.Equal("C: 5 7 | D: 0 0", string.Join(" | ", ProbeMath.DriveRates(read, write).Values.Select(r => $"{r.Name} {r.Read} {r.Write}")));
    }

    public static void ABrokenFirmwareTableGivesNoNameAndNoCrash()
    {
        var table = Smbios(0x41, "Socket", "Chip");
        // Every cut keeps the name whole or gives none.
        for (var length = 0; length < table.Length; length++)
            if (ProbeMath.CpuName(table.AsSpan(0, length)) is { } name) Check.Equal("Chip", name);
        var random = new Random(1);
        for (var i = 0; i < 20_000; i++)
        {
            var noise = new byte[random.Next(200)];
            random.NextBytes(noise);
            ProbeMath.CpuName(noise);
            ProbeMath.CpuCores(noise);
            ProbeMath.MemoryModules(noise);
            ProbeMath.Drive(noise, null);
        }
        var modules = Table(Module(8192), Module(8192));
        for (var i = 0; i < 20_000; i++)
        {
            var broken = modules.ToArray();
            for (var n = 0; n < 4; n++) broken[random.Next(4, broken.Length)] = (byte)random.Next(256);
            ProbeMath.MemoryModules(broken);
        }
    }

    // MARK: Privacy

    public static void PrivateWordsAndAddressesAreHidden()
    {
        Check.Equal("Volume C: \"[hidden] disk\"", ProbeMath.Private("Volume C: \"ANNA disk\"", ["anna", "PC-1"]));
        Check.Equal("[hidden]'s net", ProbeMath.Private("PC-1's net", ["anna", "PC-1", ""]));
        Check.Equal("Annabelle.exe", ProbeMath.Private("Annabelle.exe", ["anna"]), "part of a longer word");
        Check.Equal("VPN [hidden] / [hidden] / [hidden] / [hidden]", ProbeMath.Private("VPN 10.0.0.12 / 00-1A-2B-3C-4D-5E / 00:1a:2b:3c:4d:5e / fe80::1", []));
        foreach (var line in Report.Lines(Full()).Append("Disk rate, disk 0 (C: D:): read 1.0 KB/s"))
            Check.Equal(line, ProbeMath.Private(line, ["anna"]), "a normal line");
    }

    /// "C::" reads as an IPv6 address, so a drive with no label must not print it.
    public static void ADriveWithNoLabelKeepsItsLetter()
    {
        var lines = Report.Lines(Full() with { Volumes = [new("C:", null, 1UL << 40, 1UL << 30)] }).Select(l => ProbeMath.Private(l, []));
        Check.Equal("Volume C: 1.00 GB free of 1.00 TB", lines.Single(l => l.StartsWith("Volume")));
    }

    // MARK: Structure layouts. The numbers come from a C compiler with the Windows types.

    public static unsafe void StructuresMatchTheCLayout()
    {
        Check.Sequence(
            [104, 12, 48, 24, 1352, 568, 32, 12, 36, 312],
            [sizeof(PerformanceInformation), sizeof(SystemPowerStatus), sizeof(PdhRawItem), sizeof(PdhFormattedItem), sizeof(InterfaceRow),
                sizeof(ProcessEntry), sizeof(DeviceInterfaceData), sizeof(BatteryQuery), sizeof(BatteryInformation), sizeof(AdapterDescription)]);
        static int At<T>(string field) => (int)Marshal.OffsetOf<T>(field);
        Check.Sequence(
            [8, 32, 40, 80, 4],
            [At<PerformanceInformation>("CommitTotal"), At<PerformanceInformation>("PhysicalTotal"), At<PerformanceInformation>("PhysicalAvailable"),
                At<PerformanceInformation>("PageSize"), At<SystemPowerStatus>("BatteryLifeTime")]);
    }
}
