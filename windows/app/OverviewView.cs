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
    readonly TextBlock pc = Ui.Text("", 12, Theme.Muted), status = Ui.Semi("", 11, Theme.PillInk), more = Ui.Semi("", 11, Theme.PillInk);
    readonly Border pill, moreFrame, updateStrip;
    readonly TextBlock updateTitle = Ui.Semi(), updateLine = Ui.Text("", 11, Theme.Muted);
    readonly StackPanel cards = Ui.Column(8);
    readonly List<CardView> views = [];
    Section? chosen;

    public StackPanel Element { get; }

    /// <param name="pick">The user chose a card.</param>
    /// <param name="open">The user wants to go on into its details.</param>
    public OverviewView(IHeronModel model, Action<Section> pick, Action<Section> open, Action taskManager, Action openHeron, Action quit, Action update)
    {
        (this.model, this.pick, this.open) = (model, pick, open);
        moreFrame = new Border { BorderBrush = Theme.PillInk, BorderThickness = new(1), CornerRadius = new(8), Padding = new(5, 0, 5, 0), Child = more };
        var dot = new Microsoft.UI.Xaml.Shapes.Ellipse { Width = 7, Height = 7, Fill = Theme.PillInk, VerticalAlignment = VerticalAlignment.Center };
        pill = new Border
        {
            Background = Theme.PillFill, CornerRadius = new(10), Height = 20, Padding = new(9, 0, 9, 0), VerticalAlignment = VerticalAlignment.Center,
            Child = Ui.Row(6, dot, status, moreFrame),
        };
        moreFrame.VerticalAlignment = VerticalAlignment.Center;
        var name = Ui.Columns("*,Auto", 8, Ui.Display("Heron", 18), pill);
        var header = Ui.Columns("Auto,*", 11, Icons.Mark(36).Quiet(), Ui.Column(1, name, pc)).Margin(2, 2, 2, 4);
        ((FrameworkElement)header.Children[1]).VerticalAlignment = VerticalAlignment.Center;
        var buttons = Ui.Columns("Auto,Auto,*,Auto", 8, Ui.Button("Open Heron", openHeron), Ui.Button("Task Manager", taskManager), new Grid(),
            Ui.Button("Quit", quit)).Margin(0, 2, 0, 0);
        // A new version that waits for the user.
        var words = Ui.Column(1, updateTitle, updateLine);
        words.VerticalAlignment = VerticalAlignment.Center;
        var show = Ui.Button("Update…", update, primary: true);
        show.VerticalAlignment = VerticalAlignment.Center;
        updateStrip = Ui.Sheet(Ui.Columns("Auto,*,Auto", 10, Icons.Mark(28).Quiet(), words, show), 12, 9);
        updateStrip.Visible(false);
        Element = Ui.Column(8, header, updateStrip, cards, buttons);
        Element.Width = Width;
        Element.Padding = new(12);
    }

    public void Update()
    {
        var overview = model.Overview;
        pc.Set(overview.Uptime is { } uptime ? $"{overview.PcName} · {uptime}" : overview.PcName);
        status.Set(overview.Status);
        more.Set($"+{overview.More}");
        moreFrame.Visible(overview.More > 0);
        AutomationProperties.SetName(status, overview.More > 0 ? $"{overview.Status}, and {overview.More} more" : overview.Status);
        pill.Visible(overview.Status.Length > 0);
        Theme.SetPill(overview.StatusLevel);
        var update = model.Update;
        updateStrip.Visible(update.Waiting);
        updateTitle.Set(update.Step == UpdateStep.Ready ? $"Heron {update.Version} is ready" : $"Heron {update.Version} is available");
        updateLine.Set(update.Step switch
        {
            UpdateStep.Downloading or UpdateStep.Preparing => "Downloading…",
            UpdateStep.Ready => "Installs when you quit Heron",
            UpdateStep.Failed => "Could not be installed",
            _ => $"You have {model.Version}",
        });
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
    readonly Border tile = new() { VerticalAlignment = VerticalAlignment.Center };
    readonly TextBlock title = Ui.Semi("", 14), about = Ui.Text("", 11, Theme.Muted);
    readonly TextBlock big = Ui.Display("", 20), second = Ui.Semi().Right(), pillText = Ui.Semi("", 11, Theme.AiPillInk);
    readonly FigureView figure = new();
    readonly Border pill, frame;
    readonly Curve spark = new(1.5, 2);
    readonly LoadBars bars = new();
    readonly Bar bar = new(8);
    readonly StackPanel limits = Ui.Column(7), legend = Ui.Row(12);
    readonly List<PartView> partViews = [];
    readonly List<LimitView> limitViews = [];
    readonly StackPanel drives = Ui.Column(7);
    readonly List<DriveView> driveViews = [];
    readonly TextBlock foot = Ui.Text("", 12, Theme.Muted);
    readonly Border ring;
    readonly DispatcherTimer rest = new() { Interval = TimeSpan.FromMilliseconds(120) };

    public Section Section { get; private set; } = (Section)(-1);
    public Button Element => button;
    FrameworkElement IView<Card>.Element => button;

    public CardView(Action<Section> pick, Action<Section> open)
    {
        spark.Element.Height = 24;
        pill = new Border { Background = Theme.AiPillFill, CornerRadius = new(10), Height = 20, Padding = new(9, 0, 9, 0), Child = pillText, VerticalAlignment = VerticalAlignment.Center };
        var names = Ui.Column(0, title, about);
        names.VerticalAlignment = VerticalAlignment.Center;
        var values = Ui.Column(0, big.Right(), figure.Element, second);
        figure.Element.Right();
        values.VerticalAlignment = VerticalAlignment.Center;
        var body = Ui.Column(7, Ui.Columns("Auto,*,Auto,Auto,Auto", 10, tile, names, spark.Element, pill, values), bars.Element, bar.Element, legend, limits, drives, foot)
            .Margin(12, 10, 28, 10);
        var chevron = Icons.Icon(Icons.ChevronRight, 14, Theme.Muted).Right().Margin(0, 0, 9, 0);
        ring = new Border { BorderBrush = Theme.NavyText, BorderThickness = new(2), CornerRadius = new(4), IsHitTestVisible = false, Opacity = 0 };
        // A card that needs a look has a red edge.
        frame = new Border { BorderBrush = Theme.Warning, BorderThickness = new(1), CornerRadius = new(4), IsHitTestVisible = false };
        var all = new Grid();
        all.Children.Add(body);
        all.Children.Add(chevron);
        all.Children.Add(frame);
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
        if (Section != card.Section)
        {
            Section = card.Section;
            tile.Child = Icons.Tile(card.Section, 28).Quiet();
            // Only some cards have coloured parts, and a view keeps its look.
            legend.Children.Clear();
            partViews.Clear();
        }
        var ink = Theme.Value(card.Level, Theme.Ink);
        var fill = Theme.Value(card.Level, Theme.Mark(card.Section));
        title.Set(card.Title);
        about.Show(card.Note);
        // One number is large. Two of them, or one with words, are smaller.
        var plain = card.Second is null && card.Figure is { } only && !only.Unit.Contains(' ') && !only.Unit.Contains("of");
        big.Show(plain ? card.Figure!.Value + card.Figure.Unit : null);
        big.Foreground = ink;
        figure.Update(plain ? null : card.Figure, ink, card.Second is null ? 16 : 13);
        second.Show(card.Second);
        frame.Visible(card.Level == Level.Warning && card.Section != Section.Ai);
        spark.Element.Visible(card.Spark is not null);
        // Narrow, so that the name of the part has room.
        spark.Element.Width = 64;
        if (card.Spark is { } history) spark.Update(history.Series[0].Points, history.Max, fill);
        pill.Visible(card.Pill is not null);
        pillText.Set(card.Pill);
        if (card.Section == Section.Ai) Theme.SetAiPill(card.PillLevel);
        bars.Update(card.Bars, Theme.Mark(card.Section));
        bar.Element.Visible(card.Fraction is not null);
        if (card.Fraction is { } fraction) bar.Set(fraction, fill);
        legend.Visible(card.Parts.Count > 0);
        // Only the CPU has its parts as colours in the bars.
        legend.Sync(partViews, card.Parts, () => new PartView(card.Bars.Count > 0));
        limits.Visible(card.Limits.Count > 0);
        limits.Sync(limitViews, card.Limits, () => new LimitView());
        drives.Visible(card.Drives.Count > 0);
        drives.Sync(driveViews, card.Drives, () => new DriveView(inPanel: false));
        foot.Show(card.Foot);
        string?[] said = [card.Title, card.Figure is { } f ? f.Value + f.Unit : null, card.Second, card.Note, card.Pill, .. card.Parts.Select(p => $"{p.Key} {p.Value}"),
            .. card.Limits.Select(l => $"{l.Title} {l.Value} {l.Note}"),
            .. card.Drives.Select(d => $"{d.Name} {d.Free} free{(d.Level == Level.Warning ? ", nearly full" : "")}"), card.Foot];
        AutomationProperties.SetName(button, string.Join(", ", said.Where(s => !string.IsNullOrEmpty(s))));
    }

    /// <summary>"User 30%", with the colour it has in the bars.</summary>
    sealed class PartView : IView<Row>
    {
        readonly Border sample = new() { Width = 8, Height = 8, CornerRadius = new(2), VerticalAlignment = VerticalAlignment.Center };
        readonly TextBlock key = Ui.Text("", 11, Theme.Muted), value = Ui.Semi("", 11);
        public FrameworkElement Element { get; }

        public PartView(bool coloured)
        {
            sample.Visible(coloured);
            Element = Ui.Row(5, sample, key, value);
        }

        public void Update(Row row, int index)
        {
            (sample.Background, sample.Opacity) = index == 0 ? (Theme.Mark(Section.Cpu), 1) : (Theme.Muted, 0.75);
            key.Set(row.Key);
            value.Set(row.Value);
        }
    }

    sealed class LimitView : IView<LimitRow>
    {
        readonly TextBlock title = Ui.Text("", 12), left = Ui.Semi("", 12).Right(), note = Ui.Text("", 12, Theme.Muted).Right();
        readonly PaceBar bar = new(6);
        public FrameworkElement Element { get; }
        public LimitView() => Element = Ui.Columns("84,*,64,68", 8, title, bar.Element, left, note);

        public void Update(LimitRow row, int index)
        {
            title.Set(row.Title);
            left.Set(row.Value);
            note.Set(row.Note);
            left.Foreground = Theme.Value(row.Level, Theme.Ink);
            bar.Set(row.Fraction, row.Pace, Theme.Value(row.Level, Theme.Mark(Section.Ai)));
        }
    }
}

