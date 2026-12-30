using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace Heron.App;

/// <summary>Every account with its limits in two columns, then the limit resets of each account that has some. With 100 accounts
/// the groups stay and only the texts that changed are set.</summary>
sealed class AiUsagePage : IPage
{
    readonly IShell shell;
    readonly MenuFlyoutItem refresh = new() { Text = "Refresh Now" };
    readonly StackPanel none;
    readonly BalancedPanel accounts = new();
    readonly List<AccountView> accountViews = [];
    readonly StackPanel strips = Ui.Column(20);
    readonly List<StripView> stripViews = [];
    readonly ToggleMenuFlyoutItem pace = new() { Text = "Show Pace Marks" };

    public FrameworkElement Element { get; }
    public string? About { get; private set; }
    public FrameworkElement Controls { get; }

    public AiUsagePage(IShell shell)
    {
        this.shell = shell;
        void Add() => _ = Dialogs.SignIn(shell, null);
        refresh.Click += (_, _) => shell.Model.RefreshAi();
        pace.Click += (_, _) => shell.Model.Settings = shell.Model.Settings with { AiPaceMarks = pace.IsChecked };
        var settings = new MenuFlyoutItem { Text = "AI Account Settings" };
        settings.Click += (_, _) => shell.Go(PageId.Accounts);
        var menu = new MenuFlyout { Items = { refresh, pace, new MenuFlyoutSeparator(), settings } };
        Controls = Ui.Row(10, Ui.Button("Add Account…", Add), Ui.IconButton(Icons.ViewOptions, "View options", menu));
        none = Ui.Column(8, Ui.Heading("No accounts", 17), Ui.Text("Add a Claude, ChatGPT or OpenCode account to see its limits.", 13, Theme.Muted).Wrapped(),
            Ui.Button("Add Account…", Add, primary: true)).Margin(0, 80, 0, 0);
        foreach (var child in none.Children.OfType<FrameworkElement>()) child.HorizontalAlignment = HorizontalAlignment.Center;
        Element = PageParts.Page(PageParts.Widest, none, accounts, strips);
    }

    public void Update()
    {
        var page = shell.Model.Ai;
        About = page.Accounts.Count switch { 0 => "Accounts", 1 => "1 account", var n => $"{n} accounts" };
        pace.IsChecked = shell.Model.Settings.AiPaceMarks;
        none.Visible(page.Accounts.Count == 0);
        refresh.IsEnabled = page.Accounts.Count > 0 && !page.Accounts.Any(a => a.Refreshing);
        // Two accounts of one provider need their names.
        var several = page.Accounts.GroupBy(a => a.Provider).Where(g => g.Count() > 1).Select(g => g.Key).ToHashSet();
        accounts.Sync(accountViews, [.. page.Accounts.Select(a => (a, several.Contains(a.Provider)))], () => new AccountView(shell));
        strips.Visible(page.Strips.Count > 0);
        strips.Sync(stripViews, page.Strips, () => new StripView(shell));
    }

    sealed class AccountView : IView<(AiAccount Account, bool Named)>
    {
        readonly TextBlock name = Ui.Heading("", 14), about = Ui.Text("", 11, Theme.Muted), problem = Ui.Text("", 13, Theme.Warning).Wrapped();
        readonly TextBlock old = PageParts.About("The last limits Heron read are below.");
        readonly Button again;
        readonly StackPanel limits = Ui.Column(0), trouble;
        readonly List<LimitView> limitViews = [];
        AiAccount? account;

        public FrameworkElement Element { get; }

        public AccountView(IShell shell)
        {
            again = Ui.Button("Sign In Again…", () => { if (account is { } a) _ = Dialogs.SignIn(shell, a); }).Left();
            trouble = Ui.Column(6, problem, old, again).Margin(0, 11, 0, 11);
            Element = PageParts.Group(name, Ui.Sheet(Ui.Column(0, trouble, limits), 14, 0), about);
        }

        public void Update((AiAccount Account, bool Named) item, int index)
        {
            var next = item.Account;
            if (account?.Label != next.Label || account.ProviderName != next.ProviderName) again.Named($"Sign in again: {next.ProviderName}, {next.Label}");
            account = next;
            name.Set(item.Named ? $"{next.ProviderName}, {next.Label}" : next.ProviderName);
            about.Set(next.Refreshing ? "Refreshing…" : next.Plan is { } plan ? $"{plan} plan" : next.Updated);
            ToolTipService.SetToolTip(about, next.Updated);
            trouble.Visible(next.Problem is not null || next.CanSignInAgain || next.Limits.Count == 0);
            problem.Set(next.Problem ?? (next.Limits.Count == 0 ? "Not read yet" : null));
            problem.Foreground = next.Problem is null ? Theme.Muted : Theme.Warning;
            old.Visible(next.Problem is not null && next.Limits.Count > 0);
            again.Visible(next.CanSignInAgain);
            limits.Sync(limitViews, next.Limits, () => new LimitView());
            limitViews.ForEach(v => v.Line.Visible(!ReferenceEquals(v, limitViews[0]) || trouble.Visibility == Visibility.Visible));
        }
    }

