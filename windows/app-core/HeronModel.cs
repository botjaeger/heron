using System.Text.Json.Nodes;

namespace Heron.Core;

/// <summary>
/// The logic of the app. Make it on the UI thread: all its work, except the reading of hardware and of log
/// files, runs on the context it was made on, so its members need no lock.
/// </summary>
public sealed partial class HeronModel : IHeronModel
{
    private static readonly TimeSpan InTray = TimeSpan.FromSeconds(5), Every5Minutes = TimeSpan.FromMinutes(5);

    private readonly SynchronizationContext _ui;
    private readonly ISystem _system;
    private readonly TimeProvider _time;
    private readonly string _settingsPath, _historyPath, _pcName;
    private readonly Sampler _sampler;
    private readonly Http _http;
    private readonly AiService _ai;
    private readonly SignInFlow _signIn;
    private readonly AlertEngine _alerts = new();
    private readonly History _history;
    private Settings _settings;
    private Snapshot? _snapshot;
    private JsonNode? _aiAlertState;
    private double _received, _sent, _diskRead, _diskWritten;
    private (bool Overview, Section? Detail, bool Window) _open;
    private ITimer? _timer;
    private Task _historyWrite = Task.CompletedTask;
    private bool _started, _ended;

    /// <param name="http">Makes the AI requests. The model does not dispose it.</param>
    /// <param name="dataFolder">Heron's own folder: settings, history and AI accounts (without a token).</param>
    /// <param name="claudeFolder">The folder of Claude Code: see <see cref="ClaudeFolder"/>.</param>
    /// <param name="codexFolder">The folder of Codex: see <see cref="CodexFolder"/>.</param>
    /// <param name="appFolder">The folder that an update replaces; null when this Heron is not a release.</param>
    /// <param name="pcName">Null takes the name that Windows has for this PC.</param>
    public HeronModel(
        IHardwareSource hardware, ISecretStore secrets, ISystem system, HttpMessageHandler http, TimeProvider time,
        string dataFolder, string claudeFolder, string codexFolder, string appVersion, string? pcName = null, string? appFolder = null)
    {
        _ui = SynchronizationContext.Current ?? throw new InvalidOperationException("Make HeronModel on the UI thread, after its SynchronizationContext is set.");
        (_system, _time, Version, _pcName) = (system, time, appVersion, pcName ?? Environment.MachineName);
        _settingsPath = Path.Combine(dataFolder, "settings.json");
        _historyPath = Path.Combine(dataFolder, "history.bin");
        _settings = SettingsFile.Load(_settingsPath);
        _history = History.Decode(AtomicFile.Read(_historyPath));
        _history.Trim(time.GetUtcNow());
        _http = new(http, time);
        var borrowed = new Borrowed(claudeFolder, codexFolder, time);
        _ai = new(secrets, _http, borrowed, time, Path.Combine(dataFolder, "ai.json"));
        _ai.Changed += AiChanged;
        _signIn = new(_ai, _http, borrowed, time, OpenBrowser);
        _signIn.Changed += Raise;
        _updater = new(http, time, dataFolder, appFolder, appVersion, Raise);
        _sampler = new(hardware, time, s => _ui.Post(_ => { if (!_ended) Apply(s); }, null));
    }

    /// <summary>With no browser the sign-in goes on: the address is in <see cref="SignIn.Waiting"/>.</summary>
    private void OpenBrowser(Uri address)
    {
        try { _system.OpenBrowser(address); }
        catch (Exception) { }
    }

    /// <summary>Where Claude Code keeps its sign-in: CLAUDE_CONFIG_DIR, else .claude in the user's folder.</summary>
    public static string ClaudeFolder => ToolFolder("CLAUDE_CONFIG_DIR", ".claude");
    /// <summary>Where Codex keeps its sign-in and its logs: CODEX_HOME, else .codex in the user's folder.</summary>
    public static string CodexFolder => ToolFolder("CODEX_HOME", ".codex");

