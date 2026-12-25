using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Heron.App;

/// <summary>The shapes that the pages share.</summary>
static class PageParts
{
    /// <summary>A page: it scrolls when the window is too low.</summary>
    public static ScrollViewer Page(params UIElement[] children)
    {
        var column = Ui.Column(18, children);
        column.Padding = new(34, 28, 34, 28);
        return new ScrollViewer
        {
            Content = column, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollMode = ScrollMode.Disabled,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, IsTabStop = false,
        };
    }

    public static Grid Head(FrameworkElement label, string title, params FrameworkElement[] right)
    {
        var side = Ui.Row(10, right);
        side.VerticalAlignment = VerticalAlignment.Bottom;
        return Ui.Columns("*,Auto", 20, Ui.Column(3, label, Ui.Heading(title, 38)), side);
    }

    /// <summary>Two sheets side by side.</summary>
    public static Grid Pair(FrameworkElement left, FrameworkElement right) => Ui.Columns("*,*", 16, left, right);

    /// <summary>A setting: its name, a line about it, and its control on the right.</summary>
    public static Grid Setting(string title, TextBlock? about, FrameworkElement control, bool first = false, bool plain = false)
    {
        var name = (plain ? Ui.Text(title, 14) : Ui.Bold(title, 14)).Wrapped();
        FrameworkElement text = about is null ? name : Ui.Column(2, name, about.Wrapped());
        control.VerticalAlignment = VerticalAlignment.Center;
        var row = Ui.Columns("*,Auto", 16, text.Margin(0, 12, 0, 12), control);
        text.VerticalAlignment = VerticalAlignment.Center;
        if (first) return row;
        var line = Ui.Dashes();
        Grid.SetColumnSpan(line, 2);
        row.Children.Add(line);
        return row;
    }

    public static TextBlock About(string text = "") => Ui.Text(text, 12.5, Theme.Muted);
}

sealed class HomePage : IPage
{
    readonly IShell shell;
    readonly TextBlock pc = Ui.Label(""), headline = Ui.Display("", 46), sentence = Ui.Text("", 15).Wrapped();
    readonly Segments<int> every;
    readonly HeroWave wave = new();
    readonly ChartView strip;
    readonly CompositeTransform stripWidth;
    readonly StackPanel chips = Ui.Row(8);
    readonly List<Chip> chipViews = [];
    readonly Grid tiles = new() { ColumnSpacing = 14, RowSpacing = 14 };
    readonly List<TileView> tileViews = [];

    /// <summary>How much wider the strip is at rest: it grows in from the width of the wave.</summary>
    const double Wide = 1.06;

    public FrameworkElement Element { get; }

    public HomePage(IShell shell)
    {
        this.shell = shell;
        every = new("Update every", [(1, "1 s"), (2, "2 s"), (5, "5 s"), (60, "1 min")],
            seconds => shell.Model.Settings = shell.Model.Settings with { UpdateSeconds = seconds });
        var words = Ui.Column(6, Ui.Label("Right now", Theme.HeroLabel), headline, sentence).Margin(28, 24, 28, 0);
        words.VerticalAlignment = VerticalAlignment.Top;
        chips.VerticalAlignment = VerticalAlignment.Bottom;
        chips.Margin(28, 0, 28, 20);
        chips.IsHitTestVisible = false;
        // Under the pointer the wave becomes the chart it is drawn from.
        strip = new ChartView(72, scale: false, shell.System.TwelveHour);
        strip.Element.VerticalAlignment = VerticalAlignment.Bottom;
        strip.Element.Margin(28, 0, 28, 14);
        strip.Element.Opacity = 0;
        stripWidth = strip.Element.Transform(0.5, 0.5);
        stripWidth.ScaleX = Wide;
        var hero = new Grid { Height = 250, Background = Theme.HeroGround, CornerRadius = new(4), BorderBrush = Theme.Edge, BorderThickness = new(1) };
        hero.Children.Add(wave.Element);
        hero.Children.Add(words);
        hero.Children.Add(chips);
        hero.Children.Add(strip.Element);
        hero.OnHover(inside =>
        {
            Motion.Fade(wave.Element, !inside, 0.5);
            Motion.Fade(chips, !inside, inside ? 0.2 : 0.35, inside ? 0 : 0.2);
            Motion.Fade(strip.Element, inside, 0.5);
            Motion.Widen(stripWidth, inside ? 1 : Wide);
        });
        for (var i = 0; i < 3; i++) tiles.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        Element = PageParts.Page(
            PageParts.Head(pc, "Overview", Ui.Text("Update every", 13, Theme.Muted), every.Element),
            hero, Ui.Heading("At a glance", 21), tiles);
    }

