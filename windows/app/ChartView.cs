using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;
using Path = Microsoft.UI.Xaml.Shapes.Path;

namespace Heron.App;

/// <summary>A line with its area below it. It fills the room it gets.</summary>
sealed class Curve
{
    readonly Path area = new() { Opacity = 0.16 };
    readonly Path line;
    readonly double inset;
    IReadOnlyList<ChartPoint> points = [];
    double max;

    public Grid Element { get; }

    /// <param name="inset">The space above the highest and below the lowest value.</param>
    public Curve(double thickness, double inset, bool filled = true, bool dashed = false)
    {
        this.inset = inset;
        area.Visible(filled);
        line = new Path { StrokeThickness = thickness, StrokeLineJoin = PenLineJoin.Round };
        if (dashed) line.StrokeDashArray = [4, 2];
        Element = new Grid { Children = { area, line } }.Quiet();
        Element.SizeChanged += (_, _) => Draw();
    }

    public void Update(IReadOnlyList<ChartPoint> next, double top, Brush brush)
    {
        (points, max) = (next, top);
        if (!ReferenceEquals(line.Stroke, brush)) (area.Fill, line.Stroke) = (brush, brush);
        Draw();
    }

    void Draw()
    {
        double width = Element.ActualWidth, height = Element.ActualHeight;
        if (width <= 0) return;
        PathGeometry under = new(), over = new();
        foreach (var part in ChartMath.Lines(points, width, height, max, inset))
        {
            PolyLineSegment Run() { var run = new PolyLineSegment(); foreach (var (x, y) in part.Skip(1)) run.Points.Add(new Point(x, y)); return run; }
            var start = new Point(part[0].X, part[0].Y);
            over.Figures.Add(new PathFigure { StartPoint = start, IsFilled = false, Segments = { Run() } });
            var shape = Run();
            shape.Points.Add(new Point(part[^1].X, height));
            shape.Points.Add(new Point(part[0].X, height));
            under.Figures.Add(new PathFigure { StartPoint = start, IsClosed = true, Segments = { shape } });
        }
        (area.Data, line.Data) = (under, over);
    }
}

/// <summary>A line chart with its area, the two times below it, and the values under the pointer.</summary>
sealed class ChartView
{
    const double Inset = 4, Dot = 12;
    /// <summary>The second of two rates has the same colour, but weaker.</summary>
    const double Second = 0.55;
    /// <summary>The room for the scale on the right of the plot.</summary>
    const double ScaleRoom = 56;

    readonly double height;
    readonly bool twelveHour;
    readonly Grid plot;
    readonly Grid curves = new();
    readonly List<Curve> views = [];
    /// <summary>The names of the lines when there are two. The owner gives it a place.</summary>
    public StackPanel Names { get; } = new() { Orientation = Orientation.Horizontal, Spacing = 14 };
    readonly TextBlock start = Ui.Text("", 11, Theme.Muted), middle = Ui.Text("", 11, Theme.Muted).Quiet(), end = Ui.Text("", 11, Theme.Muted).Right();
    readonly TextBlock top = Ui.Text("", 11, Theme.Muted), half = Ui.Text("", 11, Theme.Muted), zero = Ui.Text("0", 11, Theme.Muted);
    // The mark under the pointer. A canvas does not cut what is larger than a low chart.
    readonly Canvas mark = new() { IsHitTestVisible = false, Visibility = Visibility.Collapsed };
    readonly Line cursor = new() { Stroke = Theme.Muted, StrokeThickness = 1, StrokeDashArray = [3, 3] };
    readonly List<Ellipse> dots = [];
    readonly TextBlock stamp = Ui.Text("", 11, Theme.Muted);
    readonly StackPanel values = Ui.Column(1);
    readonly Border tip;
    readonly CompositeTransform tipMove;
    Chart? chart;
    Brush? colour;
    string name = "";
    double pointer = double.NaN;

    public FrameworkElement Element { get; }

