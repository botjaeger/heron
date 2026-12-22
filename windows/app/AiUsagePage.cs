using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace Heron.App;

/// <summary>The limit resets of one account at a time, and every account with its limits. With 100 accounts the cards
/// stay and only the texts that changed are set.</summary>
sealed class AiUsagePage : IPage
{
    const int CardsInRow = 2;

    readonly IShell shell;
    readonly StripView strip;
    readonly Button refresh;
    readonly Border none;
    readonly Grid accounts = new() { ColumnSpacing = 16, RowSpacing = 16 };
    readonly List<AccountView> accountViews = [];

    public FrameworkElement Element { get; }

    public AiUsagePage(IShell shell)
    {
        this.shell = shell;
        strip = new StripView(shell);
        refresh = Ui.Button("Refresh", shell.Model.RefreshAi);
        void Add() => _ = Dialogs.SignIn(shell, null);
        none = Ui.Sheet(Ui.Column(10, Ui.Heading("No accounts yet", 19),
            Ui.Text("Add your Claude, ChatGPT or OpenCode account to see how much of each limit is left and when it resets.", 14).Wrapped(),
            Ui.Button("Add account…", Add, primary: true).Left()), 20, 16);
        for (var i = 0; i < CardsInRow; i++) accounts.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        Element = PageParts.Page(PageParts.Head(Ui.Label("Accounts"), "AI usage", refresh, Ui.Button("Add account…", Add)), strip.Element, none, accounts);
    }

    public void Update()
    {
        var page = shell.Model.Ai;
        strip.Update(page.Strips);
        none.Visible(page.Accounts.Count == 0);
        refresh.Visible(page.Accounts.Count > 0);
        refresh.IsEnabled = !page.Accounts.Any(a => a.Refreshing);
        while (accounts.RowDefinitions.Count < (page.Accounts.Count + CardsInRow - 1) / CardsInRow) accounts.RowDefinitions.Add(new() { Height = GridLength.Auto });
        accounts.Sync(accountViews, page.Accounts, () => new AccountView(shell));
    }

    sealed class AccountView : IView<AiAccount>
    {
        readonly TextBlock name = Ui.Heading("", 19), about = Ui.Text("", 12.5, Theme.Muted), problem = Ui.Text("", 13, Theme.Warning).Wrapped();
        readonly Button rename, remove, again;
        readonly StackPanel limits = Ui.Column(11);
        readonly List<LimitView> limitViews = [];
        AiAccount? account;

        public FrameworkElement Element { get; }

        public AccountView(IShell shell)
        {
            rename = Ui.Link("Rename…", async () =>
            {
                if (account is { } a && await Dialogs.Rename(shell.Root, a.Label) is { } label) shell.Model.RenameAccount(a.Id, label);
            });
            remove = Ui.Link("Remove…", async () =>
            {
                if (account is not { } a) return;
                var note = a.Borrowed ? "Heron stops reading it. The CLI stays signed in." : "Heron forgets this sign-in and its settings.";
                if (await Dialogs.Confirm(shell.Root, $"Remove {a.ProviderName}?", $"{a.Label}: {note}", "Remove account")) shell.Model.RemoveAccount(a.Id);
            }, Theme.Warning);
            again = Ui.Button("Sign in again…", () => { if (account is { } a) _ = Dialogs.SignIn(shell, a); }).Left();
            var actions = Ui.Row(10, rename, remove);
            actions.VerticalAlignment = VerticalAlignment.Center;
            Element = Ui.Sheet(Ui.Column(11, Ui.Columns("*,Auto", 10, Ui.Column(1, name, about), actions), problem, again, limits), 20, 16);
        }

        public void Update(AiAccount next, int index)
        {
            if (account?.Label != next.Label || account.ProviderName != next.ProviderName)
            {
                // With many accounts, "Remove" alone does not say which one.
                rename.Named($"Rename {next.ProviderName}, {next.Label}");
                remove.Named($"Remove {next.ProviderName}, {next.Label}");
                again.Named($"Sign in again: {next.ProviderName}, {next.Label}");
            }
            account = next;
            Element.At(column: index % CardsInRow, row: index / CardsInRow);
            name.Set(next.ProviderName);
            about.Set(string.Join(" · ", new[] { next.Label, next.Plan, next.Refreshing ? "Refreshing…" : next.Updated }.Where(s => !string.IsNullOrEmpty(s))));
            problem.Show(next.Problem);
            again.Visible(next.CanSignInAgain);
            limits.Visible(next.Limits.Count > 0);
            limits.Sync(limitViews, next.Limits, () => new LimitView());
        }
    }

