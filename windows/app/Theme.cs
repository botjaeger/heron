using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.Win32;
using Windows.UI;

namespace Heron.App;

/// <summary>The brushes of the app. Every surface shares them, so a change of theme sets their colours and
/// nothing is built again. For the UI thread only.</summary>
static class Theme
{
    /// <summary>The Windows colours that a high contrast theme sets: winuser/nf-winuser-getsyscolor.</summary>
    enum Contrast { Window = 5, WindowText = 8, Highlight = 13, HighlightText = 14, HotLight = 26 }

    static readonly List<Action> paint = [];
    static readonly Dictionary<Section, (SolidColorBrush Ink, SolidColorBrush Tint)> sections = [], marks = [];

    public static bool Dark { get; private set; }
    public static bool HighContrast { get; private set; }
    /// <summary>The taskbar has its own light or dark setting.</summary>
    public static bool TaskbarDark { get; private set; }
    public static ElementTheme Element => HighContrast ? ElementTheme.Default : Dark ? ElementTheme.Dark : ElementTheme.Light;

    public static readonly SolidColorBrush Clear = new(Color.FromArgb(0, 0, 0, 0));
    public static readonly SolidColorBrush Stock = Make(Palette.Stock, Contrast.Window);
    public static readonly SolidColorBrush Sheet = Make(Palette.Sheet, Contrast.Window);
    public static readonly SolidColorBrush Selected = Make(Palette.Selected, Contrast.Window);
    public static readonly SolidColorBrush Track = Make(Palette.Track, Contrast.Window);
    public static readonly SolidColorBrush Segment = Make(Palette.Segment, Contrast.Window);
    public static readonly SolidColorBrush Rule = Make(Palette.Rule, Contrast.WindowText);
    public static readonly SolidColorBrush Edge = Make(Palette.Edge, Contrast.WindowText);
    public static readonly SolidColorBrush Ink = Make(Palette.Ink, Contrast.WindowText);
    public static readonly SolidColorBrush Muted = Make(Palette.Muted, Contrast.WindowText);
    public static readonly SolidColorBrush NavyText = Make(Palette.NavyText, Contrast.HotLight);
    public static readonly SolidColorBrush Warning = Make(Palette.Warning, Contrast.WindowText);
    public static readonly SolidColorBrush Caution = Make(Palette.Caution, Contrast.WindowText);
    public static readonly SolidColorBrush Navy = Make(Palette.Navy, Contrast.Highlight);
    public static readonly SolidColorBrush OnNavy = Make(Palette.OnNavy, Contrast.HighlightText);
    public static readonly SolidColorBrush KnobOn = Make(Palette.KnobOn, Contrast.HighlightText);
    public static readonly SolidColorBrush OffEdge = Make(Palette.OffEdge, Contrast.WindowText);
    public static readonly SolidColorBrush HeroGround = new(), HeroBack = new(), HeroWave = new(), HeroLabel = new();
    public static readonly SolidColorBrush PillInk = new(), PillFill = new();
    public static readonly SolidColorBrush AiPillInk = new(), AiPillFill = new(), WarningTint = new(), CautionTint = new();

    static Level heroLevel, pillLevel, aiLevel;

    static SolidColorBrush Make(Tone tone, Contrast contrast)
    {
        var brush = new SolidColorBrush();
        paint.Add(() => brush.Color = Pick(tone, contrast));
        return brush;
    }

    static Color Pick(Tone tone, Contrast contrast) => HighContrast ? FromSystem(contrast) : Rgb(tone.In(Dark));
    public static Color Rgb(uint hex, double alpha = 1) =>
        Color.FromArgb((byte)Math.Round(alpha * 255), (byte)(hex >> 16), (byte)(hex >> 8), (byte)hex);

    // A COLORREF holds blue, green, red.
    static Color FromSystem(Contrast c)
    {
        var value = Win32.GetSysColor((int)c);
        return Color.FromArgb(255, (byte)value, (byte)(value >> 8), (byte)(value >> 16));
    }

    static Tone ToneOf(Section section) => section switch
    {
        Section.Cpu => Palette.Cpu,
        Section.Gpu => Palette.Gpu,
        Section.Memory or Section.Battery => Palette.Memory,
        Section.Network => Palette.Network,
        Section.Disk => Palette.Disk,
        _ => Palette.Ai,
    };