    sealed class LimitView : IView<AiLimit>
    {
        readonly TextBlock title = Ui.Text(), value = Ui.Display("", 16), note = Ui.Text("", 11, Theme.Muted).Wrapped();
        readonly Border icon = new() { VerticalAlignment = VerticalAlignment.Center };
        readonly PaceBar bar = new(7);
        Level? drawn;
        public FrameworkElement Line { get; } = PageParts.Line(1);
        public FrameworkElement Element { get; }

        public LimitView()
        {
            var words = Ui.Column(6, Ui.Columns("Auto,Auto,*", 7, title, icon, value.Right()), bar.Element, note).Margin(0, 11, 0, 11);
            Element = new Grid { Children = { words, Line } };
        }

        public void Update(AiLimit limit, int index)
        {
            title.Set(limit.Title);
            if (drawn != limit.Level)
            {
                drawn = limit.Level;
                icon.Child = limit.Level == Level.Normal ? null : Icons.Icon(Icons.Alert, 14, Theme.Value(limit.Level, Theme.Ink)).Quiet();
            }
            value.Set(limit.Value);
            value.Foreground = Theme.Value(limit.Level, Theme.Ink);
            bar.Element.Visible(limit.Fraction is not null);
            if (limit.Fraction is { } share) bar.Set(share, limit.Pace, Theme.Value(limit.Level, Theme.Mark(Section.Ai)));
            note.Show(limit.Note);
        }
    }
}

/// <summary>A bar with a small upright mark where an even use would be by now.</summary>
sealed class PaceBar
{
    readonly Bar bar;
    readonly Border mark = new() { Width = 2, Background = Theme.Ink, CornerRadius = new(1), HorizontalAlignment = HorizontalAlignment.Left };
    double? pace;
    public Grid Element { get; }

    public PaceBar(double height)
    {
        bar = new(height);
        mark.Height = height + 6;
        Element = new Grid { Height = height + 6, VerticalAlignment = VerticalAlignment.Center, Children = { bar.Element, mark } }.Quiet();
        Element.SizeChanged += (_, _) => Place();
    }

    public void Set(double share, double? even, Brush brush)
    {
        bar.Set(share, brush);
        mark.Visible(even is not null);
        if (pace == even) return;
        pace = even;
        Place();
    }

    void Place() => mark.Margin = new(Math.Max(0, Math.Clamp(pace ?? 0, 0, 1) * (Element.ActualWidth - 2)), 0, 0, 0);
}

/// <summary>The accounts and how their limits read. The limits themselves are on the AI Usage page.</summary>
sealed class AccountsPage : IPage
{
    readonly IShell shell;
    readonly StackPanel rows = Ui.Column(0);
    readonly List<AccountRow> views = [];
    readonly TextBlock none = PageParts.About("No accounts").Margin(0, 12, 0, 12);
    readonly PopUp<bool> usage, times;
    readonly PopUp<int> low, critical;
    readonly Switch pace;
    readonly Button remove;
    string? selected;

    public FrameworkElement Element { get; }