    /// <param name="scale">Lines at the top, in the middle and at the foot, with their values.</param>
    public ChartView(double height, bool scale, bool twelveHour)
    {
        (this.height, this.twelveHour) = (height, twelveHour);
        // A transparent background makes the empty part of the plot react to the pointer.
        plot = new Grid { Height = height, Background = Theme.Clear, Tag = this };
        if (scale)
        {
            plot.Children.Add(Ui.Dashes().Margin(0, Inset, 0, 0));
            plot.Children.Add(Ui.Dashes().Margin(0, height / 2, 0, 0));
            plot.Children.Add(new Rectangle { Height = 1, Fill = Theme.Rule, VerticalAlignment = VerticalAlignment.Bottom });
        }
        plot.Children.Add(curves);
        cursor.Y2 = height;
        tip = new Border
        {
            Background = Theme.Sheet,
            BorderBrush = Theme.Edge,
            BorderThickness = new(1),
            CornerRadius = new(4),
            Padding = new(10, 5, 10, 6),
            Shadow = new ThemeShadow(),
            Translation = new(0, 0, 16),
            Child = Ui.Column(1, stamp, values),
        };
        tipMove = tip.Transform(0.5, 0.5);
        Canvas.SetZIndex(tip, 1);
        mark.Children.Add(cursor);
        mark.Children.Add(tip);
        plot.Children.Add(mark);
        // The readout can reach over the texts below the plot.
        Canvas.SetZIndex(plot, 1);
        plot.SizeChanged += (_, _) => ShowPointer();
        plot.PointerMoved += (_, e) => Point(e.GetCurrentPoint(plot).Position.X);
        plot.PointerExited += (_, _) => Point(double.NaN);
        plot.PointerCanceled += (_, _) => Point(double.NaN);
        plot.Unloaded += (_, _) => Point(double.NaN);
        var foot = Ui.Columns("*,Auto,*", 10, start, middle, end.Quiet());
        if (!scale) { Element = Ui.Column(2, plot.Quiet(), foot); return; }
        // Each value stands beside its line, half its own height above it.
        const double lift = 8;
        top.VerticalAlignment = half.VerticalAlignment = VerticalAlignment.Top;
        zero.VerticalAlignment = VerticalAlignment.Bottom;
        var axis = new Grid
        {
            Children = { top.Margin(0, Inset - lift, 0, 0), half.Margin(0, height / 2 - lift, 0, 0), zero.Margin(0, 0, 0, -lift) },
        }.Quiet();
        var all = Ui.Columns($"*,{ScaleRoom - 8}", 8, plot.Quiet(), axis);
        all.RowDefinitions.Add(new() { Height = GridLength.Auto });
        all.RowDefinitions.Add(new() { Height = GridLength.Auto });
        all.RowSpacing = 4;
        all.Children.Add(foot.At(row: 1));
        Element = all;
    }

    /// <summary>Puts the pointer at a place on the chart, 0 left and 1 right: windows/snap has no pointer.</summary>
    public void PointAt(double place) => Point(place * plot.ActualWidth);

    void Point(double x) { pointer = x; ShowPointer(); }

    public void Update(Chart? next, string title, Brush brush)
    {
        Element.Visible(next is not null);
        // The names stand outside the chart: without one they would be those of the chart before.
        Names.Visible(next is { Series.Count: > 1 });
        chart = next;
        if (next is null) return;
        name = title;
        start.Set(next.StartLabel);
        middle.Set(next.MiddleLabel);
        end.Set(next.EndLabel);
        top.Set(next.Text(next.Max));
        half.Set(next.Text(next.Max / 2));
        while (views.Count < next.Series.Count)
        {
            // Only the first one has an area: two on each other are hard to read.
            var view = views.Count == 0 ? new Curve(2, Inset) : new Curve(1.5, Inset, filled: false, dashed: true);
            view.Element.Opacity = views.Count == 0 ? 1 : Second;
            views.Add(view);
            curves.Children.Add(view.Element);
        }
        for (var i = 0; i < views.Count; i++) views[i].Update(i < next.Series.Count ? next.Series[i].Points : [], next.Max, brush);
        // With two lines, each one needs its name.
        var wanted = next.Series.Count > 1 ? next.Series.Select(s => s.Name).ToList() : [];
        // The panel shows one section after the other in the same chart.
        if (!wanted.SequenceEqual(Names.Children.OfType<FrameworkElement>().Select(e => (string)e.Tag)) || !ReferenceEquals(colour, brush))
        {
            Names.Children.Clear();
            for (var i = 0; i < wanted.Count; i++)
            {
                var sample = new Rectangle { Width = 10, Height = 3, Fill = brush, Opacity = i == 0 ? 1 : Second, VerticalAlignment = VerticalAlignment.Center };
                var entry = Ui.Row(5, sample, Ui.Text(wanted[i], 11, Theme.Muted));
                entry.Tag = wanted[i];
                Names.Children.Add(entry);
            }
        }
        colour = brush;
        var highest = next.Series.SelectMany(s => s.Points).Max(p => p.Value);
        // A panel is not in the tree of a screen reader, a text is: it tells the span and the highest value.
        AutomationProperties.SetName(start, highest is { } most
            ? $"{name}, {next.StartLabel} to {next.EndLabel}, highest {next.Text(most)}" : name);
        ShowPointer();
    }

