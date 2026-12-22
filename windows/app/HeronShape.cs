using System.Globalization;

namespace Heron.App;

/// <summary>The Heron mark: a gauge whose hub is the heron's head and whose needle is its beak. The numbers are
/// those of the Mac's HeronShape, in a 100 x 100 square with y down.</summary>
public static class HeronShape
{
    public const double CenterX = 50, CenterY = 56;
    /// <summary>Degrees, 0 is right and 90 is down: where the dial starts and ends, and where the needle points.</summary>
    public const double From = 135, To = 405, Needle = 312.5;
    /// <summary>How strong the empty part of the dial is in the one-colour glyph.</summary>
    public const double TrackOpacity = 0.35;

    /// <summary>The icon has a tile round it. The glyph stands alone, so it is larger and bolder.</summary>
    public sealed record Size(double Scale, double Stroke, double Head, double BeakLength, double BeakWidth)
    {
        public double Radius => 30 * Scale;
    }
    public static readonly Size Icon = new(1, 6, 8, 26, 4.2);
    public static readonly Size Glyph = new(1.2, 10, 10, 25, 3.8);

    static (double X, double Y) OnDial(Size s, double degrees)
    {
        var a = degrees * Math.PI / 180;
        return (CenterX + s.Radius * Math.Cos(a), CenterY + s.Radius * Math.Sin(a));
    }

    /// <summary>A point beside the needle: `along` it from the hub, `side` to its right.</summary>
    static (double X, double Y) At(Size s, double along, double side = 0)
    {
        var a = Needle * Math.PI / 180;
        double ux = Math.Cos(a), uy = Math.Sin(a);
        return (CenterX + (ux * along - uy * side) * s.Scale, CenterY + (uy * along + ux * side) * s.Scale);
    }

    /// <summary>The dial up to `end`, as path data for a stroked line.</summary>
    public static string ArcData(Size s, double end)
    {
        var (a, b) = (OnDial(s, From), OnDial(s, end));
        return F($"M {a.X} {a.Y} A {s.Radius} {s.Radius} 0 {(end - From > 180 ? 1 : 0)} 1 {b.X} {b.Y}");
    }

    public static string BeakData(Size s)
    {
        var (a, tip, control, b) = (At(s, 5, -s.BeakWidth), At(s, s.BeakLength), At(s, s.BeakLength * 0.6, s.BeakWidth * 0.92), At(s, 5, s.BeakWidth));
        return F($"M {a.X} {a.Y} L {tip.X} {tip.Y} Q {control.X} {control.Y} {b.X} {b.Y} Z");
    }

    /// <summary>The light half of the fold in the beak.</summary>
    public static string UpperBeakData(Size s)
    {
        var (a, tip, b) = (At(s, 5, -s.BeakWidth), At(s, s.BeakLength), At(s, 5));
        return F($"M {a.X} {a.Y} L {tip.X} {tip.Y} L {b.X} {b.Y} Z");
    }

    public static (double X, double Y) Eye(Size s) => At(s, 1.2, -1.6);

    static string F(FormattableString s) => s.ToString(CultureInfo.InvariantCulture);

    /// <summary>The glyph as coverage, 0 to 255 for each pixel, `size` x `size`. It fills the square: the tray has few pixels.</summary>
    public static byte[] GlyphCoverage(int size)
    {
        const int samples = 6;
        var s = Glyph;
        // The dial with its stroke is 82 wide and starts at y 15; the square is centred on it.
        double side = 2 * (s.Radius + s.Stroke / 2), left = CenterX - side / 2;
        var bottom = OnDial(s, From).Y + s.Stroke / 2;
        var top = (CenterY - s.Radius - s.Stroke / 2 + bottom - side) / 2;
        var beak = Beak(s);
        var coverage = new byte[size * size];
        for (var row = 0; row < size; row++)
            for (var column = 0; column < size; column++)
            {
                double sum = 0;
                for (var i = 0; i < samples * samples; i++)
                {
                    var x = left + (column + (i % samples + 0.5) / samples) / size * side;
                    var y = top + (row + (i / samples + 0.5) / samples) / size * side;
                    if (Near(x, y, CenterX, CenterY, s.Head) || Inside(beak, x, y) || OnArc(s, Needle, x, y)) sum += 1;
                    else if (OnArc(s, To, x, y)) sum += TrackOpacity;
                }
                coverage[row * size + column] = (byte)Math.Round(sum / (samples * samples) * 255);
            }
        return coverage;
    }

    static bool Near(double x, double y, double cx, double cy, double radius) =>
        (x - cx) * (x - cx) + (y - cy) * (y - cy) <= radius * radius;

    static bool OnArc(Size s, double end, double x, double y)
    {
        var half = s.Stroke / 2;
        var (a, b) = (OnDial(s, From), OnDial(s, end));
        if (Near(x, y, a.X, a.Y, half) || Near(x, y, b.X, b.Y, half)) return true;
        var distance = Math.Sqrt((x - CenterX) * (x - CenterX) + (y - CenterY) * (y - CenterY));
        if (Math.Abs(distance - s.Radius) > half) return false;
        var angle = Math.Atan2(y - CenterY, x - CenterX) * 180 / Math.PI;
        while (angle < From) angle += 360;
        return angle <= end;
    }

    static List<(double X, double Y)> Beak(Size s)
    {
        var (a, tip, control, b) = (At(s, 5, -s.BeakWidth), At(s, s.BeakLength), At(s, s.BeakLength * 0.6, s.BeakWidth * 0.92), At(s, 5, s.BeakWidth));
        List<(double X, double Y)> points = [a, tip];
        for (var i = 1; i <= 8; i++)
        {
            double t = i / 8.0, u = 1 - t;
            points.Add((u * u * tip.X + 2 * u * t * control.X + t * t * b.X, u * u * tip.Y + 2 * u * t * control.Y + t * t * b.Y));
        }
        return points;
    }

    static bool Inside(List<(double X, double Y)> shape, double x, double y)
    {
        var inside = false;
        for (int i = 0, j = shape.Count - 1; i < shape.Count; j = i++)
            if (shape[i].Y > y != shape[j].Y > y
                && x < (shape[j].X - shape[i].X) * (y - shape[i].Y) / (shape[j].Y - shape[i].Y) + shape[i].X)
                inside = !inside;
        return inside;
    }

    /// <summary>One colour with the coverage as its alpha: the pixels of an icon (blue, green, red, alpha; not premultiplied).</summary>
    public static byte[] Pixels(byte[] coverage, uint colour)
    {
        var pixels = new byte[coverage.Length * 4];
        for (var i = 0; i < coverage.Length; i++)
        {
            pixels[i * 4] = (byte)colour;
            pixels[i * 4 + 1] = (byte)(colour >> 8);
            pixels[i * 4 + 2] = (byte)(colour >> 16);
            pixels[i * 4 + 3] = coverage[i];
        }
        return pixels;
    }
}
