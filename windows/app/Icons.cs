using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Path = Microsoft.UI.Xaml.Shapes.Path;

namespace Heron.App;

/// <summary>The line icons, in a 24 x 24 square with lines 1.8 wide.</summary>
static class Icons
{
    // The icons of the Mac: HeronIcon in Icons.swift.
    public const string Home = "M4 5h7v6H4zM13 5h7v6h-7zM4 13h7v6H4zM13 13h7v6h-7z";
    /// <summary>The menu bar of the Mac, at the foot of the screen.</summary>
    public const string Tray = "M3 14.5h18v4H3zM15 16.5h3M3 6.5h18M3 10.5h11";
    public const string Bell = "M6 16v-5a6 6 0 0 1 12 0v5l1.5 2h-15zM10 20.5h4";
    public const string Gear = "M12 8.5a3.5 3.5 0 1 0 0 7a3.5 3.5 0 1 0 0-7M12 2.5v3M12 18.5v3M2.5 12h3M18.5 12h3M5.3 5.3l2.1 2.1M16.6 16.6l2.1 2.1M5.3 18.7l2.1-2.1M16.6 7.4l2.1-2.1";
    public const string Info = "M3.5 12a8.5 8.5 0 1 0 17 0a8.5 8.5 0 1 0-17 0M12 11v5M12 7.8v.2";
    public const string Refresh = "M20 12a8 8 0 1 1-2.3-5.6M20 4v4.5h-4.5";
    public const string Search = "M10.5 17a6.5 6.5 0 1 0 0-13a6.5 6.5 0 1 0 0 13M15.5 15.5 20 20";
    public const string Sidebar = "M3 5h18v14H3zM9 5v14";
    public const string ViewOptions = "M4 7h9M17 7h3M4 17h3M11 17h9M15 5v4M9 15v4";
    public const string PopUp = "M8 9.5L12 5.5l4 4M8 14.5l4 4 4-4";
    public const string Plus = "M12 5v14M5 12h14";
    public const string Minus = "M5 12h14";
    public const string Check = "M5 12.6l4.6 4.4L19 7";
    public const string Alert = "M12 4L2.5 20h19zM12 10v4.5M12 17.3v.2";
    public const string Grip = "M9 6h.01M15 6h.01M9 12h.01M15 12h.01M9 18h.01M15 18h.01";
    public const string ChevronRight = "M9 6l6 6-6 6";
    public const string ChevronUp = "M4 15l8-8 8 8";

    public static string Of(Section section) => section switch
    {
        Section.Cpu => "M8 6h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-8a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2zM10.5 9.5h3a1 1 0 0 1 1 1v3a1 1 0 0 1-1 1h-3a1 1 0 0 1-1-1v-3a1 1 0 0 1 1-1zM9 2.5v3M15 2.5v3M9 18.5v3M15 18.5v3M2.5 9h3M2.5 15h3M18.5 9h3M18.5 15h3",
        Section.Gpu => "M5 6h14a2.5 2.5 0 0 1 2.5 2.5v7a2.5 2.5 0 0 1-2.5 2.5h-14a2.5 2.5 0 0 1-2.5-2.5v-7a2.5 2.5 0 0 1 2.5-2.5zM12.5 12a3 3 0 1 0 6 0a3 3 0 1 0-6 0M6 10h4M6 14h4",
        Section.Memory => "M4 7h16a1.5 1.5 0 0 1 1.5 1.5v6a1.5 1.5 0 0 1-1.5 1.5h-16a1.5 1.5 0 0 1-1.5-1.5v-6a1.5 1.5 0 0 1 1.5-1.5zM6.5 10.5v2M10 10.5v2M14 10.5v2M17.5 10.5v2M5.5 16v2.5M18.5 16v2.5",
        Section.Network => "M8 19V5M8 5 4.5 8.5M8 5l3.5 3.5M16 5v14M16 19l-3.5-3.5M16 19l3.5-3.5",
        Section.Disk => "M6 5h12a3 3 0 0 1 3 3v8a3 3 0 0 1-3 3h-12a3 3 0 0 1-3-3v-8a3 3 0 0 1 3-3zM3 13h18M16.4 16a0.6 0.6 0 1 0 1.2 0a0.6 0.6 0 1 0-1.2 0",
        Section.Battery => "M2.5 7.5h16v9h-16zM21 10.5v3M5 10h7v4H5z",
        _ => "M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8zM18.5 15.5l.7 2 2 .7-2 .7-.7 2-.7-2-2-.7 2-.7z",
    };

    public static string Of(PageId page) => page.Section is { } section ? Of(section) : page == PageId.Home ? Home : page == PageId.General ? Gear
        : page == PageId.Taskbar ? Tray : page == PageId.Alerts ? Bell : page == PageId.Accounts ? Of(Section.Ai)
        : page == PageId.Updates ? Refresh : Info;

