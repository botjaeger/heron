using System.Runtime.InteropServices;

namespace Heron.Probe;

/// One set of performance counters, collected together. English names work on a German Windows too:
/// https://learn.microsoft.com/en-us/windows/win32/api/pdh/nf-pdh-pdhaddenglishcounterw
/// A counter this PC does not have gives null. It does not stop the others.
sealed unsafe class CounterQuery : IDisposable
{
    readonly nint query;
    readonly Dictionary<string, nint> counters = [];

    public CounterQuery(params string[] paths)
    {
        if (Native.PdhOpenQuery(0, 0, out query) != 0) return;
        foreach (var path in paths)
            if (Native.PdhAddEnglishCounter(query, path, 0, out var counter) == 0) counters[path] = counter;
    }

    /// Takes one sample of every counter. A rate needs two.
    public bool Collect() => counters.Count > 0 && Native.PdhCollectQueryData(query) == 0;

    /// The computed value of each instance.
    public List<KeyValuePair<string, double>>? Values(string path)
    {
        if (!counters.TryGetValue(path, out var counter)) return null;
        var buffer = Read((ref uint size, out uint count, byte* items) =>
            Native.PdhGetFormattedCounterArray(counter, Native.FormatDouble, ref size, out count, items), out var n);
        if (buffer is null) return null;
        var values = new List<KeyValuePair<string, double>>();
        fixed (byte* start = buffer)
            foreach (var item in new ReadOnlySpan<PdhFormattedItem>(start, n))
                if (IsValid(item.Status)) values.Add(new(Text(item.Name), item.Value));
        return values;
    }

    /// The raw 64-bit value of each instance. An instance with a bad status keeps its place with a null value,
    /// so the columns stay side by side.
    public List<KeyValuePair<string, ulong?>>? RawValues(string path)
    {
        if (!counters.TryGetValue(path, out var counter)) return null;
        var buffer = Read((ref uint size, out uint count, byte* items) =>
            Native.PdhGetRawCounterArray(counter, ref size, out count, items), out var n);
        if (buffer is null) return null;
        var values = new List<KeyValuePair<string, ulong?>>();
        fixed (byte* start = buffer)
            foreach (var item in new ReadOnlySpan<PdhRawItem>(start, n))
                values.Add(new(Text(item.Name), IsValid(item.Status) && item.FirstValue >= 0 ? (ulong)item.FirstValue : null));
        return values;
    }

    // PDH_CSTATUS_VALID_DATA and PDH_CSTATUS_NEW_DATA:
    // https://learn.microsoft.com/en-us/windows/win32/perfctrs/checking-pdh-interface-return-values
    static bool IsValid(uint status) => status is 0 or 1;

    static string Text(nint name) => Marshal.PtrToStringUni(name) ?? "";

    delegate uint ArrayCall(ref uint size, out uint count, byte* items);

    /// The first call gives the size, the second the data. The buffer is pinned: its items point into it.
    static byte[]? Read(ArrayCall call, out int count)
    {
        count = 0;
        uint size = 0;
        if (call(ref size, out _, null) != Native.MoreData || size == 0) return null;
        var buffer = GC.AllocateUninitializedArray<byte>((int)size, pinned: true);
        fixed (byte* items = buffer)
            if (call(ref size, out var n, items) == 0) { count = (int)n; return buffer; }
        return null;
    }

    public void Dispose() { if (query != 0) Native.PdhCloseQuery(query); }
}
