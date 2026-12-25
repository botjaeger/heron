namespace Heron.Core;

/// <summary>A rectangle in screen pixels.</summary>
public readonly record struct Box(double X, double Y, double Width, double Height)
{
    public double Right => X + Width;
    public double Bottom => Y + Height;
}

/// <summary>Where the overview and the panel beside it open. Screen rectangles are in pixels; sizes of
/// the surfaces are in the units of the design, and the scale (1 to 2 and more) makes them pixels.</summary>
public static class Placement
{
    /// <summary>The space between the overview and the edge, and between the two surfaces.</summary>
    private const double Side = 16, Gap = 12;

    /// <summary>Beside the taskbar, at the icon.</summary>
    /// <param name="icon">The tray icon, on the same screen.</param>
    /// <param name="screen">The whole screen.</param>
    /// <param name="work">The screen without the taskbar.</param>
    public static Box Overview(Box icon, Box screen, Box work, double width, double height, double scale)
    {
        var w = Math.Min(width * scale, work.Width);
        var h = Math.Min(height * scale, work.Height - 2 * Gap * scale);
        double centerX = icon.X + icon.Width / 2, centerY = icon.Y + icon.Height / 2;
        var (x, y) = Edge(icon, screen, work) switch
        {
            Taskbar.Top => (centerX - w / 2, work.Y + Gap * scale),
            Taskbar.Left => (work.X + Gap * scale, centerY - h / 2),
            Taskbar.Right => (work.Right - Gap * scale - w, centerY - h / 2),
            _ => (centerX - w / 2, work.Bottom - Gap * scale - h),
        };
        return new(Inside(x, w, work.X, work.Right, Side * scale), Inside(y, h, work.Y, work.Bottom, Gap * scale), w, h);
    }

    /// <summary>Beside the overview, its top at the card; on the other side when there is no room.</summary>
    /// <param name="cardTop">The top of the card on the screen.</param>
    public static Box Panel(Box overview, double cardTop, Box work, double width, double height, double scale)
    {
        var gap = Gap * scale;
        double left = overview.X - work.X - gap, right = work.Right - overview.Right - gap;
        var w = width * scale;
        var onLeft = left >= w || left >= right;
        w = Math.Min(w, Math.Max(0, onLeft ? left : right));
        var h = Math.Min(height * scale, work.Height - 2 * gap);
        return new(onLeft ? overview.X - gap - w : overview.Right + gap, Inside(cardTop, h, work.Y, work.Bottom, gap), w, h);
    }

    /// <summary>The strip: right beside the tray, as high as the taskbar. Null when it has no room, and when the taskbar hides or stands upright.</summary>
    /// <param name="used">The right end of the app buttons.</param>
    /// <param name="tray">The left end of the tray.</param>
    /// <param name="width">In pixels.</param>
    public static Box? Strip(Box taskbar, Box screen, double used, double tray, double width, double scale)
    {
        if (width <= 0 || taskbar.Width <= taskbar.Height || taskbar.Y < screen.Y - 1 || taskbar.Bottom > screen.Bottom + 1) return null;
        var x = tray - Gap / 2 * scale - width;
        return x < used + Gap * scale ? null : new(x, taskbar.Y, width, taskbar.Height);
    }

    private enum Taskbar { Bottom, Top, Left, Right }

    private static Taskbar Edge(Box icon, Box screen, Box work)
    {
        if (work.Bottom < screen.Bottom) return Taskbar.Bottom;
        if (work.Y > screen.Y) return Taskbar.Top;
        if (work.X > screen.X) return Taskbar.Left;
        if (work.Right < screen.Right) return Taskbar.Right;
        // A taskbar that hides takes no room: the icon is at its edge.
        double down = screen.Bottom - icon.Bottom, up = icon.Y - screen.Y, left = icon.X - screen.X, right = screen.Right - icon.Right;
        var nearest = Math.Min(Math.Min(down, up), Math.Min(left, right));
        return nearest == down ? Taskbar.Bottom : nearest == up ? Taskbar.Top : nearest == left ? Taskbar.Left : Taskbar.Right;
    }

    private static double Inside(double start, double size, double low, double high, double margin)
    {
        margin = Math.Min(margin, Math.Max(0, (high - low - size) / 2));
        return Math.Clamp(start, low + margin, high - margin - size);
    }
}
