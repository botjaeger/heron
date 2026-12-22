using System.Text.Json;
using System.Text.Json.Nodes;

namespace Heron.Core;

// The records of AI usage, with the names the core and the file use. A date is seconds since 1970.

/// <summary>One account. Borrowed is the sign-in of Claude Code or Codex: read each time, never renewed or written.</summary>
internal sealed record Account(string Id, Provider Provider, string Label, bool Borrowed, IReadOnlyDictionary<string, string> Extras)
{
    public string? Extra(string key) => Extras.GetValueOrDefault(key) is { Length: > 0 } value ? value : null;
}

internal sealed record MetricValue(
    string Type, double? Used = null, double? Limit = null, string? Unit = null, double? ResetsAt = null, double? Period = null,
    double? Amount = null, string? Label = null, long? Count = null, IReadOnlyList<double>? Expiries = null, long? Tokens = null);

internal sealed record Metric(string Key, string Title, MetricValue Value)
{
    /// <summary>A share of a plan: it has a bar and a place in the ranking.</summary>
    public bool IsPercent => Value is { Type: "limit", Unit: "percent" };
}

internal sealed record Grant(
    string Id, double? ExpiresAt, bool UsableNow, string Detail, string Kind, long Count, IReadOnlyList<string> Refills);

internal enum ProblemKind { SignInExpired, NoSubscription, RateLimited, Http, Offline, Unreadable }

internal sealed record Problem(ProblemKind Kind, int Status = 0, double Until = 0);

internal sealed record Reading(
    string? Plan, IReadOnlyList<Metric> Metrics, IReadOnlyList<Grant> Grants, double FetchedAt, Problem? Problem = null)
{
    public static Reading Failed(ProblemKind kind, int status = 0, double until = 0) => new(null, [], [], 0, new(kind, status, until));
}

internal sealed record Tokens(string Access, string? Refresh, double? ExpiresAt)
{
    /// <summary>Five minutes before the end.</summary>
    public bool NeedsRenewal(double now) => Refresh is not null && ExpiresAt is { } end && end <= now + 5 * 60;

    // A record prints its values: a token never goes into a text.
    public override string ToString() => nameof(Tokens);
}

public static class Names
{
    public static string Name(this Provider p) => p switch { Provider.Claude => "Claude", Provider.Codex => "ChatGPT", _ => "OpenCode" };
    /// <summary>The core's name of the provider.</summary>
    public static string Key(this Provider p) => p.ToString().ToLowerInvariant();
    public static string Tool(this Provider p) => p == Provider.Claude ? "Claude Code" : "Codex";
}

/// <summary>Values of a provider's answer: null when the field is missing or is of another type.</summary>
internal static class Json
{
    public static JsonNode? At(this JsonNode? node, params ReadOnlySpan<string> path)
    {
        foreach (var name in path) node = (node as JsonObject)?[name];
        return node;
    }

    public static string? Text(this JsonNode? node) => node is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
    public static double? Number(this JsonNode? node) => HeronCoreLibrary.Call<double?>("parse.number", new { value = node });
    public static double? Date(this JsonNode? node) => HeronCoreLibrary.Call<double?>("parse.date", new { value = node });

    /// <summary>An empty object when the text is no JSON object.</summary>
    public static JsonObject Object(ReadOnlySpan<byte> text) => ObjectOrNull(text) ?? [];

    public static JsonObject? ObjectOrNull(ReadOnlySpan<byte> text)
    {
        try
        {
            var node = JsonNode.Parse(text) as JsonObject;
            // Reads the names now: the same name two times fails here, not later.
            _ = node?.Count;
            return node;
        }
        catch (Exception e) when (e is JsonException or ArgumentException) { return null; }
    }

    /// <summary>The claims of a token. No signature check: Heron reads only its own tokens.</summary>
    public static JsonObject Claims(string token)
    {
        var parts = token.Split('.');
        try { return parts.Length < 2 ? [] : Object(System.Buffers.Text.Base64Url.DecodeFromChars(parts[1].TrimEnd('='))); }
        catch (FormatException) { return []; }
    }
}
