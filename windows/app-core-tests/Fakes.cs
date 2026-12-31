using System.Collections.Concurrent;
using System.IO.Compression;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Heron.Core.Tests;

sealed class CheckException(string message) : Exception(message);

static class Check
{
    public static void Equal<T>(T expected, T actual, string what = "")
    {
        if (!EqualityComparer<T>.Default.Equals(expected, actual))
            throw new CheckException($"{what} expected <{expected?.ToString() ?? "null"}>, got <{actual?.ToString() ?? "null"}>".Trim());
    }

    public static void True(bool value, string what) { if (!value) throw new CheckException(what); }

    public static void Sequence<T>(IEnumerable<T> expected, IEnumerable<T> actual, string what = "") =>
        Equal(string.Join(" | ", expected), string.Join(" | ", actual), what);
}

/// <summary>The UI thread of a test: what the model posts runs here, one after the other.</summary>
sealed class UiLoop : SynchronizationContext
{
    private readonly BlockingCollection<(SendOrPostCallback Work, object? State)> _work = [];

    public override void Post(SendOrPostCallback d, object? state) => _work.Add((d, state));

    public static void Run(Func<Task> test)
    {
        var loop = new UiLoop();
        SetSynchronizationContext(loop);
        try
        {
            var task = test();
            loop.Pump(() => task.IsCompleted, "the end of the case");
            task.GetAwaiter().GetResult();
        }
        finally { SetSynchronizationContext(null); }
    }

    /// <summary>Runs the posted work until the condition holds. It waits for real work only, never for a time.</summary>
    public static void Until(Func<bool> done, string what) => ((UiLoop)Current!).Pump(done, what);

    /// <summary>Runs all the work that is there.</summary>
    public static void Settle()
    {
        var loop = (UiLoop)Current!;
        while (loop._work.TryTake(out var next, 20)) next.Work(next.State);
    }

    private void Pump(Func<bool> done, string what)
    {
        var end = Environment.TickCount64 + 5000;
        while (!done())
        {
            if (_work.TryTake(out var next, 5)) next.Work(next.State);
            if (Environment.TickCount64 > end) throw new CheckException($"no {what} after 5 s");
        }
    }
}

sealed class FakeTime(DateTimeOffset start) : TimeProvider
{
    private sealed class Timer(FakeTime time, TimerCallback callback, object? state) : ITimer
    {
        public long Due = long.MaxValue, Period;
        public void Fire() => callback(state);
        public bool Change(TimeSpan due, TimeSpan period)
        {
            lock (time._timers)
            {
                Due = due == Timeout.InfiniteTimeSpan ? long.MaxValue : time._ticks + due.Ticks;
                Period = period == Timeout.InfiniteTimeSpan ? 0 : period.Ticks;
            }
            return true;
        }
        public void Dispose() { lock (time._timers) time._timers.Remove(this); }
        public ValueTask DisposeAsync() { Dispose(); return default; }
    }

    private readonly List<Timer> _timers = [];
    private long _ticks;
    private TimeSpan _set;

    public TimeZoneInfo Zone = TimeZoneInfo.FindSystemTimeZoneById("Europe/Berlin");
    public override TimeZoneInfo LocalTimeZone => Zone;
    public override DateTimeOffset GetUtcNow() { lock (_timers) return start.ToUniversalTime() + _set + new TimeSpan(_ticks); }
    public override long GetTimestamp() { lock (_timers) return _ticks; }
    public override long TimestampFrequency => TimeSpan.TicksPerSecond;

    public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
    {
        var timer = new Timer(this, callback, state);
        timer.Change(dueTime, period);
        lock (_timers) _timers.Add(timer);
        return timer;
    }

    /// <summary>A timer waits that ends within this time.</summary>
    public bool HasTimer(TimeSpan within) { lock (_timers) return _timers.Any(t => t.Due <= _ticks + within.Ticks); }

    /// <summary>The user sets the clock of the PC. The time that passes does not change.</summary>
    public void SetClock(TimeSpan change) { lock (_timers) _set += change; }

    public void Advance(TimeSpan by)
    {
        var end = _ticks + by.Ticks;
        while (true)
        {
            Timer? next;
            lock (_timers)
            {
                next = _timers.Where(t => t.Due <= end).MinBy(t => t.Due);
                _ticks = next is null ? end : Math.Max(_ticks, next.Due);
                if (next is null) return;
                next.Due = next.Period > 0 ? next.Due + next.Period : long.MaxValue;
            }
            next.Fire();
        }
    }
}