    /// <summary>XAML's own reader of path data. A geometry belongs to one shape, so each shape gets its own.</summary>
    static Geometry Parse(string data) => (Geometry)XamlBindingHelper.ConvertValue(typeof(Geometry), data);

    static Path Shape(string data, double scale) =>
        new() { Data = Parse(data), RenderTransform = new ScaleTransform { ScaleX = scale, ScaleY = scale } };

    static Path Line(string data, double scale, Brush brush, double width)
    {
        var path = Shape(data, scale);
        path.Stroke = brush;
        path.StrokeThickness = width;
        path.StrokeStartLineCap = path.StrokeEndLineCap = PenLineCap.Round;
        path.StrokeLineJoin = PenLineJoin.Round;
        return path;
    }

    static Canvas Square(double size, params UIElement[] shapes)
    {
        var canvas = new Canvas { Width = size, Height = size, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        foreach (var shape in shapes) canvas.Children.Add(shape);
        return canvas;
    }

    public static FrameworkElement Icon(string data, double size, Brush brush) => Square(size, Line(data, size / 24, brush, 1.8 * Math.Max(1, size / 24)));

    /// <summary>The coloured square with a section's icon.</summary>
    public static FrameworkElement Tile(Section section, double size = 26) => Square(Of(section), Theme.Mark(section), Theme.Tint(section), size);

    /// <summary>The square of something that needs a look: red, or amber when it can wait.</summary>
    public static FrameworkElement Warns(Level level, double size = 26) =>
        level == Level.Warning ? Square(Alert, Theme.Warning, Theme.WarningTint, size) : Square(Alert, Theme.Caution, Theme.CautionTint, size);

    static Border Square(string icon, Brush ink, Brush tint, double size) => new()
    {
        Width = size, Height = size, CornerRadius = new(size / 4), Background = tint, Child = Icon(icon, Math.Round(size * 0.6), ink),
    };

    /// <summary>The mark of a provider in the colour of the text.</summary>
    public static FrameworkElement Provider(Provider provider, double size)
    {
        var mark = Shape("F0 " + ProviderMarks.Data(provider), size / 24);
        mark.Fill = Theme.Ink;
        return Square(size, mark);
    }

    /// <summary>The app's mark on its midnight tile. Its colours are the same in both modes.</summary>
    public static FrameworkElement Mark(double size)
    {
        var s = HeronShape.Icon;
        var scale = size / 100;
        Path Fill(string data, uint hex) { var p = Shape(data, scale); p.Fill = Fixed(hex); return p; }
        FrameworkElement Dot(double x, double y, double radius, uint hex)
        {
            var dot = new Microsoft.UI.Xaml.Shapes.Ellipse { Width = 2 * radius * scale, Height = 2 * radius * scale, Fill = Fixed(hex) };
            Canvas.SetLeft(dot, (x - radius) * scale);
            Canvas.SetTop(dot, (y - radius) * scale);
            return dot;
        }
        var track = Line(HeronShape.ArcData(s, HeronShape.To), scale, Fixed(Palette.Paper), s.Stroke);
        track.Opacity = 0.18;
        var eye = HeronShape.Eye(s);
        return new Border
        {
            Width = size,
            Height = size,
            CornerRadius = new(size * 0.24),
            Background = Fixed(Palette.MarkNavy),
            Child = Square(size, track, Line(HeronShape.ArcData(s, HeronShape.Needle), scale, Fixed(Palette.Coral), s.Stroke),
                Fill(HeronShape.BeakData(s), Palette.CoralFold), Fill(HeronShape.UpperBeakData(s), Palette.Coral),
                Dot(HeronShape.CenterX, HeronShape.CenterY, s.Head, Palette.Paper), Dot(eye.X, eye.Y, 1.8, Palette.MarkNavy)),
        };
    }

    /// <summary>The one-colour glyph, as in the tray.</summary>
    public static FrameworkElement Glyph(double size, Brush brush)
    {
        var s = HeronShape.Glyph;
        var scale = size / 100;
        var track = Line(HeronShape.ArcData(s, HeronShape.To), scale, brush, s.Stroke);
        track.Opacity = HeronShape.TrackOpacity;
        var beak = Shape(HeronShape.BeakData(s), scale);
        beak.Fill = brush;
        var head = new Microsoft.UI.Xaml.Shapes.Ellipse { Width = 2 * s.Head * scale, Height = 2 * s.Head * scale, Fill = brush };
        Canvas.SetLeft(head, (HeronShape.CenterX - s.Head) * scale);
        Canvas.SetTop(head, (HeronShape.CenterY - s.Head) * scale);
        return Square(size, track, Line(HeronShape.ArcData(s, HeronShape.Needle), scale, brush, s.Stroke), beak, head);
    }

    static SolidColorBrush Fixed(uint hex) => new(Theme.Rgb(hex));
}
