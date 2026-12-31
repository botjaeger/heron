using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;

namespace Heron.App;

/// <summary>The shapes that the pages share. The sizes are those of the Mac's PageMetrics.</summary>
static class PageParts
{
    /// <summary>The widest a page grows, and a page of settings; a wider window centres it.</summary>
    public const double Widest = 1240, SettingsWidth = 680;
    /// <summary>Groups go side by side, and tiles three in a row, from this width.</summary>
    public const double SideBySide = 640;
    const double Gap = 20;

    /// <summary>A page: it scrolls when the window is too low.</summary>
    public static ScrollViewer Page(double widest, params UIElement[] children)
    {
        var column = Ui.Column(Gap, children);
        column.MaxWidth = widest;
        return new ScrollViewer
        {
            Content = new Grid { Padding = new(20, 8, 20, 24), Children = { column } }, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollMode = ScrollMode.Disabled, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, IsTabStop = false,
        };
    }

    /// <summary>A sheet with its name above it, and a note on the right.</summary>
    public static StackPanel Group(string title, UIElement content, FrameworkElement? note = null) => Group(Ui.Heading(title, 14), content, note);

    public static StackPanel Group(TextBlock title, UIElement content, FrameworkElement? note = null)
    {
        var head = Ui.Columns("*,Auto", 10, title).Margin(2, 0, 2, 0);
        if (note is not null) head.Children.Add(note.At(column: 1));
        return Ui.Column(8, head, content);
    }

    /// <summary>A setting: its name, a line about it, and its control on the right.</summary>
    public static Grid Setting(string title, TextBlock? about, FrameworkElement control, bool first = false)
    {
        var name = Ui.Text(title).Wrapped();
        FrameworkElement text = about is null ? name : Ui.Column(1, name, about.Wrapped());
        text.VerticalAlignment = control.VerticalAlignment = VerticalAlignment.Center;
        var row = Ui.Columns("*,Auto", 16, text.Margin(0, 8, 0, 8), control);
        row.MinHeight = 38;
        if (!first) row.Children.Add(Line(2));
        return row;
    }

    /// <summary>The dashed line above a row of a list.</summary>
    public static FrameworkElement Line(int columns)
    {
        var line = Ui.Dashes();
        Grid.SetColumnSpan(line, columns);
        return line;
    }

    public static Border Settings(params UIElement[] rows) => Ui.Sheet(Ui.Column(0, rows), 14, 0);

    public static TextBlock About(string text = "") => Ui.Text(text, 11, Theme.Muted);
}

/// <summary>Children of the same size, three in a row, or two when there is less room. All rows are as high as the highest child.</summary>
sealed partial class TilePanel : Panel
{
    const double Gap = 14;

    static int PerRow(double width) => width >= PageParts.SideBySide ? 3 : 2;
    static double Wide(double width) => Math.Max(0, (width - Gap * (PerRow(width) - 1)) / PerRow(width));
    double High => Children.Count == 0 ? 0 : Children.Max(c => c.DesiredSize.Height);

    /// <summary>The place of the child under a point.</summary>
    public int PlaceAt(Point point)
    {
        var perRow = PerRow(ActualWidth);
        var column = Math.Clamp((int)(point.X / (Wide(ActualWidth) + Gap)), 0, perRow - 1);
        return Math.Clamp(Math.Max(0, (int)(point.Y / (High + Gap))) * perRow + column, 0, Children.Count - 1);
    }

    protected override Size MeasureOverride(Size availableSize)
    {
        foreach (var child in Children) child.Measure(new(Wide(availableSize.Width), double.PositiveInfinity));
        var rows = (Children.Count + PerRow(availableSize.Width) - 1) / PerRow(availableSize.Width);
        return new(availableSize.Width, Math.Max(0, rows * (High + Gap) - Gap));
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        var (perRow, wide) = (PerRow(finalSize.Width), Wide(finalSize.Width));
        for (var i = 0; i < Children.Count; i++) Children[i].Arrange(new(i % perRow * (wide + Gap), i / perRow * (High + Gap), wide, High));
        return finalSize;
    }
}

