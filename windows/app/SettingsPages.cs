using Heron.Core;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Windows.System;
using Windows.UI.Core;

namespace Heron.App;

sealed class TrayPage : IPage
{
    readonly IShell shell;
    readonly Segments<TrayIcon> shows;
    readonly Switch red, start;
    readonly List<(Section Section, Switch Switch, Grid Row)> tips = [];
    readonly FrameworkElement glyph, redGlyph;
    readonly TextBlock number = Ui.Bold("", 17), clock = Ui.Text("", 12, Theme.TaskbarInk);

    public FrameworkElement Element { get; }

    public TrayPage(IShell shell)
    {
        this.shell = shell;
        glyph = Icons.Glyph(20, Theme.TaskbarInk);
        redGlyph = Icons.Glyph(20, Theme.TaskbarWarning);
        var icon = new Grid { Width = 26, Height = 24, Children = { glyph, redGlyph, number } };
        number.HorizontalAlignment = HorizontalAlignment.Center;
        number.CharacterSpacing = -40;
        var bar = new Border
        {
            Height = 48,
            CornerRadius = new(4),
            Background = Theme.Taskbar,
            Padding = new(16, 0, 16, 0),
            Child = Ui.Row(16, Icons.Icon(Icons.ChevronUp, 12, Theme.TaskbarInk), icon, clock).Right(),
        }.Quiet();
        shows = new("Icon shows", [(TrayIcon.Heron, "Heron"), (TrayIcon.Cpu, "CPU %"), (TrayIcon.Memory, "Memory %"), (TrayIcon.Ai, "AI % left")],
            choice => Change(s => s with { TrayIcon = choice }));
        red = new("Red warnings", on => Change(s => s with { RedWarnings = on }));
        start = new("Start with Windows", on => { shell.System.StartsWithWindows = on; Update(); });

        var choice = Ui.Column(8, Ui.Bold("Icon shows", 14), PageParts.About("One icon. Windows has no room for text beside it.").Wrapped(), shows.Element).Margin(0, 12, 0, 14);
        var left = Ui.Sheet(Ui.Column(0, choice,
            PageParts.Setting("Red warnings", PageParts.About("Busy for a minute, nearly full, low battery, or an AI limit running low"), red.Element),
            PageParts.Setting("Start with Windows", null, start.Element)), 20, 8);

        var list = Ui.Column(0, Ui.Label("In the tooltip").Margin(0, 10, 0, 4));
        foreach (var (section, name) in new[] { (Section.Cpu, "CPU"), (Section.Memory, "Memory"), (Section.Ai, "AI usage"), (Section.Network, "Network"), (Section.Battery, "Battery") })
        {
            var one = new Switch($"{name} in the tooltip", on => Change(s => s with
            {
                // In the order of the overview, whatever the order of the clicks.
                Tooltip = [.. s.Order.Where(o => o == section ? on : s.Tooltip.Contains(o))],
            }));
            var row = PageParts.Setting(name, null, one.Element);
            tips.Add((section, one, row));
            list.Children.Add(row);
        }
        Element = PageParts.Page(
            PageParts.Head(Ui.Label("Customize"), "Tray icon"),
            Ui.Sheet(Ui.Column(14, Ui.Label("In your taskbar"), bar), 22, 18),
            PageParts.Pair(left, Ui.Sheet(list, 20, 8)),
            Ui.Text("Windows hides new icons. Open the hidden icons (the arrow beside the clock) and drag Heron to the taskbar to keep it in view.", 13, Theme.Muted).Wrapped());
    }

    void Change(Func<Settings, Settings> change) => shell.Model.Settings = change(shell.Model.Settings);

    public void Update()
    {
        var (settings, tray) = (shell.Model.Settings, shell.Model.Tray);
        shows.Set(settings.TrayIcon);
        red.Set(settings.RedWarnings);
        start.Set(shell.System.StartsWithWindows);
        var alarm = tray.Level == Level.Warning;
        glyph.Visible(tray.Text is null && !alarm);
        redGlyph.Visible(tray.Text is null && alarm);
        number.Show(tray.Text);
        number.Foreground = alarm ? Theme.TaskbarWarning : Theme.TaskbarInk;
        clock.Set(DateTime.Now.ToString(shell.System.TwelveHour ? "h:mm tt" : "HH:mm", System.Globalization.CultureInfo.InvariantCulture));
        var known = shell.Model.Home.Tiles.Select(t => t.Section).ToHashSet();
        foreach (var (section, one, row) in tips)
        {
            one.Set(settings.Tooltip.Contains(section));
            row.Visible(section == Section.Ai || known.Contains(section));
        }
    }
}

