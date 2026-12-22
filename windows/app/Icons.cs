using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Path = Microsoft.UI.Xaml.Shapes.Path;

namespace Heron.App;

/// <summary>The line icons, in a 24 x 24 square with lines 2 wide.</summary>
static class Icons
{
    public const string Home = "M4 4h16v4H4zM4 10h16v4H4zM4 16h16v4H4z";
    public const string Tray = "M3 5h18v14H3zM3 15h18M16 17h2";
    public const string Bell = "M6 16V11a6 6 0 0 1 12 0v5l2 2H4zM10 21h4";
    public const string Gear = "M12 8a4 4 0 1 0 0 8 4 4 0 0 0 0-8zM12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M5 19l2-2M17 7l2-2";
    public const string ChevronRight = "M9 6l6 6-6 6";
    public const string ChevronUp = "M4 15l8-8 8 8";

    public static string Of(Section section) => section switch
    {
        Section.Cpu => "M8 6h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2zM10 10h4v4h-4zM9 2v4M15 2v4M9 18v4M15 18v4M2 9h4M2 15h4M18 9h4M18 15h4",
        Section.Gpu => "M4 5h16a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2zM8 21h8M12 17v4M6 13l4-4 3 3 5-5",
        Section.Memory => "M3.5 7h17A1.5 1.5 0 0 1 22 8.5v7a1.5 1.5 0 0 1-1.5 1.5h-17A1.5 1.5 0 0 1 2 15.5v-7A1.5 1.5 0 0 1 3.5 7zM6 11v2M10 11v2M14 11v2M18 11v2M5 17v3M19 17v3",
        Section.Network => "M8 20V5M4 9l4-4 4 4M16 4v15M12 15l4 4 4-4",
        Section.Disk => "M4 13h16a2 2 0 0 1 2 2v4a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2v-4a2 2 0 0 1 2-2zM5 13l2.5-8h9L19 13M6 17h.01M10 17h.01",
        Section.Battery => "M4 7h13a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V9a2 2 0 0 1 2-2zM22 11v2M6 10v4M9.5 10v4",
        _ => "M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8zM19 16v4M17 18h4",
    };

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

    public static FrameworkElement Icon(string data, double size, Brush brush) => Square(size, Line(data, size / 24, brush, 2));

    /// <summary>The coloured square with a section's icon.</summary>
    public static FrameworkElement Tile(Section section) => new Border
    {
        Width = 28,
        Height = 28,
        CornerRadius = new(7),
        Background = Theme.Tint(section),
        Child = Icon(Of(section), 16, Theme.Colour(section)),
    };

    /// <summary>The app's mark on its paper tile. Its colours are the same in both modes.</summary>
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
        var track = Line(HeronShape.ArcData(s, HeronShape.To), scale, Fixed(Palette.MarkNavy), s.Stroke);
        track.Opacity = 0.12;
        var eye = HeronShape.Eye(s);
        return new Border
        {
            Width = size,
            Height = size,
            CornerRadius = new(size * 0.24),
            Background = Fixed(Palette.Paper),
            BorderBrush = Fixed(Palette.PaperEdge),
            BorderThickness = new(1),
            Child = Square(size, track, Line(HeronShape.ArcData(s, HeronShape.Needle), scale, Fixed(Palette.Coral), s.Stroke),
                Fill(HeronShape.BeakData(s), Palette.CoralFold), Fill(HeronShape.UpperBeakData(s), Palette.Coral),
                Dot(HeronShape.CenterX, HeronShape.CenterY, s.Head, Palette.MarkNavy), Dot(eye.X, eye.Y, 1.8, Palette.Paper)),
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
