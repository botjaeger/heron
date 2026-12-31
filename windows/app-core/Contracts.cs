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
/// <param name="User">The part of Percent that the programs use; System is the part of Windows itself.</param>
public sealed record CpuReading(double Percent, string? Name, int Logical, int? Cores, double? Ghz, IReadOnlyList<double>? Loads = null,
    double? User = null, double? System = null);

public sealed record GpuReading(double Percent, string? Name, ulong? MemoryUsed, ulong? MemoryTotal)
{
    /// <summary>The other graphics parts of this PC. The readings above are of the one with the most memory.</summary>
    public IReadOnlyList<(string Name, double Percent)> Others { get; init; } = [];
}

public sealed record ModuleReading(string? Slot, ulong Bytes, string? Kind, int? Speed, string? Maker, string? Part);

public sealed record MemoryReading(ulong Used, ulong Total, ulong? Cached, ulong? CommitUsed, ulong? CommitLimit)
{
    public IReadOnlyList<ModuleReading> Modules { get; init; } = [];
}

public sealed record NetworkReading(string Name, string? Adapter, double DownPerSecond, double UpPerSecond);

public sealed record VolumeReading(string Name, string? Label, ulong Total, ulong Free)
{
    /// <summary>The model of its disk, and "NVMe SSD" or "Hard drive".</summary>
    public string? Model { get; init; }
    public string? Kind { get; init; }
    /// <summary>On a cable: it can go away.</summary>
    public bool External { get; init; }
    public double? ReadPerSecond { get; init; }
    public double? WritePerSecond { get; init; }
}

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

/// <summary>Fraction is what the text says: what is left, or what is used when the user chose that. Pace is where an even
/// use would be by now, on the same bar.</summary>
public sealed record LimitRow(Provider Provider, string Title, double Fraction, string Value, string Note, Level Level, double? Pace);

public sealed record ProcessRow(string Name, string Value, double Fraction);

/// <summary>One card of the overview. Fraction is the bar below the title; Note is the line under the title, Foot the last line.</summary>
public sealed record Card(Section Section, string Title, Figure? Figure, double? Fraction, string? Note, string? Foot, Level Level)
{
    /// <summary>The second value under the figure: the upload.</summary>
    public string? Second { get; init; }
    /// <summary>The load of the CPU over the time of the graphs, 0 to 1, the newest at the end; System is the part of Windows in it.</summary>
    public IReadOnlyList<(double All, double System)> Bars { get; init; } = [];
    /// <summary>What the figure is made of: user and system, or the parts of the memory.</summary>
    public IReadOnlyList<Row> Parts { get; init; } = [];
    /// <summary>The small line beside the figure.</summary>
    public Chart? Spark { get; init; }
    public IReadOnlyList<LimitRow> Limits { get; init; } = [];
    /// <summary>The drives, when the card is about more than one.</summary>
    public IReadOnlyList<DriveRow> Drives { get; init; } = [];
    /// <summary>"1 running out · 1 used up".</summary>
    public string? Pill { get; init; }
    public Level PillLevel { get; init; }
}

/// <summary>One tile of the Overview page. Wave is the last 10 minutes of its value, 0 to 1, or a level now; empty for neither.</summary>
public sealed record Tile(Section Section, string Title, string Value, string? Note, Level Level, IReadOnlyList<double> Wave);

public sealed record Series(string Name, IReadOnlyList<ChartPoint> Points);

/// <summary>Value is null where there is a gap (Heron did not run, or the PC slept).</summary>
public readonly record struct ChartPoint(DateTimeOffset At, double? Value);

/// <summary>Max is 1 for a share; else the top of the axis in the unit of the values.</summary>
public sealed record Chart(IReadOnlyList<Series> Series, double Max, string StartLabel, string EndLabel, Func<double, string> Text)
{
    /// <summary>The time in the middle of the axis: "5 min".</summary>
    public string? MiddleLabel { get; init; }
}