sealed class SettingsPage : IPage
{
    readonly IShell shell;
    readonly Segments<Appearance> look;
    readonly Switch privacy;
    readonly Button shortcut;
    readonly TextBlock shortcutText = Ui.Semi(), shortcutProblem = Ui.Text("", 12.5, Theme.Warning).Wrapped();
    bool recording;
    string? refused;

    public FrameworkElement Element { get; }

    public SettingsPage(IShell shell)
    {
        this.shell = shell;
        look = new("Appearance", [(Appearance.System, "System"), (Appearance.Light, "Light"), (Appearance.Dark, "Dark")],
            choice => shell.Model.Settings = shell.Model.Settings with { Appearance = choice });
        privacy = new("Privacy Mode", on => shell.Model.Settings = shell.Model.Settings with { PrivacyMode = on });
        shortcut = Ui.Button("", () => Record(!recording));
        shortcut.Content = shortcutText;
        shortcut.PreviewKeyDown += (_, e) => { if (recording) { e.Handled = e.Key != VirtualKey.Tab; Take(e.Key); } };
        shortcut.LostFocus += (_, _) => Record(false);
        AutomationProperties.SetLiveSetting(shortcutProblem, AutomationLiveSetting.Assertive);
        var clear = Ui.Button("Clear history…", ClearHistory);

        var left = Ui.Sheet(Ui.Column(0,
            PageParts.Setting("Appearance", null, look.Element, first: true),
            PageParts.Setting("Keyboard shortcut", PageParts.About("Opens the overview from any app"), shortcut), shortcutProblem.Margin(0, 0, 0, 10),
            PageParts.Setting("Privacy Mode", PageParts.About("Hides Heron from screen sharing and recordings. The tray icon and its tooltip belong to Windows and stay visible."), privacy.Element)), 20, 8);
        var right = Ui.Sheet(PageParts.Setting("History", PageParts.About("The last 24 hours, kept on this PC"), clear, first: true), 20, 8);
        Element = PageParts.Page(PageParts.Head(Ui.Label("Heron"), "Settings"), PageParts.Pair(left, right));
    }

    public void Update()
    {
        var settings = shell.Model.Settings;
        look.Set(settings.Appearance);
        privacy.Set(settings.PrivacyMode);
        var now = Shortcut.Parse(settings.Shortcut);
        var text = recording ? "Press the keys…" : now?.Label ?? "None";
        shortcutText.Set(text);
        AutomationProperties.SetName(shortcut, recording ? "Press the keys of the new shortcut. Backspace clears it. Escape cancels." : $"Keyboard shortcut: {text}. Change");
        shortcutProblem.Show(refused ?? (recording ? null : shell.ShortcutProblem));
    }

    void Record(bool on)
    {
        if (recording == on) return;
        recording = on;
        refused = null;
        // Heron's own shortcut would open the overview in place of coming here.
        shell.PauseShortcut(on);
        Update();
    }

    void Take(VirtualKey key)
    {
        static bool Down(VirtualKey k) => InputKeyboardSource.GetKeyStateForCurrentThread(k).HasFlag(CoreVirtualKeyStates.Down);
        switch (key)
        {
            case VirtualKey.Escape or VirtualKey.Tab: Record(false); return;
            case VirtualKey.Back or VirtualKey.Delete: Save(null); return;
        }
        var wanted = new Shortcut(Down(VirtualKey.Control), Down(VirtualKey.Menu), Down(VirtualKey.Shift),
            Down(VirtualKey.LeftWindows) || Down(VirtualKey.RightWindows), (int)key);
        // A key such as Ctrl comes first, alone. Return can still be down from the start.
        if (key is VirtualKey.Enter or VirtualKey.Control or VirtualKey.Menu or VirtualKey.Shift or VirtualKey.LeftWindows or VirtualKey.RightWindows
            or VirtualKey.LeftControl or VirtualKey.RightControl or VirtualKey.LeftMenu or VirtualKey.RightMenu or VirtualKey.LeftShift or VirtualKey.RightShift) return;
        if (wanted.IsUsable) { Save(wanted.ToString()); return; }
        refused = "Use Ctrl, Alt or the Windows key together with a letter, a digit, F1 to F12 or space.";
        Update();
    }

    void Save(string? text)
    {
        recording = false;
        refused = null;
        shell.Model.Settings = shell.Model.Settings with { Shortcut = text };
        shell.PauseShortcut(false);
        Update();
    }

    async void ClearHistory()
    {
        if (await Dialogs.Confirm(shell.Root, "Clear the history?", "The graphs of the last 24 hours start again from now.", "Clear history"))
            shell.Model.ClearHistory();
    }
}

