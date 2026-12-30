using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace Heron.Core;

internal static class AtomicFile
{
    /// <summary>Writes a second file, then puts it in the place of the first: a crash never leaves half a file.
    /// False when the disk refuses it; Heron then keeps what it has in memory.</summary>
    public static bool Write(string path, byte[] bytes)
    {
        var next = path + ".tmp";
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            using (var file = new FileStream(next, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                file.Write(bytes);
                file.Flush(flushToDisk: true);
            }
            File.Move(next, path, overwrite: true);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }

    public static byte[]? Read(string path)
    {
        try { return File.ReadAllBytes(path); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }
}

internal static class SettingsFile
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        WriteIndented = true,
        // A null where the type has none is a bad value. A null shortcut is a choice, so nulls are written.
        RespectNullableAnnotations = true,
        RespectRequiredConstructorParameters = true,
        NumberHandling = JsonNumberHandling.Strict,
        Converters = { new JsonStringEnumConverter(JsonNamingPolicy.CamelCase, allowIntegerValues: false) },
    };

    public static bool Save(string path, Settings settings) => AtomicFile.Write(path, JsonSerializer.SerializeToUtf8Bytes(settings, Json));

    /// <summary>Each value that reads, and the default for each other one.</summary>
    public static Settings Load(string path)
    {
        var known = new JsonObject();
        if (AtomicFile.Read(path) is { } bytes)
        {
            try
            {
                foreach (var (key, value) in JsonNode.Parse(bytes) as JsonObject ?? [])
                {
                    var one = new JsonObject { [key] = value?.DeepClone() };
                    try { one.Deserialize<Settings>(Json); known[key] = value?.DeepClone(); }
                    catch (JsonException) { }
                }
            }
            // ArgumentException: the same key two times.
            catch (Exception e) when (e is JsonException or ArgumentException) { known = []; }
        }
        var settings = known.Deserialize<Settings>(Json)!;
        // An empty list is a choice: the user removed each rule.
        return Clean(known.ContainsKey("rules") ? settings : settings with { Rules = AlertEngine.Defaults });
    }

    public static Settings Clean(Settings s) => s with
    {
        UpdateSeconds = Math.Clamp(s.UpdateSeconds, 1, 60),
        // A section that an older version did not know comes last.
        Order = [.. s.Order.Concat(Enum.GetValues<Section>()).Distinct()],
        Hidden = [.. s.Hidden.Distinct()],
        HiddenTiles = [.. s.HiddenTiles.Distinct()],
        GraphSeconds = Settings.GraphTimes.Contains(s.GraphSeconds) ? s.GraphSeconds : 600,
        Tooltip = [.. s.Tooltip.Distinct()],
        Strip = s.Strip.Clean(),
        // A list in a file can hold a null.
        Rules = [.. s.Rules.Where(r => r is not null).DistinctBy(r => r.Id)],
    };
}