/// <summary>The details of one section: the panel beside the overview and the page in the window.</summary>
public sealed record Detail(
    Section Section, string Title, string? Subtitle, Figure? Hero, string? HeroNote, Chart? Chart,
    IReadOnlyList<Row> Rows, IReadOnlyList<ProcessRow> Processes, Level Level)
{
    /// <summary>Each logical processor. Empty for every other section.</summary>
    public IReadOnlyList<ProcessorView> Processors { get; init; } = [];
    /// <summary>Each drive of this PC. Empty for every other section.</summary>
    public IReadOnlyList<DriveRow> Drives { get; init; } = [];
    /// <summary>What the part is made of: the modules of the memory, the other GPU.</summary>
    public PageGroup? Made { get; init; }
    /// <summary>What this PC has, over the title of the page.</summary>
    public string? About { get; init; }
    /// <summary>What the chart of the page can draw, the main one first.</summary>
    public IReadOnlyList<PageReading> Readings { get; init; } = [];
    /// <summary>The lists under the chart of the page.</summary>
    public IReadOnlyList<PageGroup> Groups { get; init; } = [];
}

/// <summary>One reading of a page with its history. A second line in the chart has the name of another reading.</summary>
public sealed record PageReading(string Key, string Value, string? Note, Level Level, Chart? Chart);

public sealed record PageGroup(string Title, string? Note, IReadOnlyList<PageRow> Rows);

/// <summary>Fraction is the bar under the row; null for a row with no bar.</summary>
public sealed record PageRow(string Key, string Value, string? Hint = null, double? Fraction = null, Level Level = Level.Normal);

/// <summary>One logical processor, named as in Task Manager: the first one is 0.</summary>
public sealed record ProcessorView(string Name, string Value, double Fraction, Chart? Chart);

/// <summary>Status names the worst thing that needs a look; More counts the others.</summary>
public sealed record Overview(string PcName, string? Uptime, string Status, int More, Level StatusLevel, IReadOnlyList<Card> Cards);

/// <summary>Something that needs a look, and the section that shows it.</summary>
public sealed record Concern(Section Section, string Title, string Text, Level Level);

/// <summary>The Overview page. About is the section that the headline is about; null when nothing needs a look. Crest is the
/// wave, 0 to 1; Wave is the chart it is drawn from. Chips: the value now, the limit, the time of the wave.</summary>
public sealed record Home(
    string Headline, string Sentence, Level Level, Section? About, Chart? Wave, IReadOnlyList<double> Crest, IReadOnlyList<string> Chips,
    IReadOnlyList<Concern> Also, IReadOnlyList<Tile> Tiles);

/// <summary>Text is null for the Heron icon.</summary>
public sealed record Tray(string? Text, Level Level, string Tooltip);

public sealed record PcSummary(string Name, string? Hardware, string? Uptime);

// ---- AI usage

public enum Provider { Claude, Codex, OpenCode }

/// <summary>Fraction and Pace: see <see cref="LimitRow"/>.</summary>
public sealed record AiLimit(string Key, string Title, double? Fraction, string Value, string? Note, Level Level, double? Pace = null);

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

/// <summary>Now is the reading that the rule is about: "45%", "341 GB free". Null when this PC does not give it.</summary>
public sealed record RuleRow(Rule Rule, string Title, string? Now);

/// <summary>A sent notification with its time in words: "Today at 11:02".</summary>
public sealed record SentRow(string Title, string Body, string When);

/// <summary>In % left: where a limit is low, and where it is critical.</summary>
public sealed record Levels(int Warning, int Critical);