/// <summary>One drive: its letter, what it is, the free space and a bar. In the panel also its disk and its rates.</summary>
sealed class DriveView : IView<DriveRow>
{
    readonly bool inPanel;
    readonly TextBlock name, about, free, hardware = Ui.Text("", 11, Theme.Muted), total = Ui.Text("", 11, Theme.Muted).Right(), rates = Ui.Text("", 11, Theme.Muted);
    readonly Bar bar = new(7);
    readonly FrameworkElement line = Ui.Dashes();
    public FrameworkElement Element { get; }

    public DriveView(bool inPanel)
    {
        this.inPanel = inPanel;
        var size = inPanel ? 13 : 12;
        (name, about, free) = (Ui.Semi("", size), Ui.Text("", size, Theme.Muted), Ui.Semi("", size).Right());
        var words = Ui.Column(inPanel ? 5 : 4, Ui.Columns("Auto,*,Auto", 6, name, about, free), bar.Element);
        if (!inPanel) { Element = words; return; }
        words.Children.Add(Ui.Columns("*,Auto", 10, hardware, total));
        words.Children.Add(rates);
        Element = new Grid { Children = { words.Margin(0, 9, 0, 9), line } };
    }

    public void Update(DriveRow row, int index)
    {
        name.Set(row.Name);
        about.Set(inPanel ? row.Label : row.About);
        free.Set($"{row.Free} free");
        free.Foreground = Theme.Value(row.Level, Theme.Ink);
        bar.Set(row.Used, Theme.Value(row.Level, Theme.Mark(Section.Disk)));
        if (!inPanel) return;
        hardware.Set(row.Hardware);
        total.Set($"of {row.Total}");
        rates.Show(row.Rates);
        line.Visible(index > 0);
    }
}