sealed class AlertsPage : IPage
{
    readonly IShell shell;
    readonly StackPanel rules = Ui.Column(0);
    readonly List<RuleView> ruleViews = [];
    readonly TextBlock none = PageParts.About("No rules. Add one to get a notification.").Margin(0, 6, 0, 12);
    readonly Switch warning, critical, burning, useOrLose;

    public FrameworkElement Element { get; }

    public AlertsPage(IShell shell)
    {
        this.shell = shell;
        // The levels are the ones the alerts use.
        var levels = HeronCoreLibrary.Call("ai.thresholds", new { })!;
        string Left(string key) => $"{levels[key]!.GetValue<double>():0}% left";
        warning = new("Warning", on => Change(s => s with { AiWarning = on }));
        critical = new("Critical", on => Change(s => s with { AiCritical = on }));
        burning = new("Burning fast", on => Change(s => s with { AiBurningFast = on }));
        useOrLose = new("Use it or lose it", on => Change(s => s with { AiUseOrLose = on }));
        var left = Ui.Sheet(Ui.Column(0, Ui.Label("This PC").Margin(0, 10, 0, 4), rules, none), 20, 8);
        var right = Ui.Sheet(Ui.Column(0, Ui.Label("AI usage").Margin(0, 10, 0, 4),
            PageParts.Setting($"Warning, {Left("warning")}", null, warning.Element, plain: true),
            PageParts.Setting($"Critical, {Left("critical")}", null, critical.Element, plain: true),
            PageParts.Setting("Burning fast", PageParts.About("Would run out before it resets at this pace"), burning.Element, plain: true),
            PageParts.Setting("Use it or lose it", PageParts.About("Resets within 24 h with over half left"), useOrLose.Element, plain: true)), 20, 8);
        Element = PageParts.Page(PageParts.Head(Ui.Label("Notifications"), "Alerts", Ui.Button("Add rule…", AddRule)), PageParts.Pair(left, right));
    }

    void Change(Func<Settings, Settings> change) => shell.Model.Settings = change(shell.Model.Settings);

    void ChangeRule(string id, Func<Rule, Rule?> change) =>
        Change(s => s with { Rules = [.. s.Rules.Select(r => r.Id == id ? change(r) : r).OfType<Rule>()] });

    public void Update()
    {
        var settings = shell.Model.Settings;
        rules.Sync(ruleViews, shell.Model.Rules, () => new RuleView(
            (id, on) => ChangeRule(id, r => r with { On = on }), Remove));
        none.Visible(ruleViews.Count == 0);
        warning.Set(settings.AiWarning);
        critical.Set(settings.AiCritical);
        burning.Set(settings.AiBurningFast);
        useOrLose.Set(settings.AiUseOrLose);
    }

    async void Remove(RuleRow row)
    {
        if (await Dialogs.Confirm(shell.Root, "Remove this rule?", row.Title, "Remove rule")) ChangeRule(row.Rule.Id, _ => null);
    }

    async void AddRule()
    {
        if (await Dialogs.AddRule(shell, [.. shell.Model.Home.Tiles.Select(t => t.Section)]) is { } rule)
            Change(s => s with { Rules = [.. s.Rules, rule] });
    }

    sealed class RuleView : IView<RuleRow>
    {
        readonly Action<string, bool> flip;
        readonly TextBlock title = Ui.Text("", 14).Wrapped();
        readonly Grid grid;
        readonly Button remove;
        Switch? toggle;
        RuleRow? row;
        public FrameworkElement Element => grid;

        public RuleView(Action<string, bool> flip, Action<RuleRow> removed)
        {
            this.flip = flip;
            remove = Ui.Link("Remove…", () => { if (row is { } r) removed(r); }, Theme.Warning, 12.5);
            grid = Ui.Columns("*,Auto,Auto", 14, title.Margin(0, 12, 0, 12), remove);
            var line = Ui.Dashes();
            Grid.SetColumnSpan(line, 3);
            grid.Children.Add(line);
        }

        public void Update(RuleRow next, int index)
        {
            if (toggle is null || row?.Title != next.Title)
            {
                if (toggle is not null) grid.Children.Remove(toggle.Element);
                toggle = new Switch(next.Title, on => flip(row!.Rule.Id, on));
                grid.Children.Add(toggle.Element.At(column: 2));
                AutomationProperties.SetName(remove, $"Remove the rule {next.Title}");
            }
            row = next;
            title.Set(next.Title);
            toggle.Set(next.Rule.On);
        }
    }
}
