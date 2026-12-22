using System.Text.Json;
using System.Text.Json.Nodes;

namespace Heron.CoreTests;

/// <summary>Runs the shared cases; core/heron-core/tests/fixtures.rs compares in the same way.</summary>
internal static class Fixtures
{
    /// <summary>Gives the number of cases, and adds each difference to <paramref name="failures"/>.</summary>
    public static int Run(Core core, string folder, List<string> failures)
    {
        int count = 0;
        foreach (string path in Directory.GetFiles(folder, "*.json").Order(StringComparer.Ordinal))
        {
            foreach (JsonNode? node in JsonNode.Parse(File.ReadAllText(path))!.AsArray())
            {
                JsonObject test = node!.AsObject();
                count++;
                string name = $"{Path.GetFileName(path)}: \"{test["name"]}\"";
                // One step, unless the case has more: each step gives the next one its state.
                JsonArray steps = test["steps"]?.AsArray() ?? [new JsonObject { ["input"] = test["input"]!.DeepClone(), ["expected"] = test["expected"]?.DeepClone() }];
                bool stateful = test["steps"] is not null;
                JsonNode? state = null;
                for (int i = 0; i < steps.Count; i++)
                {
                    JsonNode input = steps[i]!["input"]!.DeepClone();
                    if (stateful) { input["state"] = state; }
                    var request = new JsonObject { ["op"] = test["op"]!.DeepClone(), ["input"] = input };
                    JsonNode answer = JsonNode.Parse(core.Call(request.ToJsonString()))!;
                    // An error stays whole, so it shows as a difference.
                    JsonNode? got = answer.AsObject().ContainsKey("ok") ? answer["ok"] : answer;
                    if (stateful && got is JsonObject o)
                    {
                        state = o["state"]?.DeepClone();
                        o.Remove("state");
                    }
                    if (Difference(got, steps[i]!["expected"], stateful ? $"step {i + 1}" : "expected") is string d)
                    {
                        failures.Add($"{name}: {d}");
                    }
                }
            }
        }
        return count;
    }

    /// <summary>Text is compared exactly. Numbers may differ by a millionth of their size; from 1e8
    /// on they are dates, and may differ by a millisecond.</summary>
    private static string? Difference(JsonNode? got, JsonNode? want, string path)
    {
        string differs = $"{path} is {want?.ToJsonString() ?? "null"}, the library gives {got?.ToJsonString() ?? "null"}";
        JsonValueKind kind = want?.GetValueKind() ?? JsonValueKind.Null;
        if ((got?.GetValueKind() ?? JsonValueKind.Null) != kind) { return differs; }
        switch (kind)
        {
            case JsonValueKind.Number:
                double a = got!.GetValue<double>(), b = want!.GetValue<double>();
                double size = Math.Max(Math.Abs(a), Math.Abs(b));
                return Math.Abs(a - b) <= (size >= 1e8 ? 0.001 : size * 1e-6) ? null : differs;
            case JsonValueKind.String:
                return got!.GetValue<string>() == want!.GetValue<string>() ? null : differs;
            case JsonValueKind.Array:
                JsonArray left = got!.AsArray(), right = want!.AsArray();
                return left.Count != right.Count ? differs : right.Select((v, i) => Difference(left[i], v, $"{path}[{i}]")).FirstOrDefault(d => d is not null);
            case JsonValueKind.Object:
                JsonObject one = got!.AsObject(), two = want!.AsObject();
                return one.Count != two.Count || two.Any(p => !one.ContainsKey(p.Key))
                    ? differs
                    : two.Select(p => Difference(one[p.Key], p.Value, $"{path}.{p.Key}")).FirstOrDefault(d => d is not null);
            default:
                return null;
        }
    }
}
