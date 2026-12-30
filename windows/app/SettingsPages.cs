using Heron.Core;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Windows.System;
using Windows.UI.Core;

namespace Heron.App;

sealed class GeneralPage : IPage
{
    readonly IShell shell;
    readonly PopUp<Appearance> look;
    readonly PopUp<int> every, graphs;
    readonly Switch start, slow, privacy;
    readonly Button shortcut;
    readonly TextBlock shortcutText = Ui.Semi(), shortcutProblem = Ui.Text("", 11, Theme.Warning).Wrapped();
    bool recording;
    string? refused;

    public FrameworkElement Element { get; }

    public GeneralPage(IShell shell)
    {
        this.shell = shell;
        void Change(Func<Settings, Settings> change) => shell.Model.Settings = change(shell.Model.Settings);
        start = new("Open at login", on => { shell.System.StartsWithWindows = on; Update(); });
        slow = new("Slow down on low battery", on => Change(s => s with { SlowOnLowBattery = on }));
        privacy = new("Privacy Mode", on => Change(s => s with { PrivacyMode = on }));
        every = new("Update every", [(1, "1 second"), (2, "2 seconds"), (5, "5 seconds"), (60, "1 minute")], seconds => Change(s => s with { UpdateSeconds = seconds }));
        graphs = new("Graphs show the last", [(60, "1 minute"), (600, "10 minutes"), (3600, "1 hour"), (86400, "24 hours")], seconds => Change(s => s with { GraphSeconds = seconds }));
        look = new("Appearance", [(Appearance.System, "System"), (Appearance.Light, "Light"), (Appearance.Dark, "Dark")], choice => Change(s => s with { Appearance = choice }));
        shortcut = Ui.Button("", () => Record(!recording));
        shortcut.Content = shortcutText;
        shortcut.PreviewKeyDown += (_, e) => { if (recording) { e.Handled = e.Key != VirtualKey.Tab; Take(e.Key); } };
        shortcut.LostFocus += (_, _) => Record(false);
        AutomationProperties.SetLiveSetting(shortcutProblem, AutomationLiveSetting.Assertive);

        List<UIElement> first = [PageParts.Setting("Open at login", null, start.Element, first: true)];
        // A PC with no battery has nothing to slow down for.
        if (shell.Model.Parts.Contains(Section.Battery))
            first.Add(PageParts.Setting("Slow down on low battery", PageParts.About($"Under {HeronModel.LowBattery}, Heron reads every 5 seconds"), slow.Element));
        first.Add(PageParts.Setting("Privacy Mode", PageParts.About("Hides Heron when you share or record the screen. The tray icon and its tooltip belong to Windows and stay visible."), privacy.Element));
        first.Add(PageParts.Setting("Keyboard shortcut", PageParts.About("Opens the overview from any app"), shortcut));
        first.Add(shortcutProblem.Margin(0, 0, 0, 8));
        Element = PageParts.Page(PageParts.SettingsWidth, PageParts.Settings([.. first]),
            PageParts.Group("Readings", PageParts.Settings(
                PageParts.Setting("Update every", null, every.Element, first: true),
                PageParts.Setting("Graphs show the last", null, graphs.Element),
                PageParts.Setting("Appearance", null, look.Element))),
            PageParts.Settings(
                PageParts.Setting("Graph history", PageParts.About("Heron keeps the last 24 hours, on this PC"), Ui.Button("Clear History…", ClearHistory), first: true),
                PageParts.Setting("All settings", PageParts.About("Your accounts and the history stay"), Ui.Button("Reset All Settings…", Reset))));
    }

    public void Update()
    {
        var settings = shell.Model.Settings;
        look.Set(settings.Appearance);
        every.Set(settings.UpdateSeconds);
        graphs.Set(settings.GraphSeconds);
        start.Set(shell.System.StartsWithWindows);
        slow.Set(settings.SlowOnLowBattery);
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
        if (await Dialogs.Confirm(shell.Root, "Clear graph history?", "The graphs of the last 24 hours start again from now.", "Clear History"))
            shell.Model.ClearHistory();
    }

    async void Reset()
    {
        if (!await Dialogs.Confirm(shell.Root, "Reset all settings?", "Every setting goes back to its default, your rules too. Open at login, your accounts and the history stay.", "Reset All Settings")) return;
        shell.Model.ResetSettings();
        Update();
    }
}

/// <summary>The rules that send a notification, the ones for the AI limits, and what was sent.</summary>
sealed class AlertsPage : IPage
{
    readonly IShell shell;
    readonly StackPanel rules = Ui.Column(0), sent = Ui.Column(0);
    readonly List<RuleView> ruleViews = [];
    readonly List<SentView> sentViews = [];
    readonly TextBlock none = PageParts.About("No rules").Margin(0, 12, 0, 12), nothing = PageParts.About("Nothing sent yet").Margin(0, 12, 0, 12);
    readonly TextBlock lowAt = PageParts.About(), criticalAt = PageParts.About();
    readonly Switch warning, critical, burning, useOrLose, repeats;
    readonly Button remove, clear;
    string? selected;

    public FrameworkElement Element { get; }

