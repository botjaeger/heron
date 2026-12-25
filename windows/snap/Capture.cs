using System.Runtime.InteropServices;
using Heron.App;

namespace Heron.Snap;

/// <summary>The picture that Windows has of a window, also of one outside the screen. RenderTargetBitmap of WinUI is no
/// choice: it draws no shadow, and a line across a filled curve that the window does not have.</summary>
static unsafe partial class Capture
{
    const uint ClientOnly = 1, FullContent = 2; // PW_CLIENTONLY, PW_RENDERFULLCONTENT

    /// <summary>Blue, green, red and one unused byte for each pixel, the top row first.</summary>
    public static (byte[] Pixels, int Width, int Height) Take(nint window)
    {
        if (!GetClientRect(window, out var size) || size.Right <= 0 || size.Bottom <= 0) throw new InvalidOperationException("the window has no size");
        var context = CreateCompatibleDC(0);
        // BITMAPINFOHEADER. A negative height puts the top row first.
        var header = stackalloc int[10] { 40, size.Right, -size.Bottom, 1 | 32 << 16, 0, 0, 0, 0, 0, 0 };
        var bitmap = CreateDIBSection(context, header, 0, out var bits, 0, 0);
        try
        {
            if (bitmap == 0) throw new InvalidOperationException("no bitmap");
            var before = SelectObject(context, bitmap);
            var drawn = PrintWindow(window, context, ClientOnly | FullContent);
            GdiFlush();
            var pixels = new Span<byte>(bits, size.Right * size.Bottom * 4).ToArray();
            SelectObject(context, before);
            return drawn ? (pixels, size.Right, size.Bottom) : throw new InvalidOperationException("Windows did not draw the window");
        }
        finally
        {
            DeleteObject(bitmap);
            DeleteDC(context);
        }
    }

    [LibraryImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool GetClientRect(nint window, out NativeRect rect);
    [LibraryImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool PrintWindow(nint window, nint context, uint flags);
    [LibraryImport("gdi32.dll")] private static partial nint CreateCompatibleDC(nint context);
    [LibraryImport("gdi32.dll")] private static partial nint CreateDIBSection(nint context, int* header, uint usage, out void* bits, nint section, uint offset);
    [LibraryImport("gdi32.dll")] private static partial nint SelectObject(nint context, nint item);
    [LibraryImport("gdi32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool DeleteObject(nint item);
    [LibraryImport("gdi32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool DeleteDC(nint context);
    [LibraryImport("gdi32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool GdiFlush();
}