    public void Update()
    {
        var home = shell.Model.Home;
        var name = shell.Model.Pc.Name;
        pc.Set(name.ToUpperInvariant());
        AutomationProperties.SetName(pc, name);
        every.Set(shell.Model.Settings.UpdateSeconds);
        headline.Set(home.Headline);
        sentence.Set(home.Sentence);
        Theme.SetHero(home.Level);
        wave.Update(home.Wave);
        strip.Update(home.Wave, "CPU", Theme.HeroLabel);
        chips.Sync(chipViews, home.Chips, () => new Chip());
        tiles.Sync(tileViews, home.Tiles, () => new TileView(section => shell.Go(PageId.Of(section))));
        while (tiles.RowDefinitions.Count < (home.Tiles.Count + 2) / 3) tiles.RowDefinitions.Add(new() { Height = GridLength.Auto });
    }

    sealed class Chip : IView<string>
    {
        readonly TextBlock text = Ui.Semi();
        public FrameworkElement Element { get; }
        public Chip() => Element = new Border { Background = Theme.Sheet, CornerRadius = new(4), Padding = new(11, 5, 11, 6), Child = text };
        public void Update(string item, int index)
        {
            text.Set(item);
            text.Foreground = index == 0 ? Theme.Ink : Theme.Muted;
        }
    }

    sealed class TileView : IView<Card>
    {
        readonly Button button;
        readonly Border tile = new();
        readonly TextBlock title = Ui.Semi("", 14), value = Ui.Display("", 25), note = Ui.Text("", 13, Theme.Muted);
        readonly Bar bar = new(8);
        readonly Curve spark = new(2, 4);
        readonly TextBlock start = Ui.Semi("", 11, Theme.Muted), end = Ui.Semi("", 11, Theme.Muted), full = Ui.Semi("100%", 11, Theme.Muted);
        readonly Grid foot;
        Section? section;
        public FrameworkElement Element => button;

        public TileView(Action<Section> open)
        {
            // Under the pointer the curve gets its scale.
            var line = Ui.Dashes().Margin(0, 4, 0, 0);
            var scale = new Grid { Opacity = 0, IsHitTestVisible = false, Children = { line, Word(full, right: true, low: false), Word(start, right: false, low: true), Word(end, right: true, low: true) } };
            foot = new Grid { Height = 64, Children = { spark.Element, scale } };
            bar.Element.Margin(15, 0, 15, 14).VerticalAlignment = VerticalAlignment.Bottom;
            var words = Ui.Column(6, Ui.Columns("Auto,*", 9, tile, title), value, note).Margin(15, 13, 15, 0);
            button = Ui.Surface(Ui.Rows("Auto,*", words, new Grid { MinHeight = 74, Children = { bar.Element, foot } }), new(0),
                () => { if (section is { } s) open(s); }, sheet: true);
            foot.VerticalAlignment = VerticalAlignment.Bottom;
            button.VerticalAlignment = VerticalAlignment.Stretch;
            CompositeTransform number = value.Transform(0, 1), icon = tile.Transform(0.5, 0.5);
            button.OnHover(inside =>
            {
                Motion.Scale(number, inside ? Motion.Rest : 1);
                Motion.Scale(icon, inside ? Motion.Rest : 1);
                Motion.Fade(scale, inside, delay: 0.12);
            });
        }

        /// <summary>A word of the scale on its own ground, so the curve does not run through it.</summary>
        static Border Word(TextBlock text, bool right, bool low) => new()
        {
            Background = Theme.Sheet, CornerRadius = new(3), Padding = new(5, 0, 5, 1), Child = text, Margin = new(8, low ? 0 : -4, 8, low ? 5 : 0),
            HorizontalAlignment = right ? HorizontalAlignment.Right : HorizontalAlignment.Left,
            VerticalAlignment = low ? VerticalAlignment.Bottom : VerticalAlignment.Top,
        };

