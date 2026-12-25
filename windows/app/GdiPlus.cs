using System.Runtime.InteropServices;

namespace Heron.App;

/// <summary>Draws text and shapes with soft edges into pixels in memory (blue, green, red, alpha; premultiplied), through
/// GDI+, which every Windows has. The calls are under https://learn.microsoft.com/en-us/windows/win32/gdiplus/-gdiplus-flatapi-flat</summary>
sealed unsafe partial class GdiPlus : IDisposable
{
    public enum Face { Number, Label }

    static readonly nint format = Start();
    static readonly nint[] families = [Family("Cascadia Mono", "Consolas"), Family("Segoe UI", "Tahoma")];

    readonly nint bitmap, graphics;

    // With this the fields above are ready, and GDI+ has started, before the first call.
    static GdiPlus() { }

    static nint Start()
    {
        Check(GdiplusStartup(out _, new StartupInput { Version = 1 }, 0));
        Check(GdipStringFormatGetGenericTypographic(out var shared));
        Check(GdipCloneStringFormat(shared, out var own));
        const int trailingSpaces = 0x800, noWrap = 0x1000, noClip = 0x4000;
        Check(GdipSetStringFormatFlags(own, trailingSpaces | noWrap | noClip));
        return own;
    }

    static nint Family(params string[] names)
    {
        foreach (var name in names) if (GdipCreateFontFamilyFromName(name, 0, out var family) == 0) return family;
        Check(GdipGetGenericFontFamilySansSerif(out var any));
        return any;
    }

    static void Check(int status) { if (status != 0) throw new InvalidOperationException($"GDI+ {status}"); }

    /// <param name="pixels">Memory for width x height x 4 bytes. It stays there until Dispose.</param>
    public GdiPlus(byte* pixels, int width, int height, double scale)
    {
        Check(GdipCreateBitmapFromScan0(width, height, width * 4, 0xE200B, pixels, out bitmap)); // PixelFormat32bppPARGB
        Check(GdipGetImageGraphicsContext(bitmap, out graphics));
        GdipSetSmoothingMode(graphics, 4);
        GdipSetPixelOffsetMode(graphics, 4);
        // Grey edges, not on the pixel grid: that bends letters this small. Coloured edges need a solid ground.
        GdipSetTextRenderingHint(graphics, 4);
        GdipScaleWorldTransform(graphics, (float)scale, (float)scale, 0);
    }

    public void Clear(uint argb) => GdipGraphicsClear(graphics, argb);

    // MARK: Text

    public double Measure(string text, Face face, double size)
    {
        Check(GdipCreateFont(families[(int)face], (float)size, 1, 0, out var font));
        GdipMeasureString(graphics, text, text.Length, font, default, format, out var box, 0, 0);
        GdipDeleteFont(font);
        return box.Width;
    }

    public void Text(string text, Face face, double size, double x, double centre, uint argb)
    {
        Check(GdipCreateFont(families[(int)face], (float)size, 1, 0, out var font));
        GdipMeasureString(graphics, text, text.Length, font, default, format, out var box, 0, 0);
        GdipDeleteFont(font);
        // As shapes: GDI+ bends its own text to the pixels, and letters this small then fill up.
        Check(GdipCreatePath(1, out var path));
        GdipAddPathString(path, text, text.Length, families[(int)face], 1, (float)size, new RectF { X = (float)x, Y = (float)(centre - box.Height / 2) }, format);
        GdipCreateSolidFill(argb, out var brush);
        GdipFillPath(graphics, brush, path);
        GdipDeleteBrush(brush);
        GdipDeletePath(path);
    }

    // MARK: Shapes

    static nint Path(IEnumerable<SvgPath.Step> steps, double x, double y, double scale)
    {
        Check(GdipCreatePath(0, out var path));
        double lastX = 0, lastY = 0;
        float X(double v) => (float)(x + v * scale);
        float Y(double v) => (float)(y + v * scale);
        foreach (var s in steps)
        {
            switch (s.Kind)
            {
                case 'M': GdipStartPathFigure(path); break;
                case 'L': GdipAddPathLine(path, X(lastX), Y(lastY), X(s.X), Y(s.Y)); break;
                case 'C': GdipAddPathBezier(path, X(lastX), Y(lastY), X(s.X1), Y(s.Y1), X(s.X2), Y(s.Y2), X(s.X), Y(s.Y)); break;
                default: GdipClosePathFigure(path); break;
            }
            (lastX, lastY) = (s.X, s.Y);
        }
        return path;
    }

    public void Fill(IEnumerable<SvgPath.Step> steps, double x, double y, double scale, uint argb)
    {
        var path = Path(steps, x, y, scale);
        GdipCreateSolidFill(argb, out var brush);
        GdipFillPath(graphics, brush, path);
        GdipDeleteBrush(brush);
        GdipDeletePath(path);
    }

    public void Stroke(IEnumerable<SvgPath.Step> steps, double x, double y, double scale, double width, uint argb)
    {
        var path = Path(steps, x, y, scale);
        GdipCreatePen1(argb, (float)width, 0, out var pen);
        GdipSetPenLineCap197819(pen, 2, 2, 0);
        GdipSetPenLineJoin(pen, 2);
        GdipDrawPath(graphics, pen, path);
        GdipDeletePen(pen);
        GdipDeletePath(path);
    }