    sealed class LimitView : IView<AiLimit>
    {
        readonly TextBlock title = Ui.Text("", 14), value = Ui.Bold("", 14), note = Ui.Text("", 12.5, Theme.Muted);
        readonly Bar bar = new(10);
        public FrameworkElement Element { get; }
        public LimitView() => Element = Ui.Column(5, Ui.Columns("*,Auto", 10, title, value), bar.Element, note);

        public void Update(AiLimit limit, int index)
        {
            title.Set(limit.Title);
            value.Set(limit.Value);
            value.Foreground = Theme.Value(limit.Level, Theme.Ink);
            bar.Element.Visible(limit.LeftFraction is not null);
            if (limit.LeftFraction is { } left) bar.Set(left, Theme.Value(limit.Level, Theme.Colour(Section.Ai)));
            note.Show(limit.Note);
        }
    }
}

/// <summary>The next 30 days of one account: when its free resets expire and when its limits refill.</summary>
sealed class StripView
{
    readonly IShell shell;
    readonly TextBlock account = Ui.Text("", 13, Theme.Muted);
    readonly ComboBox choice = new ComboBox { MinWidth = 200, Visibility = Visibility.Collapsed }.Named("Account of the limit resets");
    readonly StackPanel lanes = Ui.Column(4), uses = Ui.Column(4);
    readonly TextBlock dates = Ui.Text("", 13, Theme.Muted).Wrapped(), advice = Ui.Text("", 14).Wrapped(), failure = Ui.Text("", 13, Theme.Warning).Wrapped();
    readonly Border sheet;
    IReadOnlyList<ResetStrip> strips = [];
    string? chosen, drawnLanes, drawnDates, drawnUses;
    bool setting, claiming;

    public FrameworkElement Element => sheet;

    public StripView(IShell shell)
    {
        this.shell = shell;
        AutomationProperties.SetLiveSetting(failure, AutomationLiveSetting.Assertive);
        choice.SelectionChanged += (_, _) =>
        {
            if (setting || choice.SelectedIndex < 0 || choice.SelectedIndex >= strips.Count) return;
            chosen = strips[choice.SelectedIndex].AccountId;
            failure.Show(null);
            Draw();
        };
        var right = Ui.Row(10, account, choice);
        right.VerticalAlignment = VerticalAlignment.Center;
        dates.LineHeight = 21;
        sheet = Ui.Sheet(Ui.Column(9, Ui.Columns("*,Auto", 10, Ui.Heading("Limit resets · next 30 days", 18), right), lanes, dates, advice, uses, failure), 20, 16);
    }

    public void Update(IReadOnlyList<ResetStrip> next)
    {
        var names = next.Select(s => s.Account).ToList();
        var same = names.SequenceEqual(choice.Items.Cast<string>());
        strips = next;
        sheet.Visible(next.Count > 0);
        if (next.Count == 0) return;
        if (next.All(s => s.AccountId != chosen)) { chosen = next[0].AccountId; failure.Show(null); }
        setting = true;
        if (!same)
        {
            choice.Items.Clear();
            foreach (var name in names) choice.Items.Add(name);
        }
        var index = next.ToList().FindIndex(s => s.AccountId == chosen);
        if (choice.SelectedIndex != index) choice.SelectedIndex = index;
        setting = false;
        choice.Visible(next.Count > 1);
        Draw();
    }

    void Draw()
    {
        if (strips.FirstOrDefault(s => s.AccountId == chosen) is not { } strip) return;
        account.Set(strips.Count > 1 ? $"{strip.Available} available" : $"{strip.Account} · {strip.Available} available");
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
            if (chosen == accountId) failure.Show(reason);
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
        Width = 10, Height = 10, Fill = hollow ? Theme.Sheet : Theme.Colour(Section.Ai), Stroke = Theme.Colour(Section.Ai), StrokeThickness = 2,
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
