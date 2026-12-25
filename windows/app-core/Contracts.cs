namespace Heron.Core;

// What the Windows app (windows/app) draws and calls. Everything it shows is made here, as text and
// numbers, so the tests on any machine can check it. A reading this PC does not give is null.

public enum Section { Cpu, Gpu, Memory, Network, Disk, Ai, Battery }

public enum Level { Normal, Caution, Warning }

public enum Appearance { System, Light, Dark }

public enum TrayIcon { Heron, Cpu, Memory, Ai }

// ---- Readings

public sealed record ProcessUse(string Name, int Count, double? CpuPercent, ulong Bytes);

/// <param name="Loads">The load of each logical processor, in the order of Windows; null when Windows does not give all of them.</param>
public sealed record CpuReading(double Percent, string? Name, int Logical, int? Cores, double? Ghz, IReadOnlyList<double>? Loads = null);

public sealed record GpuReading(double Percent, string? Name, ulong? MemoryUsed, ulong? MemoryTotal);

public sealed record MemoryReading(ulong Used, ulong Total, ulong? Cached, ulong? CommitUsed, ulong? CommitLimit);

public sealed record NetworkReading(string Name, string? Adapter, double DownPerSecond, double UpPerSecond);

public sealed record VolumeReading(string Name, string? Label, ulong Total, ulong Free);

public sealed record DiskReading(IReadOnlyList<VolumeReading> Volumes, double? ReadPerSecond, double? WritePerSecond);

public sealed record BatteryReading(double Percent, bool Charging, bool PluggedIn, TimeSpan? Left, double? HealthPercent, int? Cycles);

public sealed record Snapshot(
    DateTimeOffset At, CpuReading? Cpu, GpuReading? Gpu, MemoryReading? Memory, NetworkReading? Network,
    DiskReading? Disk, BatteryReading? Battery, TimeSpan? Uptime, IReadOnlyList<ProcessUse> Processes);

/// <summary>Reads this PC. Called on one background thread, never twice at once.</summary>
public interface IHardwareSource : IDisposable
{
    /// <summary>A rate or a load needs two reads: it is null in the first one.</summary>
    /// <param name="withProcesses">False while no surface shows the process list.</param>
    Snapshot Read(bool withProcesses);
}

// ---- What the operating system does for the app

public interface ISecretStore
{
    string? Load(string id);
    bool Save(string id, string secret);
    void Delete(string id);
}

public interface ISystem
{
    /// <summary>12-hour clock and day-before-month, from the user's Windows settings.</summary>
    bool TwelveHour { get; }
    bool DayFirst { get; }
    void OpenBrowser(Uri address);
    void Notify(string title, string body, string? route);
    bool StartsWithWindows { get; set; }
}

// ---- Drawing

/// <summary>"45" and "%" are drawn in two sizes.</summary>
public sealed record Figure(string Value, string Unit = "");

public sealed record Row(string Key, string Value, Level Level = Level.Normal);

public sealed record LimitRow(string Title, double LeftFraction, string Left, string Note, Level Level);

public sealed record ProcessRow(string Name, string Value, double Fraction);

/// <summary>Bars holds the last minute of the CPU, 0 to 1. Fraction is the bar below the title.</summary>
public sealed record Card(
    Section Section, string Title, Figure? Figure, double? Fraction, IReadOnlyList<double>? Bars,
    string? FootLeft, string? FootRight, IReadOnlyList<LimitRow> Limits, Level Level)
{
    /// <summary>The last 10 minutes of the figure, on the tiles of the home page. Null when it has no history.</summary>
    public Chart? Spark { get; init; }
}

public sealed record Series(string Name, IReadOnlyList<ChartPoint> Points);

/// <summary>Value is null where there is a gap (Heron did not run, or the PC slept).</summary>
public readonly record struct ChartPoint(DateTimeOffset At, double? Value);

/// <summary>Max is 1 for a share; else the top of the axis in the unit of the values.</summary>
public sealed record Chart(IReadOnlyList<Series> Series, double Max, string StartLabel, string EndLabel, Func<double, string> Text);

/// <summary>The details of one section: the panel beside the overview and the page in the window.</summary>
public sealed record Detail(
    Section Section, string Title, string? Subtitle, Figure? Hero, string? HeroNote, Chart? Chart,
    IReadOnlyList<Row> Rows, IReadOnlyList<ProcessRow> Processes, Level Level)
{
    /// <summary>Each logical processor. Empty for every other section.</summary>
    public IReadOnlyList<ProcessorView> Processors { get; init; } = [];
}

/// <summary>One logical processor, named as in Task Manager: the first one is 0.</summary>
public sealed record ProcessorView(string Name, string Value, double Fraction, Chart? Chart);

public sealed record Overview(string PcName, string? Uptime, string Status, Level StatusLevel, IReadOnlyList<Card> Cards);

public sealed record Home(string Headline, string Sentence, Level Level, Chart? Wave, IReadOnlyList<string> Chips, IReadOnlyList<Card> Tiles);

/// <summary>Text is null for the Heron icon.</summary>
public sealed record Tray(string? Text, Level Level, string Tooltip);