    /// <summary>A rectangle with round corners.</summary>
    public static List<SvgPath.Step> Box(double x, double y, double width, double height, double radius)
    {
        var r = Math.Min(radius, Math.Min(width, height) / 2);
        return SvgPath.Parse(FormattableString.Invariant(
            $"M{x + r:F4} {y:F4}H{x + width - r:F4}A{r:F4} {r:F4} 0 0 1 {x + width:F4} {y + r:F4}V{y + height - r:F4}A{r:F4} {r:F4} 0 0 1 {x + width - r:F4} {y + height:F4}H{x + r:F4}A{r:F4} {r:F4} 0 0 1 {x:F4} {y + height - r:F4}V{y + r:F4}A{r:F4} {r:F4} 0 0 1 {x + r:F4} {y:F4}Z"));
    }

    public void Dispose()
    {
        GdipDeleteGraphics(graphics);
        GdipDisposeImage(bitmap);
    }

    [StructLayout(LayoutKind.Sequential)] struct StartupInput { public uint Version; public nint Callback; public int NoThread, NoCodecs; }
    [StructLayout(LayoutKind.Sequential)] struct RectF { public float X, Y, Width, Height; }

    const string Library = "gdiplus.dll";
    [LibraryImport(Library)] private static partial int GdiplusStartup(out nint token, in StartupInput input, nint output);
    [LibraryImport(Library)] private static partial int GdipCreateBitmapFromScan0(int width, int height, int stride, int format, byte* pixels, out nint bitmap);
    [LibraryImport(Library)] private static partial int GdipDisposeImage(nint image);
    [LibraryImport(Library)] private static partial int GdipGetImageGraphicsContext(nint image, out nint graphics);
    [LibraryImport(Library)] private static partial int GdipDeleteGraphics(nint graphics);
    [LibraryImport(Library)] private static partial int GdipGraphicsClear(nint graphics, uint argb);
    [LibraryImport(Library)] private static partial int GdipSetSmoothingMode(nint graphics, int mode);
    [LibraryImport(Library)] private static partial int GdipSetPixelOffsetMode(nint graphics, int mode);
    [LibraryImport(Library)] private static partial int GdipSetTextRenderingHint(nint graphics, int hint);
    [LibraryImport(Library)] private static partial int GdipScaleWorldTransform(nint graphics, float x, float y, int order);
    [LibraryImport(Library, StringMarshalling = StringMarshalling.Utf16)] private static partial int GdipCreateFontFamilyFromName(string name, nint fonts, out nint family);
    [LibraryImport(Library)] private static partial int GdipGetGenericFontFamilySansSerif(out nint family);
    [LibraryImport(Library)] private static partial int GdipCreateFont(nint family, float size, int style, int unit, out nint font);
    [LibraryImport(Library)] private static partial int GdipDeleteFont(nint font);
    [LibraryImport(Library)] private static partial int GdipStringFormatGetGenericTypographic(out nint format);
    [LibraryImport(Library)] private static partial int GdipCloneStringFormat(nint format, out nint copy);
    [LibraryImport(Library)] private static partial int GdipSetStringFormatFlags(nint format, int flags);
    [LibraryImport(Library, StringMarshalling = StringMarshalling.Utf16)]
    private static partial int GdipMeasureString(nint graphics, string text, int length, nint font, in RectF room, nint format, out RectF box, nint letters, nint lines);
    [LibraryImport(Library, StringMarshalling = StringMarshalling.Utf16)]
    private static partial int GdipAddPathString(nint path, string text, int length, nint family, int style, float size, in RectF room, nint format);
    [LibraryImport(Library)] private static partial int GdipCreateSolidFill(uint argb, out nint brush);
    [LibraryImport(Library)] private static partial int GdipDeleteBrush(nint brush);
    [LibraryImport(Library)] private static partial int GdipCreatePen1(uint argb, float width, int unit, out nint pen);
    [LibraryImport(Library)] private static partial int GdipDeletePen(nint pen);
    [LibraryImport(Library)] private static partial int GdipSetPenLineCap197819(nint pen, int start, int end, int dash);
    [LibraryImport(Library)] private static partial int GdipSetPenLineJoin(nint pen, int join);
    [LibraryImport(Library)] private static partial int GdipCreatePath(int fill, out nint path);
    [LibraryImport(Library)] private static partial int GdipDeletePath(nint path);
    [LibraryImport(Library)] private static partial int GdipStartPathFigure(nint path);
    [LibraryImport(Library)] private static partial int GdipClosePathFigure(nint path);
    [LibraryImport(Library)] private static partial int GdipAddPathLine(nint path, float x1, float y1, float x2, float y2);
    [LibraryImport(Library)] private static partial int GdipAddPathBezier(nint path, float x1, float y1, float x2, float y2, float x3, float y3, float x4, float y4);
    [LibraryImport(Library)] private static partial int GdipFillPath(nint graphics, nint brush, nint path);
    [LibraryImport(Library)] private static partial int GdipDrawPath(nint graphics, nint pen, nint path);
}