    private static string ToolFolder(string variable, string name) => Environment.GetEnvironmentVariable(variable) is { Length: > 0 } folder
        ? folder : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), name);

    public string Version { get; }

    public event Action? Changed;
    /// <summary>"20%": the charge under which a battery is low.</summary>
    public static string LowBattery => Text.Percent(Text.LowBattery * 100);

    private void Raise() => Changed?.Invoke();

    public void Start()
    {
        if (_started || _ended) return;
        _started = true;
        SetSampler();
        _sampler.Start();
        _ = _ai.RefreshAll(force: false);
        if (_settings.UpdateChecks) _ = CheckForUpdates(asked: false);
        _timer = _time.CreateTimer(_ => _ui.Post(_ => Each5Minutes(), null), null, Every5Minutes, Every5Minutes);
    }

    private void Each5Minutes()
    {
        if (_ended) return;
        // The user can have changed the time zone: .NET keeps the first one it saw.
        TimeZoneInfo.ClearCachedData();
        SaveHistory();
        _ = _ai.RefreshAll(force: false);
        if (_settings.UpdateChecks) _ = CheckForUpdates(asked: false);
    }

    public void Show(bool overviewOpen, Section? detail, bool windowOpen)
    {
        _open = (overviewOpen, detail, windowOpen);
        SetSampler();
    }

    private void SetSampler()
    {
        var open = _open.Overview || _open.Window;
        var chosen = TimeSpan.FromSeconds(_settings.UpdateSeconds);
        if (_settings.SlowOnLowBattery && LevelOf(Section.Battery) == Level.Warning && chosen < InTray) chosen = InTray;
        // The strip on the taskbar is a surface that is always open.
        _sampler.Set(open || _settings.Strip.Items.Any(i => i.On) || chosen > InTray ? chosen : InTray, open && _open.Detail is Section.Cpu or Section.Memory || _alerts.WantsProcesses);
    }

    /// <summary>A longer time between two readings is a gap: the PC slept, or Heron did not run.</summary>
    private TimeSpan Gap => TimeSpan.FromSeconds(Math.Max(30, _settings.UpdateSeconds * 2.5));

    internal void Apply(Snapshot read)
    {
        var s = Clean(read);
        if (_snapshot is { } before && s.At > before.At)
        {
            var seconds = (s.At - before.At).TotalSeconds;
            _received += (s.Network?.DownPerSecond ?? 0) * seconds;
            _sent += (s.Network?.UpPerSecond ?? 0) * seconds;
            _diskRead += (s.Disk?.ReadPerSecond ?? 0) * seconds;
            _diskWritten += (s.Disk?.WritePerSecond ?? 0) * seconds;
        }
        _snapshot = s;
        _history.Trim(s.At);
        void Keep(string name, double? value) { if (value is { } v) _history.Add(name, s.At, v, Gap); }
        Keep(Graph.Cpu, s.Cpu?.Percent);
        Keep(Graph.CpuUser, s.Cpu?.User);
        Keep(Graph.CpuSystem, s.Cpu?.System);
        for (var i = 0; i < s.Cpu?.Loads?.Count; i++) Keep(Graph.Processor(i), s.Cpu.Loads[i]);
        Keep(Graph.Gpu, s.Gpu?.Percent);
        Keep(Graph.GpuMemory, s.Gpu is { MemoryUsed: { } used, MemoryTotal: { } total } ? 100.0 * used / total : null);
        Keep(Graph.Memory, s.Memory is { } m ? Share(m) : null);
        Keep(Graph.Cached, s.Memory is { Cached: { } cached } ? 100.0 * cached / s.Memory.Total : null);
        Keep(Graph.Committed, s.Memory is { CommitUsed: { } promised, CommitLimit: > 0 and var limit } ? 100.0 * promised / limit : null);
        Keep(Graph.Download, s.Network?.DownPerSecond);
        Keep(Graph.Upload, s.Network?.UpPerSecond);
        Keep(Graph.DiskRead, s.Disk?.ReadPerSecond);
        Keep(Graph.DiskWrite, s.Disk?.WritePerSecond);
        Keep(Graph.Battery, s.Battery?.Percent);
        if (AiLines.FirstOrDefault() is { } first) Keep(Graph.Ai(first), first.Left * 100);
        foreach (var alert in _alerts.Evaluate(_settings.Rules, s, Gap, _settings.LimitRepeats)) Notify(alert.Title, alert.Body, alert.Section);
        SetSampler();
        Raise();
    }

    /// <summary>A value that is no number, or a size of zero, is no reading.</summary>
    private static Snapshot Clean(Snapshot s)
    {
        static double? Number(double? v) => v is { } x && double.IsFinite(x) ? Math.Max(0, x) : null;
        static double? Percent(double? v) => Number(v) is { } x ? Math.Min(100, x) : null;
        return s with
        {
            Cpu = s.Cpu is { } c && Percent(c.Percent) is { } load ? c with
            {
                Percent = load, User = Percent(c.User), System = Percent(c.System), Ghz = Number(c.Ghz) is > 0 and var g ? g : null,
                // One that is missing would give the others a wrong name.
                Loads = c.Loads is { Count: > 0 } loads && loads.All(double.IsFinite) ? [.. loads.Select(l => Math.Clamp(l, 0, 100))] : null,
            } : null,
            Gpu = s.Gpu is { } gpu && Percent(gpu.Percent) is { } busy
                ? gpu with { Percent = busy, MemoryTotal = gpu.MemoryTotal is > 0 ? gpu.MemoryTotal : null } : null,
            Memory = s.Memory is { Total: > 0 } m ? m with { Used = Math.Min(m.Used, m.Total) } : null,
            Network = s.Network is { } n && Number(n.DownPerSecond) is { } down && Number(n.UpPerSecond) is { } up
                ? n with { DownPerSecond = down, UpPerSecond = up } : null,
            Disk = s.Disk is { } d ? new([.. d.Volumes.Where(v => v.Total > 0).Select(v => v with
                { Free = Math.Min(v.Free, v.Total), ReadPerSecond = Number(v.ReadPerSecond), WritePerSecond = Number(v.WritePerSecond) })],
                Number(d.ReadPerSecond), Number(d.WritePerSecond)) : null,
            Battery = s.Battery is { } b && Percent(b.Percent) is { } charge
                ? b with { Percent = charge, HealthPercent = Percent(b.HealthPercent), Left = b.Left > TimeSpan.Zero ? b.Left : null } : null,
        };
    }

    // MARK: Settings and history

    public Settings Settings
    {
        get => _settings;
        set
        {
            _settings = SettingsFile.Clean(value);
            // The texts of the limits follow the settings.
            _aiLines = null;
            SettingsFile.Save(_settingsPath, _settings);
            SetSampler();
            _ = InstallByItself();
            Raise();
        }
    }

    /// <summary>A rule for a part that this PC does not have is not shown.</summary>
    public IReadOnlyList<RuleRow> Rules => [.. _settings.Rules
        .Where(r => _snapshot is not { } s || r.Metric switch { RuleMetric.GpuLoad => s.Gpu is not null, RuleMetric.Battery => s.Battery is not null, _ => true })
        .Select(r => new RuleRow(r, AlertEngine.Title(r), _snapshot is { } now ? AlertEngine.Now(r, now) : null))];

    public void ResetSettings() => Settings = new Settings { Rules = AlertEngine.Defaults };

    // MARK: Sent alerts

    /// <summary>How many the Alerts page keeps. Only in the memory: a text can have the name of an account, and no file has that.</summary>
    private const int SentAlerts = 20;
    private readonly List<(string Title, string Body, DateTimeOffset At)> _notices = [];

    private void Notify(string title, string body, Section section)
    {
        _system.Notify(title, body, section.ToString());
        _notices.Insert(0, (title, body, _time.GetUtcNow()));
        if (_notices.Count > SentAlerts) _notices.RemoveAt(SentAlerts);
    }

    public IReadOnlyList<SentRow> Sent => [.. _notices.Select(a => new SentRow(a.Title, a.Body, When(a.At)))];

    public void ClearSent()
    {
        _notices.Clear();
        Raise();
    }

    /// <summary>"Today at 11:02", "Yesterday at 17:40", "Saturday at 14:02", "December 14 at 15:12": in the time of the user.</summary>
    private string When(DateTimeOffset at)
    {
        var words = System.Globalization.CultureInfo.InvariantCulture;
        DateTime then = TimeZoneInfo.ConvertTime(at, _time.LocalTimeZone).DateTime, today = _time.GetLocalNow().Date;
        var day = (today - then.Date).Days switch
        {
            0 => "Today",
            1 => "Yesterday",
            // Within a week the weekday says enough.
            > 1 and < 7 => then.ToString("dddd", words),
            _ => then.ToString(_system.DayFirst ? "d MMMM" : "MMMM d", words),
        };
        return $"{day} at {then.ToString(_system.TwelveHour ? "h:mm tt" : "HH:mm", words)}";
    }

    public void ClearHistory()
    {
        _history.Clear();
        SaveHistory();
        Raise();
    }

    /// <summary>Writes away from the UI thread, one after the other: an old write never comes after a clear.</summary>
    private void SaveHistory()
    {
        var bytes = _history.Encode();
        _historyWrite = _historyWrite.ContinueWith(_ => AtomicFile.Write(_historyPath, bytes), TaskScheduler.Default);
    }

    // MARK: AI accounts

    private void AiChanged(bool newReadings)
    {
        _aiLines = null;
        if (newReadings) AiAlerts();
        Raise();
    }

    /// <summary>The state stays in memory: after a start, the first reading never fires.</summary>
    private void AiAlerts()
    {
        var s = _settings;
        var enabled = new[] { (s.AiWarning, "warning"), (s.AiCritical, "critical"), (s.AiBurningFast, "burningFast"), (s.AiUseOrLose, "useItOrLoseIt") }
            .Where(k => k.Item1).Select(k => k.Item2);
        var lines = _ai.Accounts.SelectMany(a => (_ai.Readings.GetValueOrDefault(a.Id)?.Metrics ?? []).Select(metric => new { account = CoreAccount(a), metric }));
        var answer = HeronCoreLibrary.Call("ai.alerts", new
        {
            lines, thresholds = AiLevels, enabled, hideLabels = s.PrivacyMode, now = Now, zone = Style.Zone, state = _aiAlertState,
        })!;
        _aiAlertState = answer["state"]?.DeepClone();
        foreach (var alert in answer["fired"]!.AsArray())
            Notify(alert!["title"]!.GetValue<string>(), alert["body"]!.GetValue<string>(), Section.Ai);
    }

    public SignIn? SignIn => _signIn.Step;
    public void BeginSignIn(Provider provider, string? renewAccountId = null) => _signIn.Begin(provider, renewAccountId);
    public void UseBorrowed(Provider provider) => _signIn.UseBorrowed(provider);
    public void PasteCode(string text) => _signIn.Paste(text);
    public void CancelSignIn() => _signIn.Cancel();

    public void RenameAccount(string id, string label)
    {
        if (_ai.Find(id) is { } account && label.Trim() is { Length: > 0 } name) _ai.Update(account with { Label = name });
    }

    public void MoveAccount(string id, int step) => _ai.Move(id, step);

    public void RemoveAccount(string id)
    {
        _ai.Remove(id);
        if (_settings.Strip.Chosen.Any(c => c.StartsWith(id + "/", StringComparison.Ordinal)))
            Settings = _settings with { Strip = _settings.Strip with { Chosen = [.. _settings.Strip.Chosen.Where(c => !c.StartsWith(id + "/", StringComparison.Ordinal))] } };
    }
    public void RefreshAi() => _ = _ai.RefreshAll(force: true);
    public Task<string?> UseReset(string accountId, string grantId) => _ai.Claim(accountId, grantId);

    public async ValueTask DisposeAsync()
    {
        if (_ended) return;
        _ended = true;
        Changed = null;
        _timer?.Dispose();
        _signIn.Dispose();
        _ai.Dispose();
        _updater.Dispose();
        SaveHistory();
        // Not back on the UI thread: at the end of the app it can wait here.
        await _sampler.Stop().ConfigureAwait(false);
        await _historyWrite.ConfigureAwait(false);
        _http.Dispose();
    }
}