    void ShowPointer()
    {
        var width = plot.ActualWidth;
        var found = chart is null || width <= 0 || double.IsNaN(pointer) ? []
            : chart.Series.Select((s, i) => (Series: s, Index: i, Point: ChartMath.Nearest(s.Points, pointer / width))).Where(r => r.Point is not null).ToList();
        var appears = found.Count > 0 && mark.Visibility == Visibility.Collapsed;
        mark.Visible(found.Count > 0);
        if (found.Count == 0) return;

        // The mark stands on the reading, not between two of them.
        var places = found.Select(r => (X: ChartMath.X(r.Series.Points, r.Point!.Value.At, width), Y: ChartMath.Y(r.Point.Value.Value!.Value, height, chart!.Max, Inset))).ToList();
        cursor.X1 = cursor.X2 = places[0].X;
        while (dots.Count < found.Count)
        {
            var dot = new Ellipse { Width = Dot, Height = Dot, Stroke = Theme.Sheet, StrokeThickness = 2 };
            dots.Add(dot);
            mark.Children.Add(dot);
            values.Children.Add(Ui.Semi());
        }
        for (var i = 0; i < dots.Count; i++)
        {
            var text = (TextBlock)values.Children[i];
            dots[i].Visible(i < found.Count);
            text.Visible(i < found.Count);
            if (i >= found.Count) continue;
            dots[i].Fill = colour;
            Canvas.SetLeft(dots[i], places[i].X - Dot / 2);
            Canvas.SetTop(dots[i], places[i].Y - Dot / 2);
            var value = chart!.Text(found[i].Point!.Value.Value!.Value);
            text.Set(chart.Series.Count > 1 ? $"{found[i].Series.Name} {value}" : value);
        }
        // The right edge is "Now": the age counts from there.
        stamp.Set(ChartMath.Stamp(found[0].Point!.Value.At.ToLocalTime(), found[0].Series.Points[^1].At, twelveHour));
        tip.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        var (left, above) = ChartMath.Tip(places, width, height, tip.DesiredSize.Width, tip.DesiredSize.Height);
        Canvas.SetLeft(tip, left);
        Canvas.SetTop(tip, above);
        if (appears) Motion.TipIn(mark, tipMove);
    }
}

/// <summary>The load of the CPU as bars: the programs below, Windows itself on top of them. Fewer readings than bars fill from the right.</summary>
sealed class LoadBars
{
    const double Height = 36;
    readonly List<(Rectangle User, Rectangle System)> bars = [];
    public Grid Element { get; } = new Grid { Height = Height, ColumnSpacing = 1 }.Quiet();

    public void Update(IReadOnlyList<(double All, double System)> values, Brush brush)
    {
        Element.Visible(values.Count > 0);
        while (bars.Count < values.Count)
        {
            Rectangle user = new() { VerticalAlignment = VerticalAlignment.Bottom }, system = new() { VerticalAlignment = VerticalAlignment.Bottom, Fill = Theme.Muted, Opacity = 0.75 };
            Element.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            Element.Children.Add(user.At(column: bars.Count));
            Element.Children.Add(system.At(column: bars.Count));
            bars.Add((user, system));
        }
        for (var i = 0; i < Math.Min(bars.Count, values.Count); i++)
        {
            var (user, system) = bars[i];
            double all = Math.Round(Math.Clamp(values[i].All, 0, 1) * Height), windows = Math.Round(Math.Clamp(values[i].System, 0, 1) * Height);
            if (user.Height != all - windows) user.Height = Math.Max(0, all - windows);
            if (system.Height != windows) (system.Height, system.Margin) = (windows, new(0, 0, 0, user.Height));
            else if (system.Margin.Bottom != user.Height) system.Margin = new(0, 0, 0, user.Height);
            if (!ReferenceEquals(user.Fill, brush)) user.Fill = brush;
        }
    }
}