        public void Update(Card card, int index)
        {
            var colour = Theme.Colour(card.Section);
            if (section != card.Section)
            {
                section = card.Section;
                tile.Child = Icons.Tile(card.Section).Quiet();
                title.Foreground = colour;
            }
            button.At(column: index % 3, row: index / 3);
            title.Set(card.Title);
            var text = card.Figure is { } f ? f.Value + f.Unit : "";
            value.Set(text);
            value.Foreground = Theme.Value(card.Level, Theme.Ink);
            var brush = Theme.Value(card.Level, colour);
            foot.Visible(card.Spark is not null);
            // Two readings make a line; until then, and with no history at all, the tile has its bar.
            bar.Element.Visible(card.Spark is null && card.Fraction is not null);
            bar.Set(card.Fraction ?? 0, brush);
            if (card.Spark is { } history)
            {
                spark.Update(history.Series[0].Points, history.Max, brush);
                full.Set(history.Text(history.Max));
                start.Set(history.StartLabel);
                end.Set(history.EndLabel);
            }
            note.Set(card.FootLeft);
            AutomationProperties.SetName(button, string.Join(", ", new[] { card.Title, text, card.FootLeft }.Where(s => !string.IsNullOrEmpty(s))));
        }
    }
}

/// <summary>The wave on the "Right now" sheet: the CPU of the last ten minutes.</summary>
sealed class HeroWave
{
    readonly Microsoft.UI.Xaml.Shapes.Path path = new() { Fill = Theme.HeroWave };
    Chart? chart;
    public Grid Element { get; } = new Grid { Background = Theme.Clear }.Quiet();

    public HeroWave()
    {
        Element.Children.Add(path);
        Element.SizeChanged += (_, _) => Draw();
    }

    public void Update(Chart? next) { chart = next; Draw(); }

    void Draw()
    {
        double width = Element.ActualWidth, height = Element.ActualHeight;
        if (width <= 0) return;
        // The wave has the lower part of the sheet; the words have the upper one. A gap is a calm sea.
        double low = height - 72, room = 34;
        var geometry = new Microsoft.UI.Xaml.Media.PathGeometry();
        var line = new Microsoft.UI.Xaml.Media.PolyLineSegment();
        double last = 0;
        foreach (var part in chart is null ? [] : ChartMath.Lines(chart.Series[0].Points, width, room, chart.Max, 0))
        {
            if (part[0].X > last + 1) { line.Points.Add(new(last, low)); line.Points.Add(new(part[0].X, low)); }
            foreach (var (x, y) in part) line.Points.Add(new(x, low - room + y));
            last = part[^1].X;
        }
        if (last < width - 1) { line.Points.Add(new(last, low)); line.Points.Add(new(width, low)); }
        line.Points.Add(new(width, height));
        line.Points.Add(new(0, height));
        var figure = new Microsoft.UI.Xaml.Media.PathFigure { StartPoint = new(0, line.Points[0].Y), IsClosed = true, IsFilled = true };
        figure.Segments.Add(line);
        geometry.Figures.Add(figure);
        path.Data = geometry;
    }
}

/// <summary>The page of one part of the PC.</summary>
sealed class HardwarePage : IPage
{
    readonly IShell shell;
    readonly Section section;
    readonly string name;
    readonly Segments<TimeSpan> range;
    readonly TextBlock note = Ui.Label(""), hero = Ui.Display("", 40).Right();
    readonly ChartView chart;
    readonly StackPanel rows = Ui.Column(0), processes = Ui.Column(0);
    readonly List<KeyValueView> rowViews = [], processViews = [];
    readonly Border processSheet, processorSheet;
    readonly TextBlock processorNote = Ui.Text("", 12, Theme.Muted);
    readonly Grid processors = new() { ColumnSpacing = 12, RowSpacing = 12 };
    readonly List<LoadView> processorViews = [];
    TimeSpan span = TimeSpan.FromMinutes(10);

    public FrameworkElement Element { get; }

    public HardwarePage(IShell shell, PageId page)
    {
        (this.shell, section, name) = (shell, page.Section!.Value, page.Name);
        chart = new ChartView(190, scale: true, shell.System.TwelveHour);
        range = new("Time span", [(TimeSpan.FromMinutes(1), "1 min"), (TimeSpan.FromMinutes(10), "10 min"), (TimeSpan.FromHours(1), "1 h"), (TimeSpan.FromHours(24), "24 h")],
            chosen => { span = chosen; Update(); });
        range.Set(span);
        processorSheet = Ui.Sheet(Ui.Column(12, Ui.Columns("*,Auto", 10, Ui.Heading("Logical processors", 17), processorNote), processors), 20, 16);
        processSheet = Ui.Sheet(Ui.Column(6, Ui.Heading("Top processes", 17), processes), 20, 16);
        Element = PageParts.Page(
            PageParts.Head(Ui.Label("Hardware"), page.Name, range.Element),
            Ui.Sheet(Ui.Column(8, Ui.Columns("*,Auto", 10, note, hero), chart.Element), 22, 20),
            processorSheet,
            PageParts.Pair(Ui.Sheet(Ui.Column(6, Ui.Heading("Details", 17), rows), 20, 16), processSheet));
    }

