using System.Diagnostics;
using System.Runtime.InteropServices;
using Heron.Core;
using Heron.Probe;
using Sampler = Heron.Probe.Sampler;

namespace Heron.App;

/// <summary>Reads this PC with the code of the probe. It only reads, and it needs no administrator rights.
/// A rate comes from this read and the one before it.</summary>
public sealed class WindowsHardware : IHardwareSource
{
    const string CoreTime = @"\Processor Information(*)\% Processor Time";
    const string EngineLoad = @"\GPU Engine(*)\Utilization Percentage";
    const string GpuMemory = @"\GPU Adapter Memory(*)\Dedicated Usage";
    const string DiskRead = @"\PhysicalDisk(*)\Disk Read Bytes/sec";
    const string DiskWrite = @"\PhysicalDisk(*)\Disk Write Bytes/sec";
    const string DriveRead = @"\LogicalDisk(*)\Disk Read Bytes/sec";
    const string DriveWrite = @"\LogicalDisk(*)\Disk Write Bytes/sec";
    const string ProcessId = @"\Process(*)\ID Process";
    const string ProcessTime = @"\Process(*)\% Processor Time";
    const string ProcessMemory = @"\Process(*)\Working Set - Private";
    /// <summary>How many programs of each list get the name that their maker gave them.</summary>
    const int NamedPrograms = 10;

    // Each group has its own query, so a broken group does not spoil another.
    readonly CounterQuery gpu = new(EngineLoad, GpuMemory);
    readonly CounterQuery disks = new(DiskRead, DiskWrite);
    readonly CounterQuery drives = new(DriveRead, DriveWrite);
    readonly CounterQuery cores = new(CoreTime);
    /// <summary>Open only while a surface shows the processes: it is the costly one.</summary>
    CounterQuery? processes;

    readonly int processors = (int)Probe.Native.GetActiveProcessorCount(Probe.Native.AllProcessorGroups);
    // These cannot change while the PC runs.
    readonly string? cpuName = Try(Sampler.CpuName);
    readonly int? cpuCores = Try(Sampler.CpuCores);
    readonly IReadOnlyList<ModuleReading> modules =
        [.. (Try(Sampler.MemoryModules) ?? []).Select(m => new ModuleReading(m.Slot, m.Bytes, m.Kind, m.Speed, m.Maker, m.Part))];
    readonly Dictionary<string, string> programNames = [];

    (ulong Idle, ulong Kernel, ulong User)? cpuBefore;
    (uint? Index, ulong In, ulong Out, long At)? networkBefore;
    (IReadOnlyList<ProcessSample> Rows, long At)? processesBefore;
    (IReadOnlyList<GpuAdapter>? List, long At)? adapters;
    (string Letters, Dictionary<string, DriveModel> Of, long At)? models;
    (double? Health, long At)? batteryHealth;

    public Snapshot Read(bool withProcesses) => new(
        DateTimeOffset.Now, Try(Cpu), Try(Gpu), Try(Memory), Try(Network), Try(Disk), Try(Battery),
        Try(() => Sampler.Uptime()), Try(() => Processes(withProcesses)) ?? []);

    /// <summary>One reading that fails must not stop the others: it is no reading.</summary>
    static T? Try<T>(Func<T?> read)
    {
        try { return read(); }
        catch (Exception e) when (e is ExternalException or IOException or UnauthorizedAccessException or InvalidOperationException
            or ArgumentException or ArithmeticException or DllNotFoundException or EntryPointNotFoundException)
        {
            Debug.WriteLine($"A reading failed: {e.GetType().Name}");
            return default;
        }
    }

    CpuReading? Cpu()
    {
        var loads = Try(() => cores.Collect() && cores.Values(CoreTime) is { } values ? ProbeMath.CoreLoads(values) : null);
        // One that is missing would give the others a wrong number.
        if (loads?.Count != processors) loads = null;
        double? load;
        (double User, double System)? parts = null;
        // GetSystemTimes covers one group of 64 processors.
        if (processors > 64) load = loads?.Average();
        else
        {
            var now = Sampler.CpuTimes();
            load = cpuBefore is { } before && now is { } after ? ProbeMath.CpuLoad(before, after) : null;
            parts = cpuBefore is { } b && now is { } a ? ProbeMath.CpuParts(b, a) : null;
            cpuBefore = now;
        }
        // The probe does not read the clock, so Heron does not show it.
        return load is { } percent ? new(percent, cpuName, processors, cpuCores, null, loads, parts?.User, parts?.System) : null;
    }

    GpuReading? Gpu()
    {
        if (adapters is not { } known || Stopwatch.GetElapsedTime(known.At) > TimeSpan.FromMinutes(1))
            adapters = known = (Sampler.GpuAdapters(), Stopwatch.GetTimestamp());
        if (!gpu.Collect()) return null;
        var all = ProbeMath.Gpus(known.List, ProbeMath.GpuLoads(gpu.Values(EngineLoad) ?? []), ProbeMath.GpuMemory(gpu.Values(GpuMemory) ?? []));
        // One GPU: the one with the most memory of its own. The busiest one would change from read to read.
        return all.Where(g => g.Load is not null).MaxBy(g => g.DedicatedTotal ?? 0) is { } main
            ? new(main.Load!.Value, main.Name, main.DedicatedUsed, main.DedicatedTotal)
            {
                Others = [.. all.Where(g => g != main).SelectMany(g => g is { Name: { } name, Load: { } load } ? [(name, load)] : Array.Empty<(string, double)>())],
            } : null;
    }