sealed record Sent(string Method, string Url, Dictionary<string, string> Headers, string Body)
{
    public string Path => new Uri(Url).AbsolutePath;
    public string? Bearer => Headers.GetValueOrDefault("Authorization")?["Bearer ".Length..];
}

/// <summary>The providers. Nothing leaves this computer.</summary>
sealed class FakeHttp : HttpMessageHandler
{
    public readonly List<Sent> Requests = [];
    public Func<Sent, Task<HttpResponseMessage>> Answer = _ => Task.FromResult(Json("{}", 404));

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken stop)
    {
        var headers = r.Headers.NonValidated.Concat(r.Content is null ? [] : r.Content.Headers.NonValidated).ToDictionary(h => h.Key, h => h.Value.ToString());
        var sent = new Sent(r.Method.Method, r.RequestUri!.ToString(), headers, r.Content is null ? "" : await r.Content.ReadAsStringAsync(stop));
        lock (Requests) Requests.Add(sent);
        return await Answer(sent).WaitAsync(stop);
    }

    public int Count(string pathEnd) { lock (Requests) return Requests.Count(r => r.Path.EndsWith(pathEnd)); }

    public static HttpResponseMessage Json(string body, int status = 200, params (string Name, string Value)[] headers)
    {
        var r = new HttpResponseMessage((HttpStatusCode)status) { Content = new StringContent(body, Encoding.UTF8, "application/json") };
        foreach (var (name, value) in headers) r.Headers.TryAddWithoutValidation(name, value);
        return r;
    }
}

sealed class FakeSecrets : ISecretStore
{
    public readonly Dictionary<string, string> Kept = [];
    public bool Refuses;
    public string? Load(string id) => Kept.GetValueOrDefault(id);
    public bool Save(string id, string secret) { if (!Refuses) Kept[id] = secret; return !Refuses; }
    public void Delete(string id) => Kept.Remove(id);
}

sealed class FakeSystem : ISystem
{
    public bool TwelveHour { get; set; }
    public bool DayFirst { get; set; }
    public bool StartsWithWindows { get; set; }
    public readonly List<Uri> Opened = [];
    public readonly List<(string Title, string Body, string? Route)> Notices = [];
    public void OpenBrowser(Uri address) => Opened.Add(address);
    public void Notify(string title, string body, string? route) => Notices.Add((title, body, route));
}

sealed class FakeHardware(FakeTime time) : IHardwareSource
{
    public Snapshot Next = World.Full;
    public readonly ConcurrentQueue<bool> Reads = [];
    public readonly ConcurrentDictionary<int, bool> Threads = [];
    public bool Fails, Disposed;
    public Snapshot Read(bool withProcesses)
    {
        Threads[Environment.CurrentManagedThreadId] = true;
        Reads.Enqueue(withProcesses);
        if (Fails) throw new InvalidOperationException("driver");
        return Next with { At = time.GetUtcNow(), Processes = withProcesses ? Next.Processes : [] };
    }
    public void Dispose() => Disposed = true;
}

/// <summary>One PC with all its parts, in a folder of its own.</summary>
sealed class World : IDisposable
{
    public const ulong GB = 1024 * 1024 * 1024;

    // Tuesday 22 December 2026, 14:26 in Berlin.
    public readonly FakeTime Time = new(new(2026, 12, 22, 13, 26, 0, TimeSpan.Zero));
    public readonly FakeHttp Http = new();
    public readonly FakeSecrets Secrets = new();
    public readonly FakeSystem System = new();
    public readonly FakeHardware Hardware;
    public readonly string Folder = Path.Combine(AppContext.BaseDirectory, "scratch", Guid.NewGuid().ToString("N"));
    private HeronModel? _model;

    public World()
    {
        Hardware = new(Time);
        foreach (var name in new[] { "data", "claude", "codex" }) Directory.CreateDirectory(Path.Combine(Folder, name));
    }