/// <summary>Groups in two columns, each under the shorter one; in one column when there is less room.</summary>
sealed partial class BalancedPanel : Panel
{
    const double Gap = 20;

    Size Run(double width, bool place)
    {
        var there = Children.Where(c => c.Visibility == Visibility.Visible).ToList();
        var two = width >= PageParts.SideBySide && there.Count > 1;
        var wide = two ? (width - Gap) / 2 : width;
        double left = 0, right = 0;
        foreach (var child in there)
        {
            if (!place) child.Measure(new(wide, double.PositiveInfinity));
            var high = child.DesiredSize.Height;
            var first = !two || left <= right;
            if (place) child.Arrange(new(first ? 0 : wide + Gap, first ? left : right, wide, high));
            if (first) left += high + Gap; else right += high + Gap;
        }
        return new(width, Math.Max(0, Math.Max(left, right) - Gap));
    }

    protected override Size MeasureOverride(Size availableSize) => Run(availableSize.Width, place: false);
    protected override Size ArrangeOverride(Size finalSize) { Run(finalSize.Width, place: true); return finalSize; }
}

/// <summary>A wave along the foot of a sheet: a faint one behind, the value in front.</summary>
sealed class WaveView
{
    readonly Microsoft.UI.Xaml.Shapes.Path back, front;
    IReadOnlyList<double> values = [];
    public Grid Element { get; }

    public WaveView(double height, Brush behind, Brush brush, double faint = 1)
    {
        (back, front) = (new() { Fill = behind, Opacity = faint }, new() { Fill = brush });
        Element = new Grid { Height = height, VerticalAlignment = VerticalAlignment.Bottom, Children = { back, front }, IsHitTestVisible = false }.Quiet();
        Element.SizeChanged += (_, _) => Draw();
    }

    public void Update(IReadOnlyList<double> next, Brush? brush = null)
    {
        if (brush is not null && !ReferenceEquals(front.Fill, brush)) (back.Fill, front.Fill) = (brush, brush);
        values = next;
        Draw();
    }

    void Draw()
    {
        Element.Visible(values.Count > 1);
        if (values.Count < 2 || Element.ActualWidth <= 0) return;
        back.Data = Shape(ChartMath.Envelope(values));
        front.Data = Shape(values);
    }

    PathGeometry Shape(IReadOnlyList<double> line)
    {
        double width = Element.ActualWidth, height = Element.ActualHeight;
        var (start, pieces) = ChartMath.Wave(line, width, height);
        var figure = new PathFigure { StartPoint = new(start.X, start.Y), IsClosed = true, IsFilled = true };
        foreach (var (a, b, end) in pieces)
            figure.Segments.Add(new BezierSegment { Point1 = new(a.X, a.Y), Point2 = new(b.X, b.Y), Point3 = new(end.X, end.Y) });
        figure.Segments.Add(new LineSegment { Point = new(width, height) });
        figure.Segments.Add(new LineSegment { Point = new(0, height) });
        return new PathGeometry { Figures = { figure } };
    }
}

/// <summary>This version and whether it is the newest, the automatic updates, and what is new.</summary>
sealed class UpdatesPage : IPage
{
    readonly IShell shell;
    readonly TextBlock line = PageParts.About();
    readonly Button next, plain, notes;
    readonly Bar bar = new(4);
    readonly Switch checks, installs;
    readonly Grid installRow;

    public FrameworkElement Element { get; }
    public string About => "Settings";