    public AlertsPage(IShell shell)
    {
        this.shell = shell;
        warning = new("A limit is low", on => Change(s => s with { AiWarning = on }));
        critical = new("A limit is critical", on => Change(s => s with { AiCritical = on }));
        burning = new("A limit runs out before it resets", on => Change(s => s with { AiBurningFast = on }));
        useOrLose = new("A limit resets with more than half left", on => Change(s => s with { AiUseOrLose = on }));
        repeats = new("Limit repeats", on => Change(s => s with { LimitRepeats = on }));
        remove = Ui.IconButton(Icons.Minus, "Delete rule…", click: Remove);
        clear = Ui.Link("Clear Recent", shell.Model.ClearSent);
        var foot = Ui.Row(6, Ui.IconButton(Icons.Plus, "Add rule…", click: () => Edit(null)), remove).Margin(0, 8, 0, 8);
        Element = PageParts.Page(PageParts.SettingsWidth,
            PageParts.Group("Rules", Ui.Sheet(Ui.Column(0, rules, none, new Grid { Children = { Ui.Dashes(), foot } }), 14, 0)),
            PageParts.Group("AI Limits", PageParts.Settings(
                PageParts.Setting("A limit is low", lowAt, warning.Element, first: true),
                PageParts.Setting("A limit is critical", criticalAt, critical.Element),
                PageParts.Setting("A limit runs out before it resets", PageParts.About("At the pace of now"), burning.Element),
                PageParts.Setting("A limit resets with more than half left", PageParts.About("In the last 24 hours"), useOrLose.Element))),
            PageParts.Settings(PageParts.Setting("Limit repeats", PageParts.About("At most one notification for each rule in 10 minutes"), repeats.Element, first: true)),
            PageParts.Group("Recent", Ui.Sheet(Ui.Column(0, sent, nothing), 14, 0), clear));
    }

    void Change(Func<Settings, Settings> change) => shell.Model.Settings = change(shell.Model.Settings);

    void ChangeRule(string id, Func<Rule, Rule?> change) =>
        Change(s => s with { Rules = [.. s.Rules.Select(r => r.Id == id ? change(r) : r).OfType<Rule>()] });

    public void Update()
    {
        var (settings, all) = (shell.Model.Settings, shell.Model.Rules);
        if (all.All(r => r.Rule.Id != selected)) selected = null;
        rules.Sync(ruleViews, all, () => new RuleView(this));
        foreach (var view in ruleViews) view.Mark(view.Id == selected);
        remove.IsEnabled = selected is not null;
        none.Visible(all.Count == 0);
        var levels = shell.Model.AiLevels;
        lowAt.Set($"{levels.Warning}% left or less");
        criticalAt.Set($"{levels.Critical}% left or less");
        warning.Set(settings.AiWarning);
        critical.Set(settings.AiCritical);
        burning.Set(settings.AiBurningFast);
        useOrLose.Set(settings.AiUseOrLose);
        repeats.Set(settings.LimitRepeats);
        var recent = shell.Model.Sent;
        sent.Sync(sentViews, recent, () => new SentView());
        nothing.Visible(recent.Count == 0);
        clear.Visible(recent.Count > 0);
    }

    async void Remove()
    {
        if (shell.Model.Rules.FirstOrDefault(r => r.Rule.Id == selected) is { } row && await Dialogs.Confirm(shell.Root, "Delete this rule?", row.Title, "Delete Rule"))
            ChangeRule(row.Rule.Id, _ => null);
    }

    async void Edit(Rule? rule)
    {
        if (await Dialogs.EditRule(shell, shell.Model.Parts, rule) is not { } done) return;
        if (rule is null) Change(s => s with { Rules = [.. s.Rules, done] });
        else ChangeRule(rule.Id, r => done with { Id = r.Id, On = r.On });
    }

    sealed class RuleView : IView<RuleRow>
    {
        readonly CheckMark check;
        readonly TextBlock title = Ui.Text().Wrapped(), now = Ui.Text("", 11, Theme.Muted);
        readonly Button pick, edit;
        readonly Border face;
        readonly FrameworkElement line = PageParts.Line(1);
        RuleRow? row;
        public string Id => row?.Rule.Id ?? "";
        public FrameworkElement Element { get; }

        public RuleView(AlertsPage page)
        {
            check = new CheckMark("Rule", on => page.ChangeRule(Id, r => r with { On = on }));
            edit = Ui.Button("Edit…", () => { if (row is { } r) page.Edit(r.Rule); });
            edit.VerticalAlignment = VerticalAlignment.Center;
            pick = Ui.Surface(Ui.Columns("*,Auto", 10, title.Margin(0, 9, 0, 9), now), new(4, 0, 8, 0),
                () => { page.selected = page.selected == Id ? null : Id; page.Update(); }, sheet: false).Named("Rule");
            pick.BorderThickness = new(0);
            face = new Border { CornerRadius = new(4), MinHeight = 42, Margin = new(-6, 3, 0, 3), Child = Ui.Columns("Auto,*,Auto", 4, check.Element, pick, edit) };
            Element = new Grid { Children = { face, line } };
        }

        public void Update(RuleRow next, int index)
        {
            row = next;
            title.Set(next.Title);
            now.Set(next.Now is { } value ? $"{value} now" : "No reading on this PC");
            check.Set(next.Rule.On);
            check.Name(next.Title);
            pick.Named($"{next.Title}. {now.Text}");
            edit.Named($"Edit the rule {next.Title}");
            line.Visible(index > 0);
        }

        public void Mark(bool chosen)
        {
            face.Background = chosen ? Theme.Selected : Theme.Clear;
            AutomationProperties.SetItemStatus(pick, chosen ? "Selected" : "");
        }
    }

    sealed class SentView : IView<SentRow>
    {
        readonly TextBlock title = Ui.Text().Wrapped(), body = PageParts.About().Wrapped(), when = PageParts.About();
        readonly FrameworkElement line = PageParts.Line(2);
        public FrameworkElement Element { get; }

        public SentView()
        {
            var row = Ui.Columns("*,Auto", 12, Ui.Column(1, title, body).Margin(0, 8, 0, 8), when);
            row.Children.Add(line);
            Element = row;
        }

        public void Update(SentRow item, int index)
        {
            title.Set(item.Title);
            body.Show(item.Body);
            when.Set(item.When);
            line.Visible(index > 0);
        }
    }
}