    public void Update()
    {
        if (shell.Model.Detail(section, span) is not { } detail) return;
        var colour = Theme.Colour(section);
        note.Set(detail.HeroNote?.ToUpperInvariant());
        AutomationProperties.SetName(note, detail.HeroNote ?? "");
        hero.Set(detail.Hero is { } figure ? figure.Value + figure.Unit : null);
        hero.Foreground = Theme.Value(detail.Level, colour);
        chart.Update(detail.Chart, name, colour);
        processorSheet.Visible(detail.Processors.Count > 0);
        processorNote.Set($"{(span < TimeSpan.FromHours(1) ? $"Last {span.TotalMinutes:0} min" : $"Last {span.TotalHours:0} h")} · 100% at top");
        var perRow = ChartMath.PerRow(detail.Processors.Count);
        while (processors.ColumnDefinitions.Count > perRow) processors.ColumnDefinitions.RemoveAt(perRow);
        while (processors.ColumnDefinitions.Count < perRow) processors.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        while (processors.RowDefinitions.Count * perRow < detail.Processors.Count) processors.RowDefinitions.Add(new() { Height = GridLength.Auto });
        processors.Sync(processorViews, detail.Processors, () => new LoadView());
        for (var i = 0; i < processorViews.Count; i++) processorViews[i].Element.At(column: i % perRow, row: i / perRow);
        rows.Sync(rowViews, detail.Rows, () => new KeyValueView());
        processSheet.Visible(detail.Processes.Count > 0);
        processes.Sync(processViews, detail.Processes, () => new KeyValueView());
    }

    /// <summary>One logical processor: its name, its load now, and the load over the span of the page.</summary>
    sealed class LoadView : IView<ProcessorView>
    {
        readonly TextBlock name = Ui.Bold("", 13, Theme.Colour(Core.Section.Cpu)), value = Ui.Semi("", 14).Quiet();
        readonly Curve curve = new(1.5, 2);
        public FrameworkElement Element { get; }

        public LoadView()
        {
            var well = new Border { Height = 56, Background = Theme.Stock, BorderBrush = Theme.Edge, BorderThickness = new(1), CornerRadius = new(4), Child = curve.Element };
            Element = Ui.Column(6, Ui.Columns("*,Auto", 4, name, value), well);
        }

        public void Update(ProcessorView item, int index)
        {
            name.Set(item.Name);
            value.Set(item.Value);
            AutomationProperties.SetName(name, $"{item.Name}: {item.Value} now");
            curve.Update(item.Chart?.Series[0].Points ?? [], 1, Theme.Colour(Core.Section.Cpu));
        }
    }
}

sealed class AboutPage : IPage
{
    public FrameworkElement Element { get; }

    public AboutPage(IShell shell)
    {
        var licence = Ui.Text(Read("OFL.txt"), 11, Theme.Muted).Wrapped();
        licence.IsTextSelectionEnabled = true;
        var facts = Ui.Column(0);
        facts.Sync(new List<KeyValueView>(), new Row[] { new("Version", shell.Version), new("Requires", "Windows 10 version 2004 or later"), new("Licence", "MIT · © 2026 botjaeger") },
            () => new KeyValueView());
        Element = PageParts.Page(
            PageParts.Head(Ui.Label("Heron"), "About"),
            Ui.Sheet(Ui.Columns("Auto,*", 18, Icons.Mark(72).Quiet(), Ui.Column(4, Ui.Heading("Heron", 28),
                Ui.Text("Everything your PC is doing, one glance away.", 14).Wrapped(),
                Ui.Text("Heron only reads. It changes nothing on your PC.", 13, Theme.Muted).Wrapped(),
                Ui.Link("Website", () => shell.System.OpenBrowser(new Uri("https://botjaeger.github.io/heron/"))).Left())), 22, 20),
            Ui.Sheet(facts, 20, 9),
            Ui.Sheet(Ui.Column(8, Ui.Heading("The font: Mona Sans", 17), licence), 20, 16));
    }

    static string Read(string file)
    {
        try { return File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Assets", "Fonts", file)); }
        catch (IOException) { return "SIL Open Font License 1.1 · https://openfontlicense.org"; }
    }

    public void Update() { }
}
