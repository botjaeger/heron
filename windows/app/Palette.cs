namespace Heron.App;

/// <summary>One colour as sRGB hex, for light and for dark mode.</summary>
public readonly record struct Tone(uint Light, uint Dark)
{
    public uint In(bool dark) => dark ? Dark : Light;
}

/// <summary>Every colour of the app. No hex anywhere else. The values are those of the Mac's Theme.Palette.
/// tests/ checks the contrast: text 4.5:1, marks 3:1.</summary>
public static class Palette
{
    // Surfaces
    public static readonly Tone Stock = new(0xF3EEE4, 0x1E1C19);
    public static readonly Tone Sheet = new(0xFFFDF8, 0x2B2824);
    public static readonly Tone Selected = new(0xEFE9DF, 0x3A3631);
    public static readonly Tone Track = new(0xECE5D9, 0x3A3631);
    public static readonly Tone Segment = new(0xFFFDF8, 0x4A4640);
    public static readonly Tone Taskbar = new(0xEEF1F4, 0x1B1D21);
    public static readonly Tone Rule = new(0xCFC6B8, 0x4A453D);
    public static readonly Tone Edge = new(0xE8E3DD, 0x3A3631);

    // Text
    public static readonly Tone Ink = new(0x1C1C1F, 0xF5F5F7);
    public static readonly Tone Muted = new(0x5B626C, 0x9FA6B0);
    public static readonly Tone NavyText = new(0x262B66, 0xA3A9F5);
    public static readonly Tone Warning = new(0xBF2C20, 0xFF7E7C);
    public static readonly Tone Caution = new(0x8A5A00, 0xE0A33A);
    public static readonly Tone Cpu = new(0x1F62C6, 0x6AA7FF);
    public static readonly Tone Gpu = new(0x7247D6, 0xBB92FF);
    public static readonly Tone Memory = new(0x0E744C, 0x3DDC97);
    public static readonly Tone Network = new(0x935700, 0xFFB020);
    public static readonly Tone Disk = new(0x474D57, 0xC3C8D2);
    public static readonly Tone Ai = new(0xA8327A, 0xF08CC8);
    /// <summary>For marks only (icons, bars, waves): as text it is too light. The text of a battery has the colour of Memory.</summary>
    public static readonly Tone Battery = new(0x2E8B3E, 0x86CF6E);

    /// <summary>Claude's mark and values on the taskbar, with metric colours.</summary>
    public static readonly Tone ClaudeText = new(0x9E4A2A, 0xE59478);

    // Fills with their own text or knob
    public static readonly Tone Navy = new(0x262B66, 0x4950A6);
    public static readonly Tone OnNavy = new(0xFFFFFF, 0xFFFFFF);
    public static readonly Tone KnobOn = new(0xFFFDF8, 0xFFFDF8);
    public static readonly Tone OffEdge = new(0x8B8478, 0x7D776E);

    // The "Right now" sheet: calm, and when the PC needs a look.
    public static readonly Tone CalmGround = new(0xFFE3D8, 0x3A2219);
    public static readonly Tone CalmBack = new(0xFFB79E, 0x6B3823);
    public static readonly Tone CalmWave = new(0xFF7A59, 0xB4532F);
    public static readonly Tone CalmLabel = new(0x7A2E16, 0xFFC2AD);
    public static readonly Tone AlarmGround = new(0xF9DAD6, 0x3D1F1C);
    public static readonly Tone AlarmBack = new(0xEDA99F, 0x6B2C26);
    public static readonly Tone AlarmWave = new(0xD9503F, 0xA23A30);
    public static readonly Tone AlarmLabel = new(0x8A1F14, 0xFFB8B0);

    // The Heron mark, the same in both modes.
    public const uint Paper = 0xFFFDF8, MarkNavy = 0x262B66, Coral = 0xFF7A59, CoralFold = 0xD9573A;

    /// <summary>The share of a colour in the tile or pill behind it.</summary>
    public static double TintAlpha(bool dark) => dark ? 0x2E / 255.0 : 0x1F / 255.0;

    /// <summary>A colour as text on its own tint: darker in light mode, lighter in dark mode.</summary>
    public static Tone OnTint(Tone tone) => new(Mix(tone.Light, 0x000000, 0.15), Mix(tone.Dark, 0xFFFFFF, 0.28));

    /// <summary>`share` of `over` on top of `under`.</summary>
    public static uint Mix(uint under, uint over, double share)
    {
        uint result = 0;
        foreach (var shift in (int[])[16, 8, 0])
        {
            double a = under >> shift & 0xFF, b = over >> shift & 0xFF;
            result |= (uint)Math.Round(a + (b - a) * share) << shift;
        }
        return result;
    }

    /// <summary>The WCAG 2 contrast of two colours.</summary>
    public static double Contrast(uint a, uint b)
    {
        static double Linear(uint channel)
        {
            var v = (channel & 0xFF) / 255.0;
            return v <= 0.04045 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);
        }
        static double Luminance(uint c) => 0.2126 * Linear(c >> 16) + 0.7152 * Linear(c >> 8) + 0.0722 * Linear(c);
        double x = Luminance(a), y = Luminance(b);
        return (Math.Max(x, y) + 0.05) / (Math.Min(x, y) + 0.05);
    }
}