    public UpdatesPage(IShell shell)
    {
        this.shell = shell;
        // The main button is navy only when a new version waits.
        next = Ui.Button("Install Update", Next, primary: true);
        plain = Ui.Button("Check Now", Next);
        notes = Ui.Button("Release Notes…", () => shell.System.OpenBrowser(shell.Model.Update.Notes));
        checks = new("Check for updates", on => Change(s => s with { UpdateChecks = on }));
        installs = new("Install updates", on => Change(s => s with { UpdateInstalls = on }));
        installRow = PageParts.Setting("Install updates", PageParts.About("When you quit Heron, or at its next start"), installs.Element);
        AutomationProperties.SetLiveSetting(line, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        Element = PageParts.Page(PageParts.SettingsWidth,
            PageParts.Settings(PageParts.Setting($"Heron {shell.Version}", line, new Grid { Children = { next, plain } }, first: true), bar.Element.Margin(0, 0, 0, 12)),
            PageParts.Group("Automatic Updates", PageParts.Settings(
                PageParts.Setting("Check for updates", PageParts.About("Once a day, at GitHub. Heron sends nothing about you or this PC."), checks.Element, first: true), installRow)),
            PageParts.Settings(PageParts.Setting("What’s new in Heron", PageParts.About("On the web page of the release"), notes, first: true)));
    }

    void Change(Func<Settings, Settings> change) => shell.Model.Settings = change(shell.Model.Settings);

    void Next()
    {
        if (shell.Model.Update.Step == UpdateStep.Ready) shell.RestartToUpdate();
        else shell.Model.NextUpdateStep();
    }

    public void Update()
    {
        var (update, settings) = (shell.Model.Update, shell.Model.Settings);
        line.Set(update.Line);
        var primary = update.Step is UpdateStep.Available or UpdateStep.Ready;
        next.Visible(primary);
        plain.Visible(!primary);
        var button = primary ? next : plain;
        ((TextBlock)button.Content).Set(update.Button);
        AutomationProperties.SetName(button, update.Button);
        plain.IsEnabled = update.Step is UpdateStep.Idle or UpdateStep.Failed;
        bar.Element.Visible(update.Progress is not null);
        bar.Set(update.Progress ?? 0, Theme.Navy);
        var on = update.Step != UpdateStep.Off;
        checks.Set(on && settings.UpdateChecks);
        installs.Set(on && settings.UpdateChecks && settings.UpdateInstalls);
        checks.Enabled = on;
        // An install needs the check.
        installs.Enabled = on && settings.UpdateChecks;
        installRow.Opacity = on && settings.UpdateChecks ? 1 : 0.45;
        notes.Visible(on);
    }
}

sealed class AboutPage : IPage
{
    public FrameworkElement Element { get; }
    public string About => "Settings";

    public AboutPage(IShell shell)
    {
        var licence = Ui.Text(Read("OFL.txt"), 11, Theme.Muted).Wrapped();
        licence.IsTextSelectionEnabled = true;
        var facts = Ui.Column(0);
        facts.Sync(new List<KeyValueView>(), new Row[] { new("Version", shell.Version), new("Requires", "Windows 10 version 2004 or later"), new("Licence", "MIT · © 2026 botjaeger") },
            () => new KeyValueView());
        Element = PageParts.Page(PageParts.SettingsWidth,
            Ui.Sheet(Ui.Columns("Auto,*", 18, Icons.Mark(72).Quiet(), Ui.Column(4, Ui.Heading("Heron", 24),
                Ui.Text("Everything your PC is doing, one glance away.", 13).Wrapped(),
                Ui.Text("Heron only reads. It changes nothing on your PC.", 11, Theme.Muted).Wrapped(),
                Ui.Link("Website", () => shell.System.OpenBrowser(new Uri("https://botjaeger.github.io/heron/"))).Left())), 22, 20),
            Ui.Sheet(facts, 14, 4),
            PageParts.Group("The Font: Mona Sans", Ui.Sheet(licence, 14, 12)));
    }

    static string Read(string file)
    {
        try { return File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Assets", "Fonts", file)); }
        catch (IOException) { return "SIL Open Font License 1.1 · https://openfontlicense.org"; }
    }

    public void Update() { }
}