    public AccountsPage(IShell shell)
    {
        this.shell = shell;
        void Change(Func<Settings, Settings> change) => shell.Model.Settings = change(shell.Model.Settings);
        usage = new("Show usage as", [(false, "Amount left"), (true, "Amount used")], on => Change(s => s with { AiShowUsed = on }));
        times = new("Reset times", [(false, "Clock"), (true, "Time left")], on => Change(s => s with { AiTimeLeft = on }));
        low = new("Low at", [.. new[] { 20, 30, 40, 50 }.Select(n => (n, $"{n}% left"))], n => Change(s => s with { AiLowAt = n }));
        critical = new("Critical at", [.. new[] { 5, 10, 15, 20 }.Select(n => (n, $"{n}% left"))], n => Change(s => s with { AiCriticalAt = n }));
        pace = new("Pace marks", on => Change(s => s with { AiPaceMarks = on }));
        remove = Ui.IconButton(Icons.Minus, "Remove account…", click: () => { if (Chosen is { } a) Remove(a); });
        var foot = Ui.Row(6, Ui.IconButton(Icons.Plus, "Add account…", click: () => _ = Dialogs.SignIn(shell, null)), remove).Margin(0, 8, 0, 8);
        Element = PageParts.Page(PageParts.SettingsWidth,
            PageParts.Group("Accounts", Ui.Sheet(Ui.Column(0, rows, none, new Grid { Children = { Ui.Dashes(), foot } }), 14, 0)),
            PageParts.Group("Limits", PageParts.Settings(
                PageParts.Setting("Show usage as", null, usage.Element, first: true),
                PageParts.Setting("Reset times", null, times.Element),
                PageParts.Setting("Low at", PageParts.About("Amber from here"), low.Element),
                PageParts.Setting("Critical at", PageParts.About("Red from here"), critical.Element),
                PageParts.Setting("Pace marks", PageParts.About("Where an even pace would be by now"), pace.Element))));
    }

    AiAccount? Chosen => shell.Model.Ai.Accounts.FirstOrDefault(a => a.Id == selected);

    public void Update()
    {
        var (settings, all) = (shell.Model.Settings, shell.Model.Ai.Accounts);
        none.Visible(all.Count == 0);
        if (all.All(a => a.Id != selected)) selected = null;
        remove.IsEnabled = selected is not null;
        rows.Sync(views, all, () => new AccountRow(this));
        foreach (var view in views) view.Mark(view.Id == selected, all.Count);
        usage.Set(settings.AiShowUsed);
        times.Set(settings.AiTimeLeft);
        // The levels that Heron uses: the core keeps critical under low.
        low.Set((int)shell.Model.AiLevels.Warning);
        critical.Set((int)shell.Model.AiLevels.Critical);
        pace.Set(settings.AiPaceMarks);
    }

    async void Remove(AiAccount a)
    {
        var note = a.Borrowed ? "Heron stops reading it. The CLI stays signed in." : "Heron forgets this sign-in and its settings.";
        if (await Dialogs.Confirm(shell.Root, $"Remove {a.ProviderName}?", $"{a.Label}: {note}", "Remove account")) shell.Model.RemoveAccount(a.Id);
    }

    async void Rename(AiAccount a)
    {
        if (await Dialogs.Rename(shell.Root, a.Label) is { } label) shell.Model.RenameAccount(a.Id, label);
    }

    sealed class AccountRow : IView<AiAccount>
    {
        readonly TextBlock name = Ui.Semi(), about = Ui.Text("", 11, Theme.Muted).Wrapped();
        readonly Border mark = new() { Width = 20, VerticalAlignment = VerticalAlignment.Center };
        readonly Border face;
        readonly Button pick, again, options;
        readonly MenuFlyoutItem up = new() { Text = "Move Up" }, down = new() { Text = "Move Down" };
        readonly FrameworkElement line = PageParts.Line(1);
        AiAccount? account;
        int place;

        public string Id => account?.Id ?? "";
        public FrameworkElement Element { get; }

        public AccountRow(AccountsPage page)
        {
            MenuFlyoutItem Item(string text, Action<AiAccount> act) { var item = new MenuFlyoutItem { Text = text }; item.Click += (_, _) => { if (account is { } a) act(a); }; return item; }
            up.Click += (_, _) => { if (account is { } a) page.shell.Model.MoveAccount(a.Id, -1); };
            down.Click += (_, _) => { if (account is { } a) page.shell.Model.MoveAccount(a.Id, 1); };
            var menu = new MenuFlyout { Items = { Item("Rename…", page.Rename), up, down, new MenuFlyoutSeparator(), Item("Remove Account…", page.Remove) } };
            options = Ui.Button("Options…", () => { });
            options.Flyout = menu;
            again = Ui.Button("Sign In Again…", () => { if (account is { } a) _ = Dialogs.SignIn(page.shell, a); });
            options.VerticalAlignment = again.VerticalAlignment = VerticalAlignment.Center;
            var words = Ui.Column(1, name, about).Margin(0, 8, 0, 8);
            words.VerticalAlignment = VerticalAlignment.Center;
            pick = Ui.Surface(Ui.Columns("Auto,*", 10, mark, words), new(8, 0, 8, 0), () => { page.selected = page.selected == Id ? null : Id; page.Update(); }, sheet: false).Named("Account");
            pick.BorderThickness = new(0);
            face = new Border { CornerRadius = new(4), Child = Ui.Columns("*,Auto,Auto", 8, pick, again, options), Margin = new(-8, 3, 0, 3) };
            Element = new Grid { Children = { face, line } };
        }

