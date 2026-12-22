using System.Diagnostics;
using System.Reflection;
using Heron.Core.Tests;

// A small console test with no test framework: every public static method of `Cases` is one case. The number
// at the start of a name is the row in the test sheet.
// Run: cargo build --release --manifest-path core/Cargo.toml && dotnet run --project windows/app-core-tests [part of a name]
// The exit code is 1 when a case fails.

var clock = Stopwatch.StartNew();
var failed = 0;
var cases = typeof(Cases).GetMethods(BindingFlags.Public | BindingFlags.Static | BindingFlags.DeclaredOnly)
    .Where(m => args.Length == 0 || args.Any(m.Name.Contains)).OrderBy(m => m.Name, StringComparer.Ordinal).ToList();
foreach (var test in cases)
{
    try
    {
        UiLoop.Run(() => test.Invoke(null, null) as Task ?? Task.CompletedTask);
        Console.WriteLine($"PASS {test.Name}");
    }
    catch (Exception e)
    {
        failed++;
        var cause = e is TargetInvocationException { InnerException: { } inner } ? inner : e;
        Console.WriteLine($"FAIL {test.Name}: {(cause is CheckException ? cause.Message : cause)}");
    }
}
Console.WriteLine($"{cases.Count} cases, {failed} failed, {clock.Elapsed.TotalSeconds:0.0} s");
return failed == 0 && cases.Count > 0 ? 0 : 1;