    MemoryReading? Memory()
    {
        if (Sampler.Memory() is not { } memory) return null;
        var commit = Sampler.Commit();
        return new(memory.Used, memory.Total, null, commit?.Used, commit?.Limit) { Modules = modules };
    }

    NetworkReading? Network()
    {
        var index = Sampler.ActiveInterface();
        var now = Sampler.Interface(index);
        var at = Stopwatch.GetTimestamp();
        var before = networkBefore;
        networkBefore = now is { } n ? (index, n.In, n.Out, at) : null;
        if (now is not { } after || before is not { } b || b.Index != index) return null;
        var seconds = Stopwatch.GetElapsedTime(b.At, at).TotalSeconds;
        return ProbeMath.PerSecond(b.In, after.In, seconds) is { } down && ProbeMath.PerSecond(b.Out, after.Out, seconds) is { } up
            ? new(after.Name, after.Adapter, down, up) : null;
    }

    DiskReading? Disk()
    {
        var found = Sampler.Volumes();
        var letters = string.Concat(found.Select(v => v.Name));
        if (models is not { } known || known.Letters != letters || Stopwatch.GetElapsedTime(known.At) > TimeSpan.FromMinutes(5))
        {
            Dictionary<string, DriveModel> of = [];
            foreach (var v in found) if (Try(() => Sampler.Drive(v.Name)) is { } model) of[v.Name] = model;
            models = known = (letters, of, Stopwatch.GetTimestamp());
        }
        var rates = drives.Collect() ? ProbeMath.DriveRates(drives.Values(DriveRead) ?? [], drives.Values(DriveWrite) ?? []) : [];
        var volumes = found.Select(v =>
        {
            var (model, own) = (known.Of.GetValueOrDefault(v.Name), rates.GetValueOrDefault(v.Name));
            return new VolumeReading(v.Name, v.Label, v.Total, v.Free)
            {
                Model = model?.Model, Kind = model?.Kind, External = model?.External == true, ReadPerSecond = own?.Read, WritePerSecond = own?.Write,
            };
        }).ToList();
        // The sum of all disks comes first.
        var rate = disks.Collect() ? ProbeMath.DiskRates(disks.Values(DiskRead) ?? [], disks.Values(DiskWrite) ?? []).FirstOrDefault() : null;
        return volumes.Count > 0 ? new(volumes, rate?.Read, rate?.Write) : null;
    }

    BatteryReading? Battery()
    {
        if (Sampler.Battery() is not { Percent: { } percent } battery) return null;
        if (batteryHealth is not { } known || Stopwatch.GetElapsedTime(known.At) > TimeSpan.FromMinutes(10))
            batteryHealth = known = (Health(), Stopwatch.GetTimestamp());
        return new(percent, battery.Charging == true, battery.OnAC == true, battery.Left, known.Health, null);
    }

    /// <summary>What a full charge holds now, of what it held when the battery was new. Two batteries count as one.</summary>
    static double? Health()
    {
        var all = Sampler.BatteryCapacities();
        // A capacity without a unit cannot be added to another.
        if (all.Count == 0 || all.Count > 1 && all.Any(b => b.Relative)) return null;
        return ProbeMath.Percent(all.Sum(b => (double)b.FullCharge), all.Sum(b => (double)b.Design));
    }

    IReadOnlyList<ProcessUse> Processes(bool wanted)
    {
        if (!wanted)
        {
            // An old sample would give the mean of the time with no surface open.
            processesBefore = null;
            processes?.Dispose();
            processes = null;
            return [];
        }
        processes ??= new CounterQuery(ProcessId, ProcessTime, ProcessMemory);
        if (!processes.Collect()) return [];
        var at = Stopwatch.GetTimestamp();
        if (processes.RawValues(ProcessId) is not { } ids || processes.RawValues(ProcessTime) is not { } times
            || ProbeMath.JoinProcesses(ids, times, processes.RawValues(ProcessMemory), Sampler.ProcessFileNames() ?? []) is not { } rows) return [];
        var before = processesBefore;
        processesBefore = (rows, at);
        var seconds = before is { } b ? Stopwatch.GetElapsedTime(b.At, at).TotalSeconds : 0;
        var groups = ProbeMath.GroupProcesses(before?.Rows ?? [], rows, seconds, processors);
        Name(ProbeMath.TopByCpu(groups, NamedPrograms).Concat(ProbeMath.TopByMemory(groups, NamedPrograms)));
        return groups.Select(g => new ProcessUse(
            programNames.GetValueOrDefault(g.Name) ?? WithoutExtension(g.Name), g.Count, g.Cpu, g.Memory ?? 0)).ToList();
    }

    /// <summary>Asks for the name of a program one time. A program that gives none keeps its file name.</summary>
    void Name(IEnumerable<ProcessGroup> top)
    {
        var unknown = top.Where(g => !programNames.ContainsKey(g.Name)).DistinctBy(g => g.Name).ToList();
        if (unknown.Count == 0) return;
        var found = Sampler.ProgramNames(unknown);
        foreach (var group in unknown) programNames[group.Name] = found.GetValueOrDefault(group.Name) ?? WithoutExtension(group.Name);
    }

    static string WithoutExtension(string file) => file.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? file[..^4] : file;

    public void Dispose()
    {
        gpu.Dispose();
        disks.Dispose();
        drives.Dispose();
        cores.Dispose();
        processes?.Dispose();
    }
}