public sealed record PcSummary(string Name, string? Hardware, string? Uptime);

// ---- AI usage

public enum Provider { Claude, Codex, OpenCode }

public sealed record AiLimit(string Key, string Title, double? LeftFraction, string Value, string? Note, Level Level);

public sealed record ResetMark(double Position, bool Hollow, string Tooltip);

/// <summary>Positions run from 0 (now) to 1 (30 days). Out is the time the limit is used up.</summary>
public sealed record ResetLane(string Title, IReadOnlyList<ResetMark> Refills, (double From, double To)? Out);

public sealed record ResetUse(string GrantId, string Title, int Count, string? Expires, bool Usable, string Confirmation);

public sealed record ResetStrip(
    string AccountId, string Account, int Available, IReadOnlyList<ResetMark> Free, bool MoreAfter,
    IReadOnlyList<ResetLane> Lanes, IReadOnlyList<Row> Dates, string? Advice, IReadOnlyList<ResetUse> Uses);

/// <summary>Problem comes with its way out: CanSignInAgain is true only when the sign-in expired.</summary>
public sealed record AiAccount(
    string Id, Provider Provider, string ProviderName, string Label, string? Plan, IReadOnlyList<AiLimit> Limits,
    string? Problem, bool CanSignInAgain, bool Borrowed, bool Refreshing, string? Updated);

public sealed record AiPage(IReadOnlyList<AiAccount> Accounts, IReadOnlyList<ResetStrip> Strips);

public abstract record SignIn
{
    /// <summary>The browser is open and Heron waits for it.</summary>
    public sealed record Waiting(Provider Provider, Uri Address, bool CanPasteCode) : SignIn;
    /// <summary>The user types this code on the provider's page.</summary>
    public sealed record Code(Provider Provider, string UserCode, Uri Address) : SignIn;
    /// <summary>The provider's CLI on this PC is signed in: Heron can read that sign-in.</summary>
    public sealed record Borrow(Provider Provider, string Command) : SignIn;
    public sealed record Failed(Provider Provider, string Reason) : SignIn;
    public sealed record Done(string AccountId) : SignIn;
}

// ---- Alerts and settings

public enum RuleMetric { CpuLoad, GpuLoad, MemoryUsed, DiskFree, Battery }

public sealed record Rule(string Id, RuleMetric Metric, double Threshold, int Seconds, string? Volume, bool On);

public sealed record RuleRow(Rule Rule, string Title);

public sealed record Settings
{
    public Appearance Appearance { get; init; } = Appearance.System;
    public int UpdateSeconds { get; init; } = 2;
    public TrayIcon TrayIcon { get; init; } = TrayIcon.Heron;
    public bool RedWarnings { get; init; } = true;
    public IReadOnlyList<Section> Tooltip { get; init; } = [Section.Cpu, Section.Memory, Section.Ai];
    public IReadOnlyList<Section> Order { get; init; } = Enum.GetValues<Section>();
    public IReadOnlyList<Section> Hidden { get; init; } = [];
    /// <summary>Null is no shortcut. "Ctrl+Alt+H" when the user never chose one.</summary>
    public string? Shortcut { get; init; } = "Ctrl+Alt+H";
    public bool PrivacyMode { get; init; }
    /// <summary>Network speeds in bits (Mb/s), as internet plans have them. Everywhere.</summary>
    public bool NetworkInBits { get; init; }
    public StripSettings Strip { get; init; } = new();
    public IReadOnlyList<Rule> Rules { get; init; } = [];
    public bool AiWarning { get; init; } = true;
    public bool AiCritical { get; init; } = true;
    public bool AiBurningFast { get; init; } = true;
    public bool AiUseOrLose { get; init; }
}

/// <summary>
/// The one object the app talks to. Its members are called on the UI thread; it raises Changed there
/// too (through the context it was made on). HeronModel is the implementation.
/// </summary>
public interface IHeronModel : IAsyncDisposable
{
    event Action? Changed;
    void Start();

    /// <summary>Which surface is open: it decides how often and what Heron reads.</summary>
    void Show(bool overviewOpen, Section? detail, bool windowOpen);

    /// <summary>False in the first half second: surfaces keep their size and draw no number.</summary>
    bool HasReadings { get; }
    PcSummary Pc { get; }
    Overview Overview { get; }
    Home Home { get; }
    Tray Tray { get; }
    Strip Strip(bool busy = false);
    IReadOnlyList<StripChoice> StripChoices { get; }
    /// <param name="span">Ten minutes, an hour or 24 hours.</param>
    Detail? Detail(Section section, TimeSpan span);

    AiPage Ai { get; }
    SignIn? SignIn { get; }
    void BeginSignIn(Provider provider, string? renewAccountId = null);
    void UseBorrowed(Provider provider);
    void PasteCode(string text);
    void CancelSignIn();
    void RenameAccount(string id, string label);
    void RemoveAccount(string id);
    void RefreshAi();
    /// <summary>Spends a limit reset. The app asks the user first. Null is success, else the reason.</summary>
    Task<string?> UseReset(string accountId, string grantId);

    Settings Settings { get; set; }
    IReadOnlyList<RuleRow> Rules { get; }
    void ClearHistory();
}