/// <summary>The details of one section, beside the overview.</summary>
sealed class PanelView
{
    public const double Width = 320;

    readonly IHeronModel model;
    readonly Border tile = new();
    readonly TextBlock title = Ui.Display("", 18), subtitle = Ui.Text("", 11, Theme.Muted);
    readonly TextBlock hero = Ui.Display("", 32), heroNote = Ui.Text("", 13, Theme.Muted);
    readonly ChartView chart;
    readonly StackPanel rows = Ui.Column(0);
    readonly List<KeyValueView> rowViews = [];
    readonly TextBlock advice = Ui.Text().Wrapped();
    readonly Border adviceSheet, processSheet, ringSheet, driveSheet, madeSheet;
    readonly StackPanel drives = Ui.Column(0), made = Ui.Column(0);
    readonly List<DriveView> driveViews = [];
    readonly List<KeyValueView> madeViews = [];
    readonly TextBlock driveTitle = Ui.Label("Drives"), madeTitle = Ui.Label("Modules"), mainTitle = Ui.Label("All drives");
    readonly FrameworkElement main;
    readonly TextBlock ringNote = Ui.Text("", 12, Theme.Muted);
    readonly Grid rings = new Grid { ColumnSpacing = 8, RowSpacing = 8 }.Quiet();
    readonly List<RingView> ringViews = [];
    readonly StackPanel processes = Ui.Column(0);
    readonly TextBlock processTitle = Ui.Label("Top processes");
    readonly List<ProcessView> processViews = [];
    readonly Button openButton;
    Section? section;

