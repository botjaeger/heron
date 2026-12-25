using Heron.Core;
using static Heron.App.GdiPlus;

namespace Heron.App;

/// <summary>Draws the strip: for the taskbar and for the preview on the Taskbar page, so the two are the same. The sizes are
/// those of the Mac's MenuBarLabel.</summary>
static unsafe class StripPicture
{
    /// <summary>Free room at both ends, and between a value and its tag or glyph.</summary>
    const double Side = 6, Gap = 5;
    const double NumberSize = 12, TagSize = 9, AboveNumber = 10.5, AboveTag = 7.5;
    const double TagInk = 0.7, TrackInk = 0.28;

    static readonly Dictionary<string, List<SvgPath.Step>> parsed = [];

    static List<SvgPath.Step> Steps(string data) => parsed.TryGetValue(data, out var known) ? known : parsed[data] = SvgPath.Parse(data);

    /// <summary>In units of the design.</summary>
    public static double Width(Strip strip, bool dark, double scale)
    {
        var none = stackalloc byte[4];
        using var g = new GdiPlus(none, 1, 1, scale);
        return new Painter(g, strip, dark, 0).Paint();
    }

    /// <param name="ground">The colour behind the strip, with its alpha.</param>
    public static void Draw(byte* pixels, int width, int height, double scale, Strip strip, bool dark, uint ground)
    {
        using var g = new GdiPlus(pixels, width, height, scale);
        g.Clear(ground);
        new Painter(g, strip, dark, height / scale / 2).Paint();
    }

    sealed class Painter(GdiPlus g, Strip strip, bool dark, double middle)
    {
        double x = Side;
        uint ink;

        uint Ink(double alpha = 1) => (uint)Math.Round(alpha * 255) << 24 | ink;

        public double Paint()
        {
            var between = strip.Spacing switch { StripSpacing.Compact => 5, StripSpacing.Regular => 10, _ => 16 };
            var first = true;
            void Next() { if (!first) x += between; first = false; }
            if (strip.Icon) { Next(); ink = Palette.Ink.In(dark); Glyph(16); }
            foreach (var part in strip.Parts)
            {
                Next();
                ink = ToneOf(part).In(dark);
                Part(part);
            }
            return x + Side;
        }

        Tone ToneOf(StripPart part) => part.Level == Level.Warning ? Palette.Warning : !strip.MetricColours ? Palette.Ink : part.Section switch
        {
            Section.Cpu => Palette.Cpu,
            Section.Gpu => Palette.Gpu,
            Section.Memory or Section.Battery => Palette.Memory,
            Section.Network => Palette.Network,
            _ => Palette.Ink,
        };

        void Part(StripPart p)
        {
            switch (p.Look)
            {
                case Look.Limits: Limits(p); break;
                case Look.Bar: Bar(p); break;
                case Look.Percent: Tagged(p.Label, p.Text, p.Widest); break;
                case Look.Graph when p.Section == Section.Network: Line(p.Values); x += Gap; Number(p.Text, p.Widest); break;
                case Look.Graph: Bars(p.Values); x += Gap; Number(p.Text, p.Widest); break;
                case Look.Gauge: Gauge(p.Fraction); x += Gap; Number(p.Text, p.Widest); break;
                case Look.Both when p.Second is { } second: Lines(p.Text, second, p.Widest); break;
                case Look.Icon: Battery(p.Fraction); break;
                case Look.Both: Battery(p.Fraction); x += Gap; Number(p.Text, p.Widest); break;
                default: Number(p.Text, p.Widest); break;
            }
        }

        // MARK: Text

        /// <summary>A value starts right after its tag; the room of a shorter one stays free behind it.</summary>
        void Number(string text, string widest, double size = NumberSize, double down = 0)
        {
            g.Text(text, Face.Number, size, x, middle + down, Ink());
            x += Math.Max(g.Measure(widest, Face.Number, size), g.Measure(text, Face.Number, size));
        }

        /// <summary>Small letters with a little more space between them. The result is their width.</summary>
        double Tag(string text, double size, double at, double down, double spaced, double alpha)
        {
            var start = at;
            foreach (var letter in text)
            {
                var one = letter.ToString();
                g.Text(one, Face.Label, size, at, middle + down, Ink(alpha));
                at += g.Measure(one, Face.Label, size) + spaced;
            }
            return at - start - spaced;
        }

        double TagWidth(string text, double size, double spaced) => text.Sum(c => g.Measure(c.ToString(), Face.Label, size) + spaced) - spaced;

        void Tagged(string? label, string text, string widest)
        {
            if (label is null) Number(text, widest);
            else if (strip.LabelsAbove)
            {
                var end = x + Tag(label, AboveTag, x, -6.5, 0.5, TagInk);
                Number(text, widest, AboveNumber, 4);
                x = Math.Max(x, end);
            }
            else
            {
                x += Tag(label, TagSize, x, 0, 0.4, TagInk) + Gap;
                Number(text, widest);
            }
        }

        /// <summary>The download over the upload, both to the right so that the units are in line.</summary>
        void Lines(string upper, string lower, string widest)
        {
            const double size = 9.5;
            var width = new[] { widest, upper, lower }.Max(t => g.Measure(t, Face.Number, size));
            g.Text(upper, Face.Number, size, x + width - g.Measure(upper, Face.Number, size), middle - 5.5, Ink());
            g.Text(lower, Face.Number, size, x + width - g.Measure(lower, Face.Number, size), middle + 5.5, Ink());
            x += width;
        }