    public string Data(string name) => Path.Combine(Folder, "data", name);
    public string Claude => Path.Combine(Folder, "claude", ".credentials.json");
    public string Codex(string name) => Path.Combine(Folder, "codex", name);
    public double Now => Time.GetUtcNow().ToUnixTimeMilliseconds() / 1000.0;

    public HeronModel Model => _model ??= new(
        Hardware, Secrets, System, Http, Time, Path.Combine(Folder, "data"), Path.Combine(Folder, "claude"), Path.Combine(Folder, "codex"), "1.0.0", "Test PC", App);

    /// <summary>The folder of this Heron. With one it is a release, and updates itself.</summary>
    public string? App;

    /// <summary>Quits Heron and starts it again.</summary>
    public async Task<HeronModel> Restart()
    {
        await Model.DisposeAsync();
        _model = null;
        return Model;
    }

    public static readonly Snapshot Full = new(
        default, new(45.2, "Fast CPU", 16, 8, 3.41, null, 30.1, 15.1), new(29, "NVIDIA Fast GPU", 31 * GB / 10, 8 * GB) { Others = [("AMD Radeon Graphics", 2)] },
        new(174 * GB / 10, 32 * GB, 98 * GB / 10, 221 * GB / 10, 38 * GB)
        {
            Modules = [new("DIMM_A2", 16 * GB, "DDR5", 6000, "Fast Memory", "FM-6000"), new("DIMM_B2", 16 * GB, "DDR5", 6000, "Fast Memory", "FM-6000")],
        }, new("Wi-Fi", "Radio 7 Network Adapter #2", 4_200_000, 310_000),
        new([
            new("C:", "Windows", 953 * GB, 341 * GB) { Model = "Samsung SSD 990 PRO 1TB", Kind = "NVMe SSD", ReadPerSecond = 8_500_000, WritePerSecond = 1_900_000 },
            new("D:", "Data", 1800 * GB, 1200 * GB) { Model = "KINGSTON KC600", Kind = "SATA SSD", ReadPerSecond = 0, WritePerSecond = 100_000 },
        ], 8_500_000, 2_000_000),
        new(72, false, false, TimeSpan.FromMinutes(250), 91, 212), TimeSpan.FromHours(76.5),
        [new("Chrome", 31, 9, 47 * GB / 10), new("Code", 14, 6, 29 * GB / 10), new("Idle tool", 1, 0.1, GB / 100)]);

    /// <summary>A reading now, without the thread.</summary>
    public void Read(Snapshot? s = null) => Model.Apply((s ?? Full) with { At = Time.GetUtcNow() });

    /// <summary>A reading each five seconds.</summary>
    public void Read(Snapshot s, int seconds)
    {
        Read(s);
        for (var i = 0; i < seconds; i += 5) { Time.Advance(TimeSpan.FromSeconds(5)); Read(s); }
    }

    // MARK: Updates

    /// <summary>A zip as scripts/package-windows.ps1 makes it, with files of the test.</summary>
    public static byte[] Zip(params (string Name, string Text)[] files)
    {
        using var bytes = new MemoryStream();
        using (var zip = new ZipArchive(bytes, ZipArchiveMode.Create, leaveOpen: true))
            foreach (var (name, text) in files)
            {
                using var to = new StreamWriter(zip.CreateEntry(name).Open());
                to.Write(text);
            }
        return bytes.ToArray();
    }

    /// <summary>One release in the list of GitHub.</summary>
    public static JsonObject Release(string tag, byte[] zip, string? digest = null, string? address = null, bool draft = false, bool beta = false) => new()
    {
        ["tag_name"] = tag, ["draft"] = draft, ["prerelease"] = beta,
        ["assets"] = new JsonArray(new JsonObject
        {
            ["name"] = "Heron-Windows.zip", ["size"] = zip.Length,
            ["digest"] = digest ?? "sha256:" + Convert.ToHexStringLower(SHA256.HashData(zip)),
            ["browser_download_url"] = address ?? $"https://github.com/botjaeger/heron/releases/download/{tag}/Heron-Windows.zip",
        }),
    };

