using Heron.Core;

namespace Heron.App;

/// <summary>A page of the sidebar. A hardware page has its section.</summary>
public sealed record PageId(string Name, Section? Section = null)
{
    public static readonly PageId Home = new("Overview"), Ai = new("AI Usage", Core.Section.Ai), General = new("General"), Taskbar = new("Taskbar"),
        Alerts = new("Alerts"), Accounts = new("AI Accounts"), Updates = new("Updates"), About = new("About");
    public static readonly PageId[] Hardware =
    [
        new("Processor", Core.Section.Cpu), new("Graphics", Core.Section.Gpu), new("Memory", Core.Section.Memory),
        new("Storage", Core.Section.Disk), new("Network", Core.Section.Network), new("Battery", Core.Section.Battery),
    ];
    public static readonly PageId[] Settings = [General, Taskbar, Alerts, Accounts, Updates, About];
    public static PageId Of(Section section) => section == Core.Section.Ai ? Ai : Hardware.First(p => p.Section == section);
}

/// <summary>What the search of the window lists. Term is the option that matched, when the name of the page did not.</summary>
public sealed record PageMatch(PageId Page, string? Term);

public static class PageSearch
{
    /// <summary>The names of what a page shows and sets, so a search for one finds its page.</summary>
    static string[] Terms(PageId page) => page.Section switch
    {
        Section.Cpu => ["CPU", "Cores", "Logical processors", "User", "System", "Top processes", "Show cores", "Speed"],
        Section.Gpu => ["GPU", "Video memory"],
        Section.Memory => ["RAM", "Cached", "Committed", "Largest apps", "Top processes"],
        Section.Disk => ["Disk", "Drive", "Volumes", "Free space", "Model", "Read", "Write"],
        Section.Network => ["Download", "Upload", "Units", "Rates in bits", "Bytes", "Interface", "Adapter"],
        Section.Battery => ["Charge", "Battery health", "Charge cycles", "Time left", "Power"],
        Section.Ai => ["Limits", "Claude", "ChatGPT", "OpenCode", "Limit resets", "Pace marks"],
        _ when page == PageId.Home => ["Tiles", "Edit the overview", "Restore defaults", "Right now"],
        _ when page == PageId.General =>
        [
            "Start with Windows", "Open at login", "Privacy Mode", "Screen sharing", "Screen recording", "Keyboard shortcut", "Update every", "Interval", "Refresh rate",
            "Graphs show the last", "Appearance", "Light", "Dark", "Slow down on low battery", "Graph history", "Clear history", "Reset all settings",
        ],
        _ when page == PageId.Taskbar =>
        [
            "Heron icon", "Tray icon", "Tooltip", "Colour", "Color", "Monochrome", "Metric colours", "Spacing", "Compact", "Wide", "Red warnings", "Labels", "Beside",
            "Above", "Items", "Order", "Preview", "Limits in the taskbar", "Overview cards", "Hidden cards",
        ],
        _ when page == PageId.Alerts =>
            ["Rules", "Notifications", "Add rule", "Limit repeats", "Recent", "Battery low", "AI limits", "A limit is low", "A limit is critical", "Runs out before it resets"],
        _ when page == PageId.Accounts =>
        [
            "Accounts", "Add account", "Sign in", "Remove account", "Rename", "Claude Code", "Codex", "Show usage as", "Amount left", "Amount used", "Reset times", "Low at",
            "Critical at", "Pace marks",
        ],
        _ when page == PageId.Updates => ["Check for updates", "Install updates", "Check Now", "New version", "Release notes", "What’s new", "What's new", "Version", "Download"],
        _ => ["Version", "Licence", "License", "Website", "Font"],
    };

    /// <summary>The pages that match, in the order of the sidebar. No text finds no page.</summary>
    /// <param name="parts">The parts that this PC has.</param>
    public static IReadOnlyList<PageMatch> Find(string query, IReadOnlyCollection<Section> parts)
    {
        var wanted = query.Trim();
        if (wanted.Length == 0) return [];
        bool Has(string text) => text.Contains(wanted, StringComparison.OrdinalIgnoreCase);
        return [.. ((PageId[])[PageId.Home, .. PageId.Hardware.Where(p => parts.Contains(p.Section!.Value)), PageId.Ai, .. PageId.Settings])
            .Select(p => Has(p.Name) ? new PageMatch(p, null) : Terms(p).FirstOrDefault(Has) is { } term ? new(p, term) : null).OfType<PageMatch>()];
    }
}