        public void Update(AiAccount next, int index)
        {
            if (account?.Provider != next.Provider)
                mark.Child = Icons.Provider(next.Provider, 18).Quiet();
            (account, place) = (next, index);
            name.Set($"{next.ProviderName}, {next.Label}");
            var how = $"Signed in with {(next.Borrowed ? next.Provider.Tool() : "Heron")}.";
            about.Set($"{how} {next.Problem ?? (next.Refreshing ? "Checking…" : next.Updated ?? "Not read yet")}");
            about.Foreground = next.Problem is null ? Theme.Muted : Theme.Warning;
            again.Visible(next.CanSignInAgain);
            // With many accounts, "Options" alone does not say which one.
            pick.Named($"{name.Text}. {about.Text}");
            options.Named($"Options: {name.Text}");
            again.Named($"Sign in again: {name.Text}");
            line.Visible(index > 0);
        }

        public void Mark(bool chosen, int count)
        {
            face.Background = chosen ? Theme.Selected : Theme.Clear;
            AutomationProperties.SetItemStatus(pick, chosen ? "Selected" : "");
            (up.IsEnabled, down.IsEnabled) = (place > 0, place < count - 1);
        }
    }
}

/// <summary>The next 30 days of one account: when its free resets expire and when its limits refill.</summary>
sealed class StripView : IView<ResetStrip>
{
    readonly IShell shell;
    readonly TextBlock title = Ui.Heading("", 14), available = Ui.Text("", 11, Theme.Muted);
    readonly StackPanel lanes = Ui.Column(4), uses = Ui.Column(4);
    readonly TextBlock dates = Ui.Text("", 13, Theme.Muted).Wrapped(), advice = Ui.Text("", 13).Wrapped(), failure = Ui.Text("", 13, Theme.Warning).Wrapped();
    ResetStrip? strip;
    string? drawnLanes, drawnDates, drawnUses;
    bool claiming;

    public FrameworkElement Element { get; }

    public StripView(IShell shell)
    {
        this.shell = shell;
        AutomationProperties.SetLiveSetting(failure, AutomationLiveSetting.Assertive);
        dates.LineHeight = 21;
        Element = PageParts.Group(title, Ui.Sheet(Ui.Column(9, lanes, dates, advice, uses, failure), 14, 14), available);
    }

    public void Update(ResetStrip next, int index)
    {
        if (strip?.AccountId != next.AccountId) failure.Show(null);
        strip = next;
        Draw();
    }

    void Draw()
    {
        if (strip is null) return;
        title.Set($"{strip.Account} Limit Resets");
        available.Set($"{strip.Available} available, next 30 days");
        advice.Show(strip.Advice);

        // A place on the line moves all the time: a thousandth of 30 days is less than an hour and about a pixel.
        static string Marks(IEnumerable<ResetMark> marks) => string.Join('|', marks.Select(m => $"{m.Position:0.000} {m.Hollow} {m.Tooltip}"));
        var now = string.Join('\n', strip.Lanes.Select(l => $"{l.Title} {l.Out?.From:0.000} {l.Out?.To:0.000} {Marks(l.Refills)}")
            .Prepend($"{strip.AccountId} {strip.MoreAfter} {Marks(strip.Free)}"));
        if (now != drawnLanes)
        {
            drawnLanes = now;
            lanes.Children.Clear();
            lanes.Children.Add(new LaneView("Free resets", strip.Free, null, free: true, strip.MoreAfter).Element);
            foreach (var lane in strip.Lanes) lanes.Children.Add(new LaneView(lane.Title, lane.Refills, lane.Out, free: false, more: false).Element);
        }

        now = string.Join('|', strip.Dates.Select(d => $"{d.Key} {d.Value} {d.Level}"));
        if (now != drawnDates)
        {
            drawnDates = now;
            dates.Inlines.Clear();
            foreach (var (date, i) in strip.Dates.Select((d, i) => (d, i)))
            {
                // Spaces that do not break keep a date and its name in one line where there is room for them.
                dates.Inlines.Add(Ui.Run($"{(i > 0 ? "     " : "")}{date.Key} ", Theme.Muted));
                dates.Inlines.Add(Ui.Run(date.Value.Replace(' ', '\u00A0'), Theme.Value(date.Level, Theme.Ink), strong: true));
            }
        }
        dates.Visible(strip.Dates.Count > 0);

        var usable = strip.Uses.Where(u => u.Usable).ToList();
        now = $"{strip.AccountId} {claiming} {string.Join('|', usable)}";
        if (now != drawnUses)
        {
            drawnUses = now;
            uses.Children.Clear();
            foreach (var use in usable)
            {
                var button = Ui.Button("Use…", () => Use(strip.AccountId, use)).Named($"Use {use.Title}");
                button.IsEnabled = !claiming;
                var text = Ui.Text(string.Join(" · ", new[] { use.Title, use.Count > 1 ? $"{use.Count} available" : null, use.Expires }.Where(s => s is not null)), 13);
                uses.Children.Add(Ui.Columns("*,Auto", 10, text, button));
            }
        }
        uses.Visible(usable.Count > 0);
    }