    public StackPanel Element { get; }

    public PanelView(IHeronModel model, bool twelveHour, Action<Section> openPage)
    {
        this.model = model;
        chart = new ChartView(84, scale: true, twelveHour);
        var header = Ui.Columns("Auto,*", 10, tile, Ui.Column(0, title, subtitle)).Margin(2, 2, 2, 2);
        heroNote.VerticalAlignment = VerticalAlignment.Bottom;
        heroNote.Margin(0, 0, 0, 5);
        main = Ui.Sheet(Ui.Column(8, mainTitle, Ui.Columns("Auto,*", 8, hero, heroNote), chart.Element, chart.Names, rows), 14, 14);
        adviceSheet = Ui.Sheet(advice, 14, 12);
        ringSheet = Ui.Sheet(Ui.Column(10, Ui.Columns("*,Auto", 8, Ui.Label("Logical processors"), ringNote), rings), 14, 12);
        processSheet = Ui.Sheet(Ui.Column(2, processTitle, processes), 14, 12);
        driveSheet = Ui.Sheet(Ui.Column(0, driveTitle, drives), 14, 12);
        madeSheet = Ui.Sheet(Ui.Column(4, madeTitle, made), 14, 12);
        openButton = Ui.Link("Open in Heron", () => { if (section is { } s) openPage(s); }).Left();
        Element = Ui.Column(10, header, driveSheet, main, madeSheet, ringSheet, adviceSheet, processSheet, openButton);
        Element.Width = Width;
        Element.Padding = new(12);
    }

    /// <summary>Puts the keyboard into the panel.</summary>
    public void Focus() => openButton.Focus(FocusState.Keyboard);

    /// <summary>False when this PC no longer gives the reading.</summary>
    public bool Update(Section wanted)
    {
        if (model.Detail(wanted, model.Settings.GraphTime) is not { } detail) return false;
        var colour = Theme.Colour(wanted);
        if (section != wanted)
        {
            section = wanted;
            tile.Child = Icons.Tile(wanted, 32).Quiet();
        }
        title.Set(detail.Title);
        subtitle.Show(detail.Subtitle);
        hero.Show(detail.Hero is { } figure ? figure.Value + figure.Unit : null);
        hero.Foreground = Theme.Value(detail.Level, colour);
        heroNote.Show(detail.HeroNote);
        chart.Update(detail.Chart, detail.Title, Theme.Mark(wanted));
        rows.Sync(rowViews, detail.Rows, () => new KeyValueView());
        driveSheet.Visible(detail.Drives.Count > 0);
        driveTitle.Visible(detail.Drives.Count > 1);
        drives.Sync(driveViews, detail.Drives, () => new DriveView(inPanel: true));
        mainTitle.Visible(detail.Drives.Count > 1);
        // Windows can know the drives and not their rates.
        main.Visible(detail.Drives.Count == 0 || detail.Rows.Count > 0);
        madeSheet.Visible(detail.Made is not null);
        if (detail.Made is { } parts)
        {
            madeTitle.Set(parts.Title.ToUpperInvariant());
            madeTitle.Named(parts.Title);
            made.Sync(madeViews, [.. parts.Rows.Select(r => new Row(r.Key, r.Value))], () => new KeyValueView());
        }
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
        var list = wanted == Section.Memory ? "Largest apps" : "Top processes";
        processTitle.Set(list.ToUpperInvariant());
        processTitle.Named(list);
        processes.Sync(processViews, detail.Processes, () => new ProcessView());
        foreach (var view in processViews) view.Colour(Theme.Mark(wanted));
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
