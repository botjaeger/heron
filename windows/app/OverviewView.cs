using Heron.Core;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Heron.App;

/// <summary>The content of the overview: the header, a card for each section, the buttons.</summary>
sealed class OverviewView
{
    public const double Width = 380;

    readonly IHeronModel model;
    readonly Action<Section> pick, open;
    readonly TextBlock pc = Ui.Text("", 12, Theme.Muted), status = Ui.Semi("", 12, Theme.PillInk);
    readonly Border pill;
    readonly StackPanel cards = Ui.Column(8);
    readonly List<CardView> views = [];
    Section? chosen;

    public StackPanel Element { get; }

    /// <param name="pick">The user chose a card.</param>
    /// <param name="open">The user wants to go on into its details.</param>
    public OverviewView(IHeronModel model, string version, Action<Section> pick, Action<Section> open, Action taskManager, Action openHeron, Action quit)
    {
        (this.model, this.pick, this.open) = (model, pick, open);
        pill = new Border
        {
            Background = Theme.PillFill,
            CornerRadius = new(12),
            Padding = new(10, 4, 10, 4),
            VerticalAlignment = VerticalAlignment.Center,
            Child = status,
        };
        var name = Ui.Row(6, Ui.Display("Heron", 17), Ui.Semi(version, 12, Theme.Muted));
        var header = Ui.Columns("Auto,*,Auto", 11, Icons.Mark(36).Quiet(), Ui.Column(1, name, pc), pill).Margin(2, 2, 2, 4);
        ((FrameworkElement)header.Children[1]).VerticalAlignment = VerticalAlignment.Center;
        var buttons = Ui.Columns("Auto,*,Auto,Auto", 8, Ui.Button("Task Manager", taskManager), new Grid(),
            Ui.Button("Open Heron", openHeron), Ui.Button("Quit", quit)).Margin(0, 2, 0, 0);
        Element = Ui.Column(8, header, cards, buttons);
        Element.Width = Width;
        Element.Padding = new(12);
    }

    public void Update()
    {
        var overview = model.Overview;
        pc.Set(overview.Uptime is { } uptime ? $"{overview.PcName} · {uptime}" : overview.PcName);
        status.Set(overview.Status);
        pill.Visible(overview.Status.Length > 0);
        Theme.SetPill(overview.StatusLevel);
        // A card that went away or changed its place takes its choice with it.
        cards.Sync(views, overview.Cards, () => new CardView(pick, open));
        Choose(chosen is { } section && overview.Cards.Any(c => c.Section == section) ? section : null);
    }

    /// <summary>Draws the ring round the card whose details are open.</summary>
    public void Choose(Section? section)
    {
        chosen = section;
        foreach (var view in views) view.Chosen = view.Section == section;
    }

    /// <summary>The chosen card, or the first one: it has the focus when the overview opens.</summary>
    public Section? Current => chosen ?? (views.Count > 0 ? views[0].Section : null);

    /// <summary>The card above or below the chosen one gets the focus; that chooses it.</summary>
    public void Move(int step)
    {
        if (views.Count == 0) return;
        var now = views.FindIndex(v => v.Section == chosen);
        var next = now < 0 ? (step > 0 ? 0 : views.Count - 1) : Math.Clamp(now + step, 0, views.Count - 1);
        Focus(views[next], FocusState.Keyboard);
    }

    /// <summary>Puts the keyboard on the chosen card, or on the first with no ring.</summary>
    public void Focus()
    {
        if (views.Find(v => v.Section == chosen) is { } view) Focus(view, FocusState.Keyboard);
        else if (views.Count > 0) Focus(views[0], FocusState.Programmatic);
    }

    static void Focus(CardView view, FocusState how)
    {
        view.Element.Focus(how);
        view.Element.StartBringIntoView();
    }

    /// <summary>The top of a card inside the window, in units of the design.</summary>
    public double TopOf(Section section, UIElement root) =>
        views.Find(v => v.Section == section) is { } view ? view.Element.TransformToVisual(root).TransformPoint(default).Y : 0;
}

/// <summary>One card of the overview.</summary>
sealed class CardView : IView<Card>
{
    readonly Button button;
    readonly Border tile = new();
    readonly TextBlock title = Ui.Semi("", 14);
    readonly FigureView figure = new();
    readonly BarsView bars = new();
    readonly Bar bar = new(8);
    readonly StackPanel limits = Ui.Column(7);
    readonly List<LimitView> limitViews = [];
    readonly TextBlock left = Ui.Text("", 12.5, Theme.Muted), right = Ui.Text("", 12.5, Theme.Muted);
    readonly Grid foot;
    readonly Border ring;
    readonly DispatcherTimer rest = new() { Interval = TimeSpan.FromMilliseconds(120) };

    public Section Section { get; private set; } = (Section)(-1);
    public Button Element => button;
    FrameworkElement IView<Card>.Element => button;