    /// <summary>GitHub has these releases, and sends each download on to its file server.</summary>
    public void GitHubHas(byte[] file, params JsonObject[] releases)
    {
        var list = new JsonArray([.. releases]).ToJsonString();
        Http.Answer = r => Task.FromResult(r.Url.StartsWith("https://api.github.com/") ? FakeHttp.Json(list)
            : r.Url.StartsWith("https://github.com/") ? FakeHttp.Json("", 302, ("Location", "https://release-assets.githubusercontent.com/file"))
            : r.Url.StartsWith("https://release-assets.githubusercontent.com/") ? new(HttpStatusCode.OK) { Content = new ByteArrayContent(file) }
            : FakeHttp.Json("{}", 404));
    }

    // MARK: AI

    public const string Org = "0b5e1f7a-3c52-4a51-9d0e-6a1f3b2c4d5e";

    /// <summary>Saves accounts as an earlier run of Heron did.</summary>
    public void SaveAccounts(params (string Id, Provider Provider, string Label, bool Borrowed)[] accounts)
    {
        var list = accounts.Select(a => new
        {
            a.Id, Provider = a.Provider == Provider.OpenCode ? "openCode" : a.Provider.ToString().ToLowerInvariant(), a.Label, a.Borrowed,
            Extras = new Dictionary<string, string> { ["identity"] = $"identity-{a.Id}", ["org_uuid"] = Org, ["chatgpt_account_id"] = "acct-1" },
        });
        File.WriteAllText(Data("ai.json"), JsonSerializer.Serialize(new { accounts = list, readings = new { } }, JsonSerializerOptions.Web));
        foreach (var a in accounts.Where(a => !a.Borrowed)) SaveToken(a.Id, 8 * 3600);
    }

    public void SaveToken(string id, double seconds, string name = "secret-access", string refresh = "secret-refresh") =>
        Secrets.Kept[id] = JsonSerializer.Serialize(new { access = $"{name}-{id}", refresh = $"{refresh}-{id}", expiresAt = Now + seconds });

    /// <summary>The usage of a Claude plan: the shares used, and the time to each reset.</summary>
    public string ClaudeUsage(double session = 38, double weekly = 76, double sessionHours = 2.25, double weeklyHours = 51.2) => new JsonObject
    {
        ["five_hour"] = new JsonObject { ["utilization"] = session, ["resets_at"] = Now + sessionHours * 3600 },
        ["seven_day"] = new JsonObject { ["utilization"] = weekly, ["resets_at"] = Now + weeklyHours * 3600 },
    }.ToJsonString();

    public string ClaudeGrants(params object[] grants) =>
        JsonSerializer.Serialize(new { cedar_ember = new { eligible = true, grants } });

    public object Grant(string id, double days, bool usable = true, int left = 1) =>
        new { id, resets_left = left, ends_at = Now + days * 86400, usable_now = usable, type = "weekly", clears = new[] { "seven_day" } };

    public const string Profile = """{"account":{"uuid":"user-1","email":"jane@example.com"},"organization":{"uuid":"0b5e1f7a-3c52-4a51-9d0e-6a1f3b2c4d5e","organization_type":"claude_max"}}""";

    /// <summary>Claude answers each read well.</summary>
    public void ClaudeWorks(Func<string>? usage = null, Func<string>? grants = null) => Http.Answer = r => Task.FromResult(
        r.Url.Contains("cedar_ember") ? FakeHttp.Json((grants ?? (() => "{}"))())
        : r.Path.EndsWith("/usage") ? FakeHttp.Json((usage ?? (() => ClaudeUsage()))())
        : r.Path.EndsWith("/profile") ? FakeHttp.Json(Profile) : FakeHttp.Json("{}", 404));

    /// <summary>Asks for a refresh and waits until no account is read any more.</summary>
    public void Refresh()
    {
        Model.RefreshAi();
        Quiet();
    }

    public void Quiet()
    {
        UiLoop.Until(() => Model.Ai.Accounts.All(a => !a.Refreshing), "end of the refresh");
        UiLoop.Settle();
    }

    /// <summary>The five-minute timer of the model, without Start.</summary>
    public void Pass(double seconds) => Time.Advance(TimeSpan.FromSeconds(seconds));

    public string AllFiles() => string.Join("\n", Directory.EnumerateFiles(Path.Combine(Folder, "data"), "*", SearchOption.AllDirectories)
        .Select(f => Encoding.Latin1.GetString(File.ReadAllBytes(f))));

    public void Dispose()
    {
        _model?.DisposeAsync().AsTask().Wait(5000);
        Directory.Delete(Folder, recursive: true);
    }
}