public sealed record Settings
{
    public Appearance Appearance { get; init; } = Appearance.System;
    public int UpdateSeconds { get; init; } = 2;
    public TrayIcon TrayIcon { get; init; } = TrayIcon.Heron;
    public bool RedWarnings { get; init; } = true;
    public IReadOnlyList<Section> Tooltip { get; init; } = [Section.Cpu, Section.Memory, Section.Ai];
    public IReadOnlyList<Section> Order { get; init; } = Enum.GetValues<Section>();
    public IReadOnlyList<Section> Hidden { get; init; } = [];
    /// <summary>The tiles that the Overview page leaves out. The cards of the overview have their own list, Hidden.</summary>
    public IReadOnlyList<Section> HiddenTiles { get; init; } = [];
    /// <summary>The drives that the user turned on or off for the overview. One that is not in it follows the default.</summary>
    public IReadOnlyDictionary<string, bool> Drives { get; init; } = new Dictionary<string, bool>();
    /// <summary>The time that each graph shows: one of <see cref="GraphTimes"/>.</summary>
    public int GraphSeconds { get; init; } = 600;
    public bool SidebarHidden { get; init; }
    public bool ShowCores { get; init; } = true;
    public bool ShowCpuProcesses { get; init; } = true;
    public bool ShowMemoryProcesses { get; init; } = true;
    /// <summary>On a low battery Heron reads every 5 seconds.</summary>
    public bool SlowOnLowBattery { get; init; } = true;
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
    public int AiLowAt { get; init; } = 30;
    public int AiCriticalAt { get; init; } = 10;
    /// <summary>"76% used" in place of "24% left". Everywhere.</summary>
    public bool AiShowUsed { get; init; }
    /// <summary>"2d 3h" in place of "Thu 17:38".</summary>
    public bool AiTimeLeft { get; init; }
    public bool AiPaceMarks { get; init; } = true;
    /// <summary>At most one notification for each rule in 10 minutes.</summary>
    public bool LimitRepeats { get; init; } = true;

    /// <summary>Heron looks for a newer Heron once a day.</summary>
    public bool UpdateChecks { get; init; } = true;
    /// <summary>It also downloads one and installs it when Heron quits. It needs the checks.</summary>
    public bool UpdateInstalls { get; init; }

    /// <summary>A minute, ten minutes, an hour, a day.</summary>
    public static IReadOnlyList<int> GraphTimes { get; } = [60, 600, 3600, 86400];
    [System.Text.Json.Serialization.JsonIgnore]
    public TimeSpan GraphTime => TimeSpan.FromSeconds(GraphSeconds);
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
    /// <summary>Each tile that this PC has, in the order of the user, the hidden ones too.</summary>
    IReadOnlyList<Tile> Tiles { get; }
    /// <summary>The sections that this PC has a reading for.</summary>
    IReadOnlyList<Section> Parts { get; }
    Tray Tray { get; }
    Strip Strip(bool busy = false);
    IReadOnlyList<StripChoice> StripChoices { get; }
    /// <summary>The drives of this PC, for the lists of the settings.</summary>
    IReadOnlyList<DriveChoice> Drives { get; }
    void ShowDrive(string name, bool on);
    void ShowDriveOnStrip(string name, bool on);
    /// <param name="span">A minute, ten minutes, an hour or 24 hours.</param>
    Detail? Detail(Section section, TimeSpan span);

    AiPage Ai { get; }
    SignIn? SignIn { get; }
    void BeginSignIn(Provider provider, string? renewAccountId = null);
    void UseBorrowed(Provider provider);
    void PasteCode(string text);
    void CancelSignIn();
    void RenameAccount(string id, string label);
    /// <summary>Puts an account one or more places up or down. Every surface has this order.</summary>
    void MoveAccount(string id, int step);
    void RemoveAccount(string id);
    void RefreshAi();
    /// <summary>Spends a limit reset. The app asks the user first. Null is success, else the reason.</summary>
    Task<string?> UseReset(string accountId, string grantId);

    Settings Settings { get; set; }
    IReadOnlyList<RuleRow> Rules { get; }
    /// <summary>The last notifications since Heron started, the newest first.</summary>
    IReadOnlyList<SentRow> Sent { get; }
    void ClearSent();
    Levels AiLevels { get; }
    /// <summary>Every setting back to its default. The accounts and the history stay.</summary>
    void ResetSettings();

    /// <summary>The version of this Heron.</summary>
    string Version { get; }
    UpdateState Update { get; }
    void CheckForUpdates();
    /// <summary>The next step of an update: a check, or the download. The install needs the end of the app: see <see cref="ReadyUpdate"/>.</summary>
    void NextUpdateStep();
    /// <summary>The folder of a downloaded Heron that can take the place of this one.</summary>
    string? ReadyUpdate { get; }

    void ClearHistory();
}