    public CardView(Action<Section> pick, Action<Section> open)
    {
        foot = Ui.Columns("*,Auto", 10, left, right);
        var body = Ui.Column(7, Ui.Columns("Auto,*,Auto", 10, tile, title, figure.Element), bars.Element, bar.Element, limits, foot)
            .Margin(12, 10, 28, 10);
        var chevron = Icons.Icon(Icons.ChevronRight, 14, Theme.Muted).Right().Margin(0, 0, 9, 0);
        ring = new Border { BorderBrush = Theme.NavyText, BorderThickness = new(2), CornerRadius = new(4), IsHitTestVisible = false, Opacity = 0 };
        var all = new Grid();
        all.Children.Add(body);
        all.Children.Add(chevron);
        all.Children.Add(ring);
        button = Ui.Surface(all, new(0), () => open(Section), sheet: true);
        // The ring shows the focus too.
        button.UseSystemFocusVisuals = false;
        button.GotFocus += (_, _) => { if (button.FocusState == FocusState.Keyboard) pick(Section); };
        // To rest on a card chooses it; to cross it on the way to another does not.
        button.PointerEntered += (_, e) => { if (e.Pointer.PointerDeviceType == PointerDeviceType.Mouse) rest.Start(); };
        button.PointerExited += (_, _) => rest.Stop();
        button.Unloaded += (_, _) => rest.Stop();
        rest.Tick += (_, _) => { rest.Stop(); pick(Section); };
    }

    public bool Chosen { set => ring.Opacity = value ? 1 : 0; }

    public void Update(Card card, int index)
    {
        var colour = Theme.Colour(card.Section);
        if (Section != card.Section)
        {
            Section = card.Section;
            tile.Child = Icons.Tile(card.Section).Quiet();
            title.Foreground = colour;
        }
        title.Set(card.Title);
        figure.Update(card.Figure, Theme.Value(card.Level, Theme.Ink));
        var fill = Theme.Value(card.Level, colour);
        bars.Update(card.Bars, fill);
        bar.Element.Visible(card.Fraction is not null);
        if (card.Fraction is { } fraction) bar.Set(fraction, fill);
        limits.Visible(card.Limits.Count > 0);
        limits.Sync(limitViews, card.Limits, () => new LimitView());
        left.Set(card.FootLeft);
        right.Set(card.FootRight);
        foot.Visible(card.FootLeft is not null || card.FootRight is not null);
        string?[] said = [card.Title, card.Figure is { } f ? f.Value + f.Unit : null, .. card.Limits.Select(l => $"{l.Title} {l.Left} {l.Note}"), card.FootLeft, card.FootRight];
        AutomationProperties.SetName(button, string.Join(", ", said.Where(s => !string.IsNullOrEmpty(s))));
    }

    sealed class LimitView : IView<LimitRow>
    {
        readonly TextBlock title = Ui.Text("", 12.5), left = Ui.Semi("", 12.5).Right(), note = Ui.Text("", 12.5, Theme.Muted).Right();
        readonly Bar bar = new(8);
        public FrameworkElement Element { get; }
        public LimitView() => Element = Ui.Columns("84,*,62,70", 8, title, bar.Element, left, note);

        public void Update(LimitRow row, int index)
        {
            title.Set(row.Title);
            left.Set(row.Left);
            note.Set(row.Note);
            left.Foreground = Theme.Value(row.Level, Theme.Ink);
            bar.Set(row.LeftFraction, Theme.Value(row.Level, Theme.Colour(Section.Ai)));
        }
    }
}

/// <summary>The details of one section, beside the overview.</summary>
sealed class PanelView
{
    public const double Width = 320;
    public static readonly TimeSpan Span = TimeSpan.FromMinutes(10);

    readonly IHeronModel model;
    readonly Border tile = new();
    readonly TextBlock title = Ui.Display("", 16), subtitle = Ui.Text("", 12, Theme.Muted);
    readonly TextBlock hero = Ui.Display("", 32), heroNote = Ui.Text("", 13, Theme.Muted);
    readonly ChartView chart;
    readonly StackPanel rows = Ui.Column(0);
    readonly List<KeyValueView> rowViews = [];
    readonly TextBlock advice = Ui.Text().Wrapped();
    readonly Border adviceSheet, processSheet, ringSheet;
    readonly TextBlock ringNote = Ui.Text("", 12, Theme.Muted);
    readonly Grid rings = new Grid { ColumnSpacing = 8, RowSpacing = 8 }.Quiet();
    readonly List<RingView> ringViews = [];
    readonly StackPanel processes = Ui.Column(0);
    readonly List<ProcessView> processViews = [];
    readonly Button openButton;
    Section? section;

    public StackPanel Element { get; }

