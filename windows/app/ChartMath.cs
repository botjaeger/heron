using System.Globalization;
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
        List<(double X, double Y)>? line = null;
        foreach (var point in points)
        {
            if (point.Value is not { } value || !double.IsFinite(value)) { line = null; continue; }
            var (x, y) = (X(points, point.At, width), Y(value, height, max, inset));
            if (line is null) lines.Add(line = [(x, y)]);
            else if ((int)line[^1].X == (int)x) line[^1] = (line[^1].X, Math.Min(line[^1].Y, y));
            else line.Add((x, y));
        }
        // One point alone has no length, so it would not show.
        foreach (var single in lines.Where(l => l.Count == 1)) single.Add((Math.Min(width, single[0].X + 1), single[0].Y));
        return lines;
    }

    public static double X(IReadOnlyList<ChartPoint> points, DateTimeOffset at, double width)
    {
        var span = (points[^1].At - points[0].At).TotalSeconds;
        return span > 0 ? (at - points[0].At).TotalSeconds / span * width : 0;
    }

    public static double Y(double value, double height, double max, double inset) =>
        height - inset - Math.Clamp(max > 0 ? value / max : 0, 0, 1) * (height - 2 * inset);

    /// <summary>The reading nearest to a place on the chart (0 left, 1 right); null in a gap or with no points.</summary>
    public static ChartPoint? Nearest(IReadOnlyList<ChartPoint> points, double place)
    {
        if (points.Count == 0) return null;
        var at = points[0].At + (points[^1].At - points[0].At) * Math.Clamp(place, 0, 1);
        var nearest = points.MinBy(p => (p.At - at).Duration());
        return nearest.Value is null ? null : nearest;
    }

    /// <summary>The left top corner of the readout: above the highest dot when it fits, else below the lowest, else beside
    /// them. It never covers a dot, and it stays inside the width.</summary>
    public static (double X, double Y) Tip(IReadOnlyList<(double X, double Y)> dots, double width, double height, double tipWidth, double tipHeight)
    {
        const double gap = 10;
        double x = dots[0].X, top = dots.Min(d => d.Y), bottom = dots.Max(d => d.Y);
        var left = Math.Clamp(x - tipWidth / 2, 0, Math.Max(0, width - tipWidth));
        if (top - gap - tipHeight >= 0) return (left, top - gap - tipHeight);
        if (bottom + gap + tipHeight <= height) return (left, bottom + gap);
        var beside = x + gap + tipWidth <= width || x < width / 2 ? x + gap : x - gap - tipWidth;
        return (beside, Math.Clamp((top + bottom - tipHeight) / 2, 0, Math.Max(0, height - tipHeight)));
    }

    /// <summary>When a reading was, in the time of the user: "20:01:37 · 51 s ago", "19:54 · 8 min ago".</summary>
    public static string Stamp(DateTimeOffset at, DateTimeOffset now, bool twelveHour)
    {
        var seconds = Math.Round(Math.Max(0, (now - at).TotalSeconds));
        var pattern = (twelveHour ? "h:mm" : "HH:mm") + (seconds < 60 ? ":ss" : "") + (twelveHour ? " tt" : "");
        var ago = seconds < 1 ? "now" : seconds < 60 ? $"{seconds:0} s ago"
            : Math.Round(seconds / 60) is < 60 and var minutes ? $"{minutes:0} min ago" : $"{Math.Round(seconds / 3600):0} h ago";
        return $"{at.ToString(pattern, CultureInfo.InvariantCulture)} · {ago}";
    }

    /// <summary>The faint wave behind a wave: at each place the highest value near it, and a little more.</summary>
    public static double[] Envelope(IReadOnlyList<double> values)
    {
        int count = values.Count, near = Math.Max(1, count / 8);
        return [.. Enumerable.Range(0, count).Select(i =>
            Math.Min(1, values.Skip(Math.Max(0, i - near)).Take(i + near + 1 - Math.Max(0, i - near)).Max() + 0.12))];
    }

    /// <summary>A wave as curves: the start, then two controls and an end for each piece. The curve goes through every value.</summary>
    public static ((double X, double Y) Start, List<((double X, double Y) A, (double X, double Y) B, (double X, double Y) End)> Pieces) Wave(
        IReadOnlyList<double> values, double width, double height)
    {
        var points = values.Select((v, i) => (X: width * i / (values.Count - 1), Y: height - 2 - Math.Clamp(v, 0, 1) * (height - 12))).ToList();
        (double X, double Y) At(int i) => points[Math.Clamp(i, 0, points.Count - 1)];
        return (points[0], [.. Enumerable.Range(0, points.Count - 1).Select(i =>
        {
            var (p0, p1, p2, p3) = (At(i - 1), At(i), At(i + 1), At(i + 2));
            return ((p1.X + (p2.X - p0.X) / 6, p1.Y + (p2.Y - p0.Y) / 6), (p2.X - (p3.X - p1.X) / 6, p2.Y - (p3.Y - p1.Y) / 6), p2);
        })]);
    }

    /// <summary>How many bars of logical processors stand in a row: one row up to 16, else two.</summary>
    public static int PerRow(int processors) => processors <= 16 ? Math.Max(1, processors) : (processors + 1) / 2;

    /// <summary>How many rings stand in a row: one row up to 8, else rows of the same length, never more than 8.</summary>
    public static int RingsPerRow(int processors)
    {
        var rows = Math.Max(1, (processors + 7) / 8);
        return Math.Max(1, (processors + rows - 1) / rows);
    }

    /// <summary>The end of an arc that starts at the top and goes round with the clock, and if it is more than half.
    /// A full round has no end of its own, so it stops just before the top.</summary>
    public static (double X, double Y, bool Large) Arc(double fraction, double centre, double radius)
    {
        var part = Math.Clamp(fraction, 0, 0.9999);
        var angle = part * 2 * Math.PI;
        return (centre + radius * Math.Sin(angle), centre - radius * Math.Cos(angle), part > 0.5);
    }
}
