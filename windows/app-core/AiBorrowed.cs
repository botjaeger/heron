using System.Text;
using System.Text.Json.Nodes;

namespace Heron.Core;

/// <summary>The sign-ins that Claude Code and Codex keep on this PC, and the session logs of Codex. Heron reads
/// these files each time and never writes them: a renewal would sign the tool out.</summary>
internal sealed class Borrowed(string claudeFolder, string codexFolder, TimeProvider time)
{
    // The tools can have their files open, also for writing.
    private const FileShare Shared = FileShare.ReadWrite | FileShare.Delete;

    public Tokens? Read(Provider provider) => provider switch
    {
        Provider.Claude => Claude(),
        Provider.Codex => Codex()?.Tokens,
        // The key that the OpenCode tool keeps is refused by the usage address.
        _ => null,
    };

    private Tokens? Claude()
    {
        var o = Load(Path.Combine(claudeFolder, ".credentials.json"))["claudeAiOauth"];
        return o.At("accessToken").Text() is { Length: > 0 } token ? new(token, null, o.At("expiresAt").Number() / 1000) : null;
    }

    public (Tokens Tokens, string? Account)? Codex()
    {
        var t = Load(Path.Combine(codexFolder, "auth.json"))["tokens"];
        return t.At("access_token").Text() is { Length: > 0 } token
            ? (new(token, null, Json.Claims(token)["exp"].Number()), t.At("account_id").Text() ?? Requests.CodexAccount(token)) : null;
    }

    private static JsonObject Load(string path)
    {
        try
        {
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read, Shared);
            var bytes = new MemoryStream();
            file.CopyTo(bytes);
            return Json.Object(bytes.ToArray());
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return []; }
    }

    // MARK: Session logs

    private readonly Lock _lock = new();
    private (string Path, DateTime Written, Reading? Reading)? _limits;
    private Dictionary<string, (DateTime Written, long Size, string Zone, Dictionary<DateOnly, long> Days)> _days = [];

    /// <summary>The limits in the newest session log: the answer when a live read is not possible.</summary>
    public Task<Reading?> LimitsFromLog() => Task.Run(() =>
    {
        lock (_lock)
        {
            if (Logs().MaxBy(f => f.LastWriteTimeUtc) is not { } newest) return null;
            if (_limits is { } known && known.Path == newest.FullName && known.Written == newest.LastWriteTimeUtc) return known.Reading;
            // The last limits are near the end of the file.
            var line = Lines(newest, 256 * 1024).Select(Limits).LastOrDefault(r => r is not null);
            _limits = (newest.FullName, newest.LastWriteTimeUtc, line);
            return line;
        }
    });

    /// <summary>One line of a log, as the live answer that the core knows.</summary>
    private Reading? Limits(string line)
    {
        var json = Json.Object(Encoding.UTF8.GetBytes(line));
        if (json.At("payload", "rate_limits") is not JsonObject rate) return null;
        JsonObject? Window(string name) => rate[name] is JsonObject w
            ? new()
            {
                ["used_percent"] = w["used_percent"]?.DeepClone(),
                ["limit_window_seconds"] = w["window_minutes"].Number() * 60,
                ["reset_at"] = w["resets_at"]?.DeepClone(),
            } : null;
        var body = new JsonObject { ["rate_limit"] = new JsonObject { ["primary_window"] = Window("primary"), ["secondary_window"] = Window("secondary") } };
        var now = Text.Seconds(time.GetUtcNow());
        var metrics = HeronCoreLibrary.Call<List<Metric>>("codex.usage", new { body, now })!;
        var plan = HeronCoreLibrary.Call<string>("codex.plan", new { raw = rate["plan_type"].Text() });
        return metrics.Count == 0 ? null : new(plan, metrics, [], json["timestamp"].Date() ?? now);
    }

    /// <summary>Today and Yesterday in the user's own days, for the account whose use the logs hold.</summary>
    public Task<IReadOnlyList<Metric>> CodexDays(Account a) => Task.Run<IReadOnlyList<Metric>>(() =>
    {
        if (!Directory.Exists(Sessions)) return [];
        if (!a.Borrowed && (a.Extra("chatgpt_account_id") is not { } id || Codex()?.Account != id)) return [];
        var zone = time.LocalTimeZone;
        var today = DateOnly.FromDateTime(time.GetLocalNow().DateTime);
        var yesterday = today.AddDays(-1);
        lock (_lock)
        {
            // A session writes into the folder of the day it began, for as many days as it runs: the date of the
            // last write tells which logs matter. A day more, because a local day can start 14 hours before the UTC day.
            var since = yesterday.AddDays(-1).ToDateTime(default, DateTimeKind.Utc);
            var kept = new Dictionary<string, (DateTime, long, string, Dictionary<DateOnly, long> Days)>();
            foreach (var file in Logs().Where(f => f.LastWriteTimeUtc >= since))
            {
                kept[file.FullName] = _days.TryGetValue(file.FullName, out var known)
                    && known.Written == file.LastWriteTimeUtc && known.Size == file.Length && known.Zone == zone.Id
                    ? known : (file.LastWriteTimeUtc, file.Length, zone.Id, Days(file, zone));
            }
            _days = kept;
            long Sum(DateOnly day) => kept.Values.Sum(f => f.Days.GetValueOrDefault(day));
            return
            [
                new("today", "Today", new("tokens", Tokens: Sum(today))),
                new("yesterday", "Yesterday", new("tokens", Tokens: Sum(yesterday))),
            ];
        }
    });

    private static Dictionary<DateOnly, long> Days(FileInfo file, TimeZoneInfo zone)
    {
        Dictionary<DateOnly, long> days = [];
        double? last = null;
        foreach (var line in Lines(file, long.MaxValue))
        {
            var json = Json.Object(Encoding.UTF8.GetBytes(line));
            var payload = json["payload"];
            if (payload.At("type").Text() != "token_count" || payload.At("info", "last_token_usage", "total_tokens").Number() is not (>= 1 and { } tokens)
                || json["timestamp"].Date() is not { } at) continue;
            // An event that repeats the total before it is no new turn.
            var total = payload.At("info", "total_token_usage", "total_tokens").Number();
            if (total is not null && total == last) continue;
            last = total;
            var day = DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(DateTimeOffset.FromUnixTimeMilliseconds((long)(at * 1000)), zone).DateTime);
            days[day] = days.GetValueOrDefault(day) + (long)tokens;
        }
        return days;
    }

    private string Sessions => Path.Combine(codexFolder, "sessions");

    /// <summary>A FileInfo of its own for each path: a folder list of Windows can have an old date for an open file.</summary>
    private List<FileInfo> Logs()
    {
        try
        {
            var all = new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true };
            return [.. Directory.EnumerateFiles(Sessions, "*.jsonl", all).Select(path => new FileInfo(path)).Where(f => f.Exists)];
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return []; }
    }

    /// <summary>The lines with limits or tokens in the last bytes of a file, without a first line that is cut. Ends early when the file does not read.</summary>
    private static List<string> Lines(FileInfo file, long bytes)
    {
        List<string> lines = [];
        try
        {
            using var stream = new FileStream(file.FullName, FileMode.Open, FileAccess.Read, Shared);
            var cut = stream.Length > bytes;
            if (cut) stream.Seek(-bytes, SeekOrigin.End);
            using var reader = new StreamReader(stream);
            if (cut) reader.ReadLine();
            while (reader.ReadLine() is { } line)
            {
                if (line.Contains("\"token_count\"") || line.Contains("\"rate_limits\"")) lines.Add(line);
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return lines;
    }
}