    public PanelView(IHeronModel model, bool twelveHour, Action<Section> openPage)
    {
        this.model = model;
        chart = new ChartView(52, scale: false, twelveHour);
        var header = Ui.Columns("Auto,*", 10, tile, Ui.Column(0, title, subtitle)).Margin(2, 2, 2, 2);
        heroNote.VerticalAlignment = VerticalAlignment.Bottom;
        heroNote.Margin(0, 0, 0, 5);
        var main = Ui.Sheet(Ui.Column(8, Ui.Columns("Auto,*", 8, hero, heroNote), chart.Element, rows), 14, 14);
        adviceSheet = Ui.Sheet(advice, 14, 12);
        ringSheet = Ui.Sheet(Ui.Column(10, Ui.Columns("*,Auto", 8, Ui.Label("Logical processors"), ringNote), rings), 14, 12);
        processSheet = Ui.Sheet(Ui.Column(2, Ui.Label("Top processes"), processes), 14, 12);
        openButton = Ui.Link("Open in Heron", () => { if (section is { } s) openPage(s); }).Left();
        Element = Ui.Column(10, header, main, ringSheet, adviceSheet, processSheet, openButton);
        Element.Width = Width;
        Element.Padding = new(12);
    }

    /// <summary>Puts the keyboard into the panel.</summary>
    public void Focus() => openButton.Focus(FocusState.Keyboard);

    /// <summary>False when this PC no longer gives the reading.</summary>
    public bool Update(Section wanted)
    {
        if (model.Detail(wanted, Span) is not { } detail) return false;
        var colour = Theme.Colour(wanted);
        if (section != wanted)
        {
            section = wanted;
            tile.Child = Icons.Tile(wanted).Quiet();
        }
        title.Set(detail.Title);
        subtitle.Show(detail.Subtitle);
        hero.Show(detail.Hero is { } figure ? figure.Value + figure.Unit : null);
        hero.Foreground = Theme.Value(detail.Level, colour);
        heroNote.Show(detail.HeroNote);
        chart.Update(detail.Chart, detail.Title, colour);
        rows.Sync(rowViews, detail.Rows, () => new KeyValueView());
        var said = wanted == Section.Ai ? model.Ai.Strips.FirstOrDefault(s => s.Advice is not null)?.Advice : null;
        advice.Set(said);
        adviceSheet.Visible(said is not null);
        var processors = detail.Processors;
        ringSheet.Visible(processors.Count > 0);
        ringNote.Set($"{processors.Count} total");
        AutomationProperties.SetName(ringNote, string.Join(", ", processors.Select(p => $"{p.Name} {p.Value}")));
        var perRow = ChartMath.RingsPerRow(processors.Count);
        while (rings.ColumnDefinitions.Count > perRow) rings.ColumnDefinitions.RemoveAt(perRow);
        while (rings.ColumnDefinitions.Count < perRow) rings.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        while (rings.RowDefinitions.Count * perRow < processors.Count) rings.RowDefinitions.Add(new() { Height = GridLength.Auto });
        rings.Sync(ringViews, processors, () => new RingView());
        for (var i = 0; i < ringViews.Count; i++) ringViews[i].Element.At(column: i % perRow, row: i / perRow);
        processSheet.Visible(detail.Processes.Count > 0);
        processes.Sync(processViews, detail.Processes, () => new ProcessView());
        foreach (var view in processViews) view.Colour(colour);
        return true;
    }

    /// <summary>One logical processor: a ring that is filled to its load.</summary>
    sealed class RingView : IView<ProcessorView>
    {
        // Eight of them and their gaps fit in the width of the panel.
        const double Size = 26, Thickness = 4;
        readonly Microsoft.UI.Xaml.Shapes.Path arc = new()
        {
            Stroke = Theme.Colour(Section.Cpu), StrokeThickness = Thickness, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
        };
        double shown = -1;
        public FrameworkElement Element { get; }

        public RingView() => Element = new Grid
        {
            Width = Size, Height = Size, HorizontalAlignment = HorizontalAlignment.Center,
            Children = { new Microsoft.UI.Xaml.Shapes.Ellipse { Stroke = Theme.Track, StrokeThickness = Thickness }, arc },
        };

        public void Update(ProcessorView item, int index)
        {
            // Half a percent is less than a pixel of the ring.
            var fraction = Math.Round(item.Fraction, 2);
            if (fraction == shown) return;
            shown = fraction;
            arc.Visible(fraction > 0);
            const double radius = (Size - Thickness) / 2;
            var (x, y, large) = ChartMath.Arc(fraction, Size / 2, radius);
            var segment = new ArcSegment { Point = new(x, y), Size = new(radius, radius), IsLargeArc = large, SweepDirection = SweepDirection.Clockwise };
            arc.Data = new PathGeometry { Figures = { new PathFigure { StartPoint = new(Size / 2, Thickness / 2), IsFilled = false, Segments = { segment } } } };
        }
    }

    sealed class ProcessView : IView<ProcessRow>
    {
        readonly TextBlock name = Ui.Text(), value = Ui.Semi("", 13, Theme.Muted);
        readonly Bar bar = new(3);
        double fraction;
        public FrameworkElement Element { get; }
        public ProcessView() => Element = Ui.Column(4, Ui.Columns("*,Auto", 10, name, value), bar.Element).Margin(0, 6, 0, 2);

        public void Update(ProcessRow row, int index)
        {
            name.Set(row.Name);
            value.Set(row.Value);
            fraction = row.Fraction;
        }

        public void Colour(Brush brush) => bar.Set(fraction, brush);
    }
}