        // MARK: Glyphs

        void Glyph(double size)
        {
            var s = HeronShape.Glyph;
            var (scale, top) = (size / 100, middle - size / 2);
            g.Stroke(Steps(HeronShape.ArcData(s, HeronShape.To)), x, top, scale, s.Stroke * scale, Ink(HeronShape.TrackOpacity));
            g.Stroke(Steps(HeronShape.ArcData(s, HeronShape.Needle)), x, top, scale, s.Stroke * scale, Ink());
            g.Fill(Steps(HeronShape.BeakData(s)), x, top, scale, Ink());
            g.Fill(GdiPlus.Box(HeronShape.CenterX - s.Head, HeronShape.CenterY - s.Head, 2 * s.Head, 2 * s.Head, s.Head), x, top, scale, Ink());
            x += size;
        }

        void Box(double left, double top, double width, double height, double radius, uint colour) =>
            g.Fill(GdiPlus.Box(left, top, width, height, radius), 0, 0, 1, colour);

        void Bar(StripPart p)
        {
            const double width = 26, height = 5;
            var top = middle - height / 2;
            if (p.Label is { } label)
            {
                Tag(label, AboveTag, x + (width - TagWidth(label, AboveTag, 0.5)) / 2, -4.5, 0.5, 1);
                top = middle + 2;
            }
            Box(x, top, width, height, height / 2, Ink(TrackInk));
            // A low load is still a dot.
            if (p.Fraction > 0) Box(x, top, Math.Max(height, width * Math.Min(1, p.Fraction)), height, height / 2, Ink());
            x += width;
        }

        void Bars(IReadOnlyList<double> values)
        {
            const double width = 26, height = 14;
            var each = width / Math.Max(1, values.Count);
            for (var i = 0; i < values.Count; i++)
            {
                var high = Math.Max(1, height * Math.Clamp(values[i], 0, 1));
                Box(Math.Round(x + i * each), middle + height / 2 - high, Math.Max(1, Math.Floor(each - 1)), high, 0, Ink());
            }
            x += width;
        }

        void Line(IReadOnlyList<double> values)
        {
            const double width = 28, height = 13;
            if (values.Count > 1)
                g.Stroke(values.Select((v, i) => new SvgPath.Step(i == 0 ? 'M' : 'L', 0, 0, 0, 0,
                    x + width * i / (values.Count - 1), middle + height / 2 - height * Math.Clamp(v, 0, 1))), 0, 0, 1, 1.5, Ink());
            x += width;
        }

        void Gauge(double fraction)
        {
            const double size = 16, radius = size * 0.375, needle = size * 0.275;
            double centreX = x + size / 2, centreY = middle + size * 0.05;
            (double X, double Y) On(double degrees, double r) => (centreX + r * Math.Cos(degrees * Math.PI / 180), centreY + r * Math.Sin(degrees * Math.PI / 180));
            var (from, to, tip) = (On(135, radius), On(45, radius), On(135 + 270 * Math.Clamp(fraction, 0, 1), needle));
            g.Stroke(SvgPath.Parse(FormattableString.Invariant(
                $"M{from.X:F4} {from.Y:F4}A{radius} {radius} 0 1 1 {to.X:F4} {to.Y:F4}M{centreX:F4} {centreY:F4}L{tip.X:F4} {tip.Y:F4}")), 0, 0, 1, 1.8, Ink());
            x += size;
        }

        void Battery(double fraction)
        {
            g.Stroke(GdiPlus.Box(x + 0.5, middle - 5.5, 20, 11, 3), 0, 0, 1, 1, Ink());
            Box(x + 2.5, middle - 3.5, Math.Max(1, 16 * Math.Clamp(fraction, 0, 1)), 7, 1.5, Ink());
            Box(x + 22, middle - 2, 1.5, 4, 0.75, Ink());
            x += 23.5;
        }

        // MARK: AI usage

        void Limits(StripPart p)
        {
            const double mark = 13, between = 8;
            for (var i = 0; i < p.Limits.Count; i++)
            {
                var limit = p.Limits[i];
                if (i > 0) x += between;
                var own = (strip.MetricColours && limit.Provider == Provider.Claude ? Palette.ClaudeText : Palette.Ink).In(dark);
                ink = own;
                if (strip.ProviderNames)
                {
                    var name = limit.Provider.Name() + (limit.Initials is { } of ? $" {of}" : "");
                    g.Text(name, Face.Label, 11, x, middle, Ink());
                    x += g.Measure(name, Face.Label, 11);
                }
                else
                {
                    g.Fill(Steps(ProviderMarks.Data(limit.Provider)), x, middle - mark / 2, mark / 24, Ink());
                    x += mark;
                    if (limit.Initials is { } initials) x += 1 + Tag(initials, AboveTag, x + 1, 4, 0, 1);
                }
                x += Gap - 1;
                ink = limit.Level switch { Level.Warning => Palette.Warning.In(dark), Level.Caution => Palette.Caution.In(dark), _ => own };
                Tagged(limit.Title, limit.Text, p.Widest);
            }
            if (p.More == 0) return;
            x += between;
            ink = Palette.Ink.In(dark);
            var more = $"+{p.More}";
            var wide = g.Measure(more, Face.Label, TagSize);
            Box(x, middle - 7, wide + 10, 14, 7, Ink(0.2));
            g.Text(more, Face.Label, TagSize, x + 5, middle, Ink());
            x += wide + 10;
        }
    }
}
