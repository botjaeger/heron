using System.Globalization;
using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;
using Path = Microsoft.UI.Xaml.Shapes.Path;

namespace Heron.App;

/// <summary>A line chart with its area, the two times below it, and the value under the pointer.</summary>
sealed class ChartView
{
    /// <summary>The space above the highest and below the lowest value.</summary>
    const double Inset = 4;

    readonly double height;
    readonly Grid plot;
    readonly StackPanel lines = new() { Orientation = Orientation.Horizontal, Spacing = 14 };
    readonly List<Path> paths = [];
    readonly TextBlock start = Ui.Text("", 11, Theme.Muted), end = Ui.Text("", 11, Theme.Muted).Right();
    readonly Rectangle cursor = new() { Width = 1, Fill = Theme.Muted, HorizontalAlignment = HorizontalAlignment.Left, Visibility = Visibility.Collapsed };
    readonly TextBlock readout = Ui.Semi("", 12);
    readonly Border bubble;
    readonly bool twelveHour;
    Chart? chart;
    string name = "";
    double pointer = double.NaN;

    public FrameworkElement Element { get; }

    public ChartView(double height, bool grid, bool twelveHour)
    {
        this.height = height;
        this.twelveHour = twelveHour;
        // A transparent background makes the empty part of the plot react to the pointer.
        plot = new Grid { Height = height, Background = Theme.Clear };
        for (var i = 1; grid && i < 4; i++) plot.Children.Add(Ui.Dashes().Margin(0, height * i / 4, 0, 0));
        bubble = new Border
        {
            Background = Theme.Stock,
            BorderBrush = Theme.Edge,
            BorderThickness = new(1),
            CornerRadius = new(4),
            Padding = new(8, 3, 8, 4),
            HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Top,
            IsHitTestVisible = false,
            Visibility = Visibility.Collapsed,
            Child = readout,
        };
        plot.Children.Add(cursor);
        plot.Children.Add(bubble);
        plot.SizeChanged += (_, _) => Draw();
        plot.PointerMoved += (_, e) => { pointer = e.GetCurrentPoint(plot).Position.X; ShowPointer(); };
        plot.PointerExited += (_, _) => { pointer = double.NaN; ShowPointer(); };
        Element = Ui.Column(2, plot.Quiet(), Ui.Columns("*,Auto,*", 10, start, lines, end.Quiet()));
    }

    public void Update(Chart? next, string title, Brush brush)
    {
        Element.Visible(next is not null);
        chart = next;
        if (next is null) return;
        name = title;
        start.Set(next.StartLabel);
        end.Set(next.EndLabel);
        // The second of two rates has the plain colour, and then each line needs its name.
        Brush[] brushes = [brush, Theme.Colour(Section.Disk)];
        while (paths.Count < next.Series.Count * 2)
        {
            var isFill = paths.Count % 2 == 0;
            var colour = brushes[Math.Min(paths.Count / 2, 1)];
            var path = isFill ? new Path { Fill = colour, Opacity = 0.16 }
                : new Path { Stroke = colour, StrokeThickness = 2, StrokeLineJoin = PenLineJoin.Round };
            paths.Add(path);
            plot.Children.Insert(plot.Children.Count - 2, path);
        }
        var names = next.Series.Count > 1 ? next.Series.Select(s => s.Name).ToList() : [];
        if (!names.SequenceEqual(lines.Children.OfType<FrameworkElement>().Select(e => (string)e.Tag)))
        {
            lines.Children.Clear();
            for (var i = 0; i < names.Count; i++)
            {
                var mark = new Rectangle { Width = 10, Height = 3, Fill = brushes[Math.Min(i, 1)], VerticalAlignment = VerticalAlignment.Center };
                var entry = Ui.Row(5, mark, Ui.Text(names[i], 11, Theme.Muted));
                entry.Tag = names[i];
                lines.Children.Add(entry);
            }
        }
        Draw();
    }

