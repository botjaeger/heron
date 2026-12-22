using Heron.Core;

namespace Heron.App;

/// <summary>Turns the points of a chart into lines on a surface. The left edge is the first point, the right edge the last.</summary>
public static class ChartMath
{
    /// <summary>One line for each run of points with no gap. A column of pixels gets one point, its highest: a peak stays visible.</summary>
    public static List<List<(double X, double Y)>> Lines(IReadOnlyList<ChartPoint> points, double width, double height, double max, double inset)
    {
        var lines = new List<List<(double X, double Y)>>();
        if (points.Count == 0 || width <= 0 || height <= 0) return lines;
        var start = points[0].At;
        var span = (points[^1].At - start).TotalSeconds;
        List<(double X, double Y)>? line = null;
        foreach (var point in points)
        {
            if (point.Value is not { } value || !double.IsFinite(value)) { line = null; continue; }
            var x = span > 0 ? (point.At - start).TotalSeconds / span * width : 0;
            var y = height - inset - Math.Clamp(max > 0 ? value / max : 0, 0, 1) * (height - 2 * inset);
            if (line is null) lines.Add(line = [(x, y)]);
            else if ((int)line[^1].X == (int)x) line[^1] = (line[^1].X, Math.Min(line[^1].Y, y));
            else line.Add((x, y));
        }
        // One point alone has no length, so it would not show.
        foreach (var single in lines.Where(l => l.Count == 1)) single.Add((Math.Min(width, single[0].X + 1), single[0].Y));
        return lines;
    }

    /// <summary>The reading nearest to a place on the chart (0 left, 1 right); null in a gap or with no points.</summary>
    public static ChartPoint? Nearest(IReadOnlyList<ChartPoint> points, double place)
    {
        if (points.Count == 0) return null;
        var at = points[0].At + (points[^1].At - points[0].At) * Math.Clamp(place, 0, 1);
        var nearest = points.MinBy(p => (p.At - at).Duration());
        return nearest.Value is null ? null : nearest;
    }
}
