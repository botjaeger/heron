using System.Diagnostics;
using Heron.Probe;

// Prints every reading Heron can take on this PC, once, then exits. Rates need two samples, 1 s apart.
// It only reads: no administrator rights, no driver, no change to the system.

const string coreTime = @"\Processor Information(*)\% Processor Time";
const string engineLoad = @"\GPU Engine(*)\Utilization Percentage";
const string gpuMemory = @"\GPU Adapter Memory(*)\Dedicated Usage";
const string diskRead = @"\PhysicalDisk(*)\Disk Read Bytes/sec";
const string diskWrite = @"\PhysicalDisk(*)\Disk Write Bytes/sec";
const string driveRead = @"\LogicalDisk(*)\Disk Read Bytes/sec";
const string driveWrite = @"\LogicalDisk(*)\Disk Write Bytes/sec";
const string processId = @"\Process(*)\ID Process";
const string processTime = @"\Process(*)\% Processor Time";
const string processMemory = @"\Process(*)\Working Set - Private";

// One reading that fails must not stop the others. The reason goes to stderr, as a type and a code only:
// a message can hold a path with the user name.
static T? Try<T>(string name, Func<T?> read)
{
    try { return read(); }
    catch (Exception e)
    {
        Console.Error.WriteLine($"({name} failed: {e.GetType().Name} 0x{e.HResult:X8})");
        return default;
    }
}

// Each group has its own query, so a broken group does not spoil the collection of another.
using var cores = Try("processor counters", () => new CounterQuery(coreTime));
using var gpu = Try("GPU counters", () => new CounterQuery(engineLoad, gpuMemory));
using var disks = Try("disk counters", () => new CounterQuery(diskRead, diskWrite));
using var drives = Try("drive counters", () => new CounterQuery(driveRead, driveWrite));
using var processes = Try("process counters", () => new CounterQuery(processId, processTime, processMemory));

// First sample.
var cpuBefore = Try("CPU", Sampler.CpuTimes);
Try("processor counters", () => cores?.Collect());
Try("GPU counters", () => gpu?.Collect());
Try("disk counters", () => disks?.Collect());
Try("drive counters", () => drives?.Collect());
var networkIndex = Try("network", Sampler.ActiveInterface);
var networkBefore = Try("network", () => Sampler.Interface(networkIndex));
var networkClock = Stopwatch.StartNew();
var (processesBefore, processesBeforeAt) = Processes();

Thread.Sleep(1000);

// Second sample. The clock of each rate stops next to its own reading.
var cpuAfter = Try("CPU", Sampler.CpuTimes);
var networkAfter = Try("network", () => Sampler.Interface(networkIndex));
var networkSeconds = networkClock.Elapsed.TotalSeconds;
var (processesAfter, processesAfterAt) = Processes();
Try("processor counters", () => cores?.Collect());
Try("GPU counters", () => gpu?.Collect());
Try("disk counters", () => disks?.Collect());
Try("drive counters", () => drives?.Collect());

var processors = Try("processor count", () => (int)Native.GetActiveProcessorCount(Native.AllProcessorGroups));
var coreLoads = Try("processor counters", () => cores?.Values(coreTime) is { } v ? ProbeMath.CoreLoads(v) : null) ?? [];
var processSeconds = Stopwatch.GetElapsedTime(processesBeforeAt, processesAfterAt).TotalSeconds;
var groups = Try("processes", () => processesAfter is { } after
    ? ProbeMath.GroupProcesses(processesBefore ?? [], after, processSeconds, processors) : null) ?? [];
var topCpu = ProbeMath.TopByCpu(groups, 5);
var topMemory = ProbeMath.TopByMemory(groups, 5);

var volumes = Try("volumes", Sampler.Volumes) ?? [];
var models = new Dictionary<string, DriveModel>();
foreach (var v in volumes) if (Try("drive model", () => Sampler.Drive(v.Name)) is { } model) models[v.Name] = model;

var readings = new Readings
{
    CpuName = Try("CPU name", Sampler.CpuName),
    CpuCores = Try("CPU cores", Sampler.CpuCores),
    // GetSystemTimes covers one processor group (64 processors). A bigger PC uses the mean of its processors.
    CpuLoad = processors > 64 ? (coreLoads.Count > 0 ? coreLoads.Average() : null)
        : cpuBefore is { } c0 && cpuAfter is { } c1 ? ProbeMath.CpuLoad(c0, c1) : null,
    CpuParts = processors <= 64 && cpuBefore is { } p0 && cpuAfter is { } p1 ? ProbeMath.CpuParts(p0, p1) : null,
    CoreLoads = coreLoads,
    Gpus = Try("GPU", () => ProbeMath.Gpus(
        Try("GPU adapters", Sampler.GpuAdapters),
        ProbeMath.GpuLoads(gpu?.Values(engineLoad) ?? []), ProbeMath.GpuMemory(gpu?.Values(gpuMemory) ?? []))) ?? [],
    Memory = Try("memory", Sampler.Memory),
    Commit = Try("committed memory", Sampler.Commit),
    Modules = Try("memory modules", Sampler.MemoryModules) ?? [],
    Volumes = volumes,
    Drives = models,
    DriveRates = Try("drive counters", () => ProbeMath.DriveRates(drives?.Values(driveRead) ?? [], drives?.Values(driveWrite) ?? [])) ?? [],
    DiskRates = Try("disk counters", () => ProbeMath.DiskRates(disks?.Values(diskRead) ?? [], disks?.Values(diskWrite) ?? [])) ?? [],
    Network = networkAfter is { } n ? (n.Name, n.Adapter) : null,
    NetworkRate = networkBefore is { } a && networkAfter is { } b
        && ProbeMath.PerSecond(a.In, b.In, networkSeconds) is { } down && ProbeMath.PerSecond(a.Out, b.Out, networkSeconds) is { } up
            ? (down, up) : null,
    Battery = Try("battery", Sampler.Battery),
    BatteryCapacities = Try("battery capacity", Sampler.BatteryCapacities) ?? [],
    Uptime = Try("uptime", Sampler.Uptime),
    TopCpu = topCpu,
    TopMemory = topMemory,
    ProgramNames = Try("program names", () => Sampler.ProgramNames(topCpu.Concat(topMemory))) ?? [],
};

string[] secrets = [Environment.UserName, Environment.MachineName];
foreach (var line in Report.Lines(readings)) Console.WriteLine(ProbeMath.Private(line, secrets));

// Performance counters see every process. OpenProcess with GetProcessTimes would not: Windows refuses it for
// many system processes when the caller is not an administrator.
// Counters: https://learn.microsoft.com/en-us/previous-versions/aa394323(v=vs.85)
// "Working Set - Private" is Task Manager's private memory column:
// https://learn.microsoft.com/en-us/previous-versions/windows/desktop/legacy/aa965225(v=vs.85)
(IReadOnlyList<ProcessSample>? Rows, long At) Processes()
{
    long at = 0;
    var rows = Try("processes", () =>
    {
        var collected = processes?.Collect() == true;
        at = Stopwatch.GetTimestamp();
        if (!collected || processes!.RawValues(processId) is not { } ids || processes.RawValues(processTime) is not { } times) return null;
        // The counters number a name ("chrome#3"); the snapshot gives the file name.
        var names = Try("process names", Sampler.ProcessFileNames) ?? [];
        return ProbeMath.JoinProcesses(ids, times, processes.RawValues(processMemory), names);
    });
    return (rows, at);
}