    void Draw()
    {
        if (chart is null || plot.ActualWidth <= 0) return;
        for (var i = 0; i < paths.Count; i++)
        {
            var points = i / 2 < chart.Series.Count ? chart.Series[i / 2].Points : [];
            var isFill = i % 2 == 0;
            // Only the first series has an area: two on each other are hard to read.
            var drawn = isFill && i > 0 ? [] : ChartMath.Lines(points, plot.ActualWidth, height, chart.Max, Inset);
            var geometry = new PathGeometry();
            foreach (var line in drawn)
            {
                var run = new PolyLineSegment();
                foreach (var (x, y) in line.Skip(1)) run.Points.Add(new Point(x, y));
                if (isFill)
                {
                    run.Points.Add(new Point(line[^1].X, height));
                    run.Points.Add(new Point(line[0].X, height));
                }
                var figure = new PathFigure { StartPoint = new Point(line[0].X, line[0].Y), IsClosed = isFill, IsFilled = isFill };
                figure.Segments.Add(run);
                geometry.Figures.Add(figure);
            }
            paths[i].Data = geometry;
        }
        var highest = chart.Series.SelectMany(s => s.Points).Max(p => p.Value);
        // A panel is not in the tree of a screen reader, a text is: it tells the span and the highest value.
        AutomationProperties.SetName(start, highest is { } top
            ? $"{name}, {chart.StartLabel} to {chart.EndLabel}, highest {chart.Text(top)}" : name);
        ShowPointer();
    }

    void ShowPointer()
    {
        var place = plot.ActualWidth > 0 ? pointer / plot.ActualWidth : double.NaN;
        var found = chart is null || double.IsNaN(place) ? [] : chart.Series.Select(s => (s.Name, Point: ChartMath.Nearest(s.Points, place)))
            .Where(r => r.Point is not null).Select(r => (r.Name, Point: r.Point!.Value)).ToList();
        cursor.Visible(found.Count > 0);
        bubble.Visible(found.Count > 0);
        if (found.Count == 0) return;
        var values = found.Select(r => found.Count > 1 ? $"{r.Name} {chart!.Text(r.Point.Value!.Value)}" : chart!.Text(r.Point.Value!.Value));
        var time = found[0].Point.At.ToLocalTime().ToString(twelveHour ? "h:mm tt" : "HH:mm", CultureInfo.InvariantCulture);
        readout.Set($"{string.Join(" · ", values)} · {time}");
        cursor.Margin = new(pointer, 0, 0, 0);
        bubble.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        var width = bubble.DesiredSize.Width - bubble.Margin.Left;
        var left = pointer + 8 + width > plot.ActualWidth ? pointer - 8 - width : pointer + 8;
        bubble.Margin = new(Math.Max(0, left), 0, 0, 0);
    }
}

/// <summary>The last minute as bars.</summary>
sealed class BarsView
{
    const double Height = 26;
    readonly List<Rectangle> bars = [];
    public Grid Element { get; } = new Grid { Height = Height, ColumnSpacing = 2 }.Quiet();

    public void Update(IReadOnlyList<double>? values, Brush brush)
    {
        Element.Visible(values is not null);
        if (values is null) return;
        while (bars.Count < values.Count)
        {
            var bar = new Rectangle { RadiusX = 1, RadiusY = 1, Fill = brush, VerticalAlignment = VerticalAlignment.Bottom };
            Element.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            Element.Children.Add(bar.At(column: bars.Count));
            bars.Add(bar);
        }
        for (var i = 0; i < bars.Count; i++)
        {
            var height = i < values.Count ? Math.Max(2, Math.Round(Math.Clamp(values[i], 0, 1) * Height)) : 0;
            if (bars[i].Height != height) bars[i].Height = height;
            if (!ReferenceEquals(bars[i].Fill, brush)) bars[i].Fill = brush;
        }
    }
}