    static (SolidColorBrush Ink, SolidColorBrush Tint) Of(Section section) => Of(sections, section, ToneOf(section));
    static (SolidColorBrush Ink, SolidColorBrush Tint) MarkOf(Section section) =>
        section == Section.Battery ? Of(marks, section, Palette.Battery) : Of(section);

    static (SolidColorBrush Ink, SolidColorBrush Tint) Of(Dictionary<Section, (SolidColorBrush, SolidColorBrush)> all, Section section, Tone tone)
    {
        if (all.TryGetValue(section, out var known)) return known;
        var tint = new SolidColorBrush();
        void Paint() => tint.Color = HighContrast ? FromSystem(Contrast.Window) : Rgb(tone.In(Dark), Palette.TintAlpha(Dark));
        paint.Add(Paint);
        var ink = Make(tone, Contrast.WindowText);
        ink.Color = Pick(tone, Contrast.WindowText);
        Paint();
        return all[section] = (ink, tint);
    }

    public static SolidColorBrush Colour(Section section) => Of(section).Ink;
    /// <summary>The colour of a section for icons, bars and lines, and the tint behind an icon.</summary>
    public static SolidColorBrush Mark(Section section) => MarkOf(section).Ink;
    public static SolidColorBrush Tint(Section section) => MarkOf(section).Tint;
    /// <summary>The colour of a value: amber when it runs low, red only for a warning.</summary>
    public static SolidColorBrush Value(Level level, SolidColorBrush normal) => level switch
    {
        Level.Warning => Warning,
        Level.Caution => Caution,
        _ => normal,
    };

    /// <summary>The overview has one status pill and the home page one "Right now" sheet: each has its own brushes.</summary>
    public static void SetPill(Level level) { pillLevel = level; PaintLevels(); }
    public static void SetAiPill(Level level) { aiLevel = level; PaintLevels(); }
    public static void SetHero(Level level) { heroLevel = level; PaintLevels(); }

    static void PaintLevels()
    {
        static Color TintOf(Tone tone) => HighContrast ? FromSystem(Contrast.Window) : Rgb(tone.In(Dark), Palette.TintAlpha(Dark));
        static void Pill(Level level, SolidColorBrush ink, SolidColorBrush fill)
        {
            var tone = level switch { Level.Warning => Palette.Warning, Level.Caution => Palette.Caution, _ => Palette.Memory };
            ink.Color = Pick(Palette.OnTint(tone), Contrast.WindowText);
            fill.Color = TintOf(tone);
        }
        Pill(pillLevel, PillInk, PillFill);
        Pill(aiLevel, AiPillInk, AiPillFill);
        WarningTint.Color = TintOf(Palette.Warning);
        CautionTint.Color = TintOf(Palette.Caution);
        var alarm = heroLevel == Level.Warning;
        HeroGround.Color = Pick(alarm ? Palette.AlarmGround : Palette.CalmGround, Contrast.Window);
        HeroBack.Color = Pick(alarm ? Palette.AlarmBack : Palette.CalmBack, Contrast.Window);
        HeroWave.Color = Pick(alarm ? Palette.AlarmWave : Palette.CalmWave, Contrast.Highlight);
        HeroLabel.Color = Pick(alarm ? Palette.AlarmLabel : Palette.CalmLabel, Contrast.WindowText);
    }

    /// <summary>Reads what Windows and the user chose, and sets every brush. The caller sets Element on its windows.</summary>
    public static void Apply(Appearance appearance)
    {
        HighContrast = IsHighContrast();
        TaskbarDark = !ReadsLight("SystemUsesLightTheme", missing: false);
        Dark = appearance switch
        {
            Appearance.Light => false,
            Appearance.Dark => true,
            _ => !ReadsLight("AppsUseLightTheme", missing: true),
        };
        foreach (var one in paint) one();
        PaintLevels();
    }

    static bool ReadsLight(string name, bool missing) =>
        Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", name, null) is int value
            ? value != 0 : missing;

    static unsafe bool IsHighContrast()
    {
        const uint on = 1; // HCF_HIGHCONTRASTON
        var info = new Win32.HighContrast { Size = (uint)sizeof(Win32.HighContrast) };
        return Win32.SystemParametersInfo(Win32.GetHighContrast, info.Size, &info, 0) && (info.Flags & on) != 0;
    }
}
