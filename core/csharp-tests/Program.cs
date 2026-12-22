// Calls the built heron_core library as an app would: every case in core/fixtures, then the edges
// of the C interface. Exits with 1 when something fails.
//
//   cargo build --release && dotnet run --project core/csharp-tests
//
// Without arguments it uses core/target/release and core/fixtures, from any folder. Options:
//   --library <file>  --fixtures <folder>
//   --panic-library <file>   a library built with --features panic-test: a panic is an error answer
using System.Diagnostics;
using System.Text;
using System.Text.Json.Nodes;
using Heron.CoreTests;

var options = new Dictionary<string, string>();
for (int i = 0; i < args.Length; i += 2)
{
    if (args[i] is not ("--library" or "--fixtures" or "--panic-library") || i + 1 == args.Length)
    {
        Console.Error.WriteLine($"unknown option or no value: {args[i]}");
        return 2;
    }
    options[args[i]] = args[i + 1];
}

string file = OperatingSystem.IsWindows() ? "heron_core.dll" : OperatingSystem.IsMacOS() ? "libheron_core.dylib" : "libheron_core.so";
string library = Path.GetFullPath(options.GetValueOrDefault("--library") ?? Path.Combine(CoreFolder(), "target", "release", file));
string fixtures = options.GetValueOrDefault("--fixtures") ?? Path.Combine(CoreFolder(), "fixtures");
if (!File.Exists(library))
{
    Console.Error.WriteLine($"{library} does not exist. Run: cargo build --release --manifest-path core/Cargo.toml");
    return 2;
}

var core = new Core(library);
var failures = new List<string>();
int cases = Fixtures.Run(core, fixtures, failures);
Console.WriteLine($"{cases} fixture cases through {Path.GetFileName(library)} {core.Version}");
if (cases == 0)
{
    failures.Add($"no fixtures in {fixtures}");
}

const string Percent = """{"op":"format.percent","input":{"fraction":0.234}}""";
const string PercentAnswer = """{"ok":"23%"}""";

Check("a request is answered", () => Same(core.Call(Percent), PercentAnswer));
Check("NULL is an error", () => Same(core.Call((byte[]?)null), """{"error":"the request is NULL"}"""));
Check("bytes that are not UTF-8 are an error", () => Same(core.Call([0xFF, 0xFE]), """{"error":"the request is not UTF-8"}"""));
Check("an empty request is an error", () => StartsWith(core.Call(""), """{"error":"bad request"""));
Check("freeing NULL does nothing", () => { core.FreeNull(); return null; });
Check("5 MB there and back", () =>
{
    // The name is in the error, so the answer is as large as the request.
    string name = new('é', 2_500_000);
    return Same(core.Call($$$"""{"op":"{{{name}}}","input":{}}"""), $$"""{"error":"unknown op `{{name}}`"}""");
});
Check("8 threads at once", () =>
{
    var wrong = new List<string>();
    var threads = Enumerable.Range(0, 8).Select(n => new Thread(() =>
    {
        for (int i = 0; i < 5000; i++)
        {
            string answer = core.Call($$$"""{"op":"format.watts","input":{"value":{{{n * 5000 + i + 10}}}}}""");
            if (answer != $$"""{"ok":"{{n * 5000 + i + 10}} W"}""")
            {
                lock (wrong) { wrong.Add(answer); }
            }
        }
    })).ToList();
    threads.ForEach(t => t.Start());
    threads.ForEach(t => t.Join());
    return wrong.Count == 0 ? null : $"{wrong.Count} wrong answers, the first: {wrong[0]}";
});
Check("100,000 calls do not grow the memory", () =>
{
    // 1 kB each way: a lost answer would add 100 MB.
    string request = $$$"""{"op":"{{{new string('x', 1000)}}}","input":{}}""";
    long before = 0;
    for (int i = -20_000; i < 100_000; i++)
    {
        if (i == 0) { before = Memory(); }
        core.Call(request);
    }
    long grown = (Memory() - before) / 1_000_000;
    return grown < 20 ? null : $"grew by {grown} MB";
});

if (options.TryGetValue("--panic-library", out string? panicking))
{
    var panics = new Core(Path.GetFullPath(panicking));
    Check("a panic is an error, and the next call works", () =>
        Same(panics.Call("""{"op":"test.panic","input":{}}"""), """{"error":"a panic inside heron_core"}""") ?? Same(panics.Call(Percent), PercentAnswer));
    // The library that ships must not have the op.
    Check("the release library has no test op", () => StartsWith(core.Call("""{"op":"test.panic","input":{}}"""), """{"error":"unknown op"""));
}
else
{
    Console.WriteLine("not run: a panic at the border (give --panic-library)");
}

foreach (string failure in failures)
{
    Console.Error.WriteLine($"FAILED {failure}");
}
Console.WriteLine(failures.Count == 0 ? "All passed." : $"{failures.Count} failed.");
return failures.Count == 0 ? 0 : 1;

// The work gives what is wrong, or null.
void Check(string name, Func<string?> work)
{
    string? wrong;
    try { wrong = work(); }
    catch (Exception e) { wrong = e.ToString(); }
    if (wrong is null) { Console.WriteLine($"ok {name}"); }
    else { failures.Add($"{name}: {wrong}"); }
}

static string? Same(string got, string want) => got == want ? null : $"got {Short(got)}, not {Short(want)}";
static string? StartsWith(string got, string want) => got.StartsWith(want, StringComparison.Ordinal) ? null : $"got {Short(got)}, not {want}...";
static string Short(string text) => text.Length <= 300 ? text : text[..300] + "...";

static long Memory()
{
    GC.Collect();
    GC.WaitForPendingFinalizers();
    using var me = Process.GetCurrentProcess();
    return me.WorkingSet64;
}

// The program is built inside core/csharp-tests, so core/ is above it.
static string CoreFolder()
{
    for (DirectoryInfo? d = new(AppContext.BaseDirectory); d is not null; d = d.Parent)
    {
        if (Directory.Exists(Path.Combine(d.FullName, "fixtures"))) { return d.FullName; }
    }
    throw new DirectoryNotFoundException($"no core/fixtures above {AppContext.BaseDirectory}");
}