    /// <summary>A reset that is spent does not come back, so Heron asks first. While one is on its way no other can start.</summary>
    async void Use(string accountId, ResetUse use)
    {
        if (claiming || !await Dialogs.Confirm(shell.Root, $"{use.Title}: use it now?", use.Confirmation, "Use reset")) return;
        claiming = true;
        failure.Show(null);
        Draw();
        try
        {
            var reason = await shell.Model.UseReset(accountId, use.GrantId);
            if (strip?.AccountId == accountId) failure.Show(reason);
        }
        finally
        {
            claiming = false;
            Draw();
        }
    }
}

/// <summary>One line of the strip: its name, the line of 30 days and the marks on it.</summary>
sealed class LaneView
{
    const double High = 24, End = 24;
    readonly Canvas canvas = new() { Height = High };
    readonly List<(FrameworkElement Element, double Position)> marks = [];
    readonly Border? outOf;
    readonly (double From, double To) outAt;
    readonly FrameworkElement rail;
    readonly FrameworkElement? chevron;

    public Grid Element { get; }

    public LaneView(string title, IReadOnlyList<ResetMark> list, (double From, double To)? running, bool free, bool more)
    {
        rail = new Border { Height = free ? 1 : 6, CornerRadius = new(free ? 0 : 3), Background = free ? Theme.Rule : Theme.Track };
        Canvas.SetTop(rail, (High - rail.Height) / 2);
        canvas.Children.Add(rail);
        if (running is { } r)
        {
            outAt = r;
            outOf = new Border { Height = 6, Background = Theme.Warning };
            Canvas.SetTop(outOf, (High - 6) / 2);
            canvas.Children.Add(outOf);
        }
        for (var i = 0; i < list.Count; i++)
        {
            // The part that reacts to the pointer is larger than the mark.
            var target = new Grid { Width = High, Height = High, Background = Theme.Clear, Children = { free ? Diamond(list[i].Hollow) : Dot(first: i == 0) } };
            ToolTipService.SetToolTip(target, list[i].Tooltip);
            canvas.Children.Add(target);
            marks.Add((target, list[i].Position));
        }
        if (more)
        {
            chevron = Icons.Icon(Icons.ChevronRight, 14, Theme.Muted);
            Canvas.SetTop(chevron, (High - 14) / 2);
            canvas.Children.Add(chevron);
        }
        canvas.SizeChanged += (_, _) => Place();
        // A screen reader reads the marks with the name of the line.
        var name = Ui.Text(title, 12, Theme.Muted).Named(list.Count > 0 ? $"{title}: {string.Join(", ", list.Select(m => m.Tooltip.Replace('\n', ',')))}" : title);
        Element = Ui.Columns("90,*", 14, name, canvas);
    }

    static Rectangle Diamond(bool hollow) => new()
    {
        Width = 10, Height = 10, Fill = hollow ? Theme.Sheet : Theme.Mark(Section.Ai), Stroke = Theme.Colour(Section.Ai), StrokeThickness = 2,
        RenderTransform = new RotateTransform { Angle = 45, CenterX = 5, CenterY = 5 },
        HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
    };

    static Ellipse Dot(bool first) => new()
    {
        Width = first ? 11 : 8, Height = first ? 11 : 8, Fill = first ? Theme.Ink : Theme.Muted,
        HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
    };

    void Place()
    {
        var width = Math.Max(0, canvas.ActualWidth - End);
        rail.Width = width;
        foreach (var (element, position) in marks) Canvas.SetLeft(element, position * width - High / 2);
        if (outOf is not null)
        {
            Canvas.SetLeft(outOf, outAt.From * width);
            outOf.Width = Math.Max(0, (outAt.To - outAt.From) * width);
        }
        if (chevron is not null) Canvas.SetLeft(chevron, width + 9);
    }
}
