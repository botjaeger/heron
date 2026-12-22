using System.Runtime.InteropServices;
using Heron.Core;

namespace Heron.App;

/// <summary>Heron's one icon beside the clock: the glyph or a number, red for a warning.</summary>
sealed unsafe class TaskbarIcon(MessageWindow window) : IDisposable
{
    const uint Id = 1;
    const uint Add = 0, Modify = 1, Delete = 2, SetVersion = 4;
    const uint HasMessage = 1, HasIcon = 2, HasTip = 4, HasInfo = 0x10, ShowTip = 0x80;

    nint icon;
    bool added;
    (string? Text, uint Colour, int Size) drawn;
    string tip = "";

    /// <summary>The place of the icon on the screen. When Windows does not tell it, the corner with the clock.</summary>
    public NativeRect Rect
    {
        get
        {
            var identifier = new Win32.NotifyIconIdentifier { Size = (uint)sizeof(Win32.NotifyIconIdentifier), Window = window.Handle, Id = Id };
            if (Win32.NotifyIconGetRect(identifier, out var rect) == 0 && rect.Right > rect.Left) return rect;
            // The first screen starts at 0, 0.
            var info = new MonitorInfo { Size = (uint)sizeof(MonitorInfo) };
            Win32.GetMonitorInfo(Win32.MonitorFromRect(default, Win32.NearestMonitor), ref info);
            return new() { Left = info.Work.Right - 1, Top = info.Monitor.Bottom - 1, Right = info.Work.Right, Bottom = info.Monitor.Bottom };
        }
    }

    Win32.NotifyIconData Data(uint flags) => new()
    {
        Size = (uint)sizeof(Win32.NotifyIconData), Window = window.Handle, Id = Id, Flags = flags,
        CallbackMessage = MessageWindow.TrayMessage, Icon = icon, Version = 4,
    };

    public void Update(Tray tray)
    {
        var colour = (tray.Level == Level.Warning ? Palette.Warning : Palette.Ink).In(Theme.TaskbarDark);
        var taskbar = Win32.FindWindow("Shell_TrayWnd", null);
        var dpi = taskbar != 0 ? Win32.GetDpiForWindow(taskbar) : 0;
        var wanted = (tray.Text, colour, Math.Max(16, Win32.GetSystemMetricsForDpi(Win32.SmallIconWidth, dpi == 0 ? 96 : dpi)));
        if (added && wanted == drawn && tip == tray.Tooltip) return;
        var old = icon;
        if (icon == 0 || wanted != drawn)
        {
            var next = Draw(wanted.Text, wanted.colour, wanted.Item3);
            if (next != 0) icon = next;
        }
        (drawn, tip) = (wanted, tray.Tooltip);
        Put();
        // Windows has its own copy now.
        if (old != 0 && old != icon) Win32.DestroyIcon(old);
    }

    /// <summary>The taskbar started again and has lost every icon.</summary>
    public void PutBack() { added = false; Put(); }

    /// <summary>Adds the icon when it is not there, else changes it. There is never a second one: the window and the number name it.</summary>
    void Put()
    {
        if (icon == 0) return;
        var data = Data(HasMessage | HasIcon | HasTip | ShowTip);
        Copy(tip, data.Tip, 128);
        if (added && Win32.NotifyIcon(Modify, data)) return;
        // At sign-in the taskbar can be too slow to answer, but it has the icon: then a change works.
        added = Win32.NotifyIcon(Add, data) || Win32.NotifyIcon(Modify, data);
        if (added) Win32.NotifyIcon(SetVersion, data);
    }

    /// <summary>A notification from the icon, for a PC on which the app notifications do not work.</summary>
    public void Say(string title, string body)
    {
        var data = Data(HasInfo);
        Copy(title, data.InfoTitle, 64);
        Copy(body, data.Info, 256);
        Win32.NotifyIcon(Modify, data);
    }

    static void Copy(string text, char* target, int size)
    {
        var length = Math.Min(text.Length, size - 1);
        text.AsSpan(0, length).CopyTo(new Span<char>(target, size));
        target[length] = '\0';
    }

    // MARK: Drawing

    static nint Draw(string? text, uint colour, int size)
    {
        var coverage = text is null ? HeronShape.GlyphCoverage(size) : NumberCoverage(text, size);
        var pixels = HeronShape.Pixels(coverage, colour);
        if (Bitmap(size, out var bits) is not (not 0 and var picture)) return 0;
        Marshal.Copy(pixels, 0, (nint)bits, pixels.Length);
        // The alpha decides, but an icon needs a mask too. Its rows are padded to 16 bits.
        var empty = new byte[(size + 15) / 16 * 2 * size];
        nint mask;
        fixed (byte* start = empty) mask = Win32.CreateBitmap(size, size, 1, 1, start);
        var icon = Win32.CreateIconIndirect(new Win32.IconInfo { IsIcon = 1, Mask = mask, Colour = picture });
        Win32.DeleteObject(picture);
        Win32.DeleteObject(mask);
        return icon;
    }

    static nint Bitmap(int size, out byte* bits) => Win32.CreateDIBSection(0, new Win32.BitmapHeader
    {
        // A height below zero puts the first row at the top.
        Size = (uint)sizeof(Win32.BitmapHeader), Width = size, Height = -size, Planes = 1, BitCount = 32,
    }, 0, out bits, 0, 0);

    /// <summary>White text on black: how white a pixel is, is how much of it the text covers.</summary>
    static byte[] NumberCoverage(string text, int size)
    {
        var coverage = new byte[size * size];
        var context = Win32.CreateCompatibleDC(0);
        var picture = Bitmap(size, out var bits);
        if (context == 0 || picture == 0) return coverage;
        var oldPicture = Win32.SelectObject(context, picture);
        nint font = 0, oldFont = 0;
        NativePoint extent = default;
        // The largest size that fits the width: "100" is smaller than "45".
        for (var height = size; height > 5; height--)
        {
            if (font != 0) { Win32.SelectObject(context, oldFont); Win32.DeleteObject(font); }
            font = Win32.CreateFont(-height, 0, 0, 0, 700, 0, 0, 0, 1, 0, 0, Win32.Antialiased, 0, "Segoe UI");
            oldFont = Win32.SelectObject(context, font);
            // The digits are about 0.7 of the size of the font high.
            if (Win32.GetTextExtentPoint32(context, text, text.Length, out extent) && extent.X <= size && height * 0.72 <= size) break;
        }
        Win32.SetTextColor(context, Win32.White);
        Win32.SetBkMode(context, 1); // TRANSPARENT
        Win32.TextOut(context, (size - extent.X) / 2, (size - extent.Y) / 2, text, text.Length);
        Win32.GdiFlush();
        for (var i = 0; i < coverage.Length; i++) coverage[i] = bits[i * 4 + 1];
        Win32.SelectObject(context, oldFont);
        Win32.DeleteObject(font);
        Win32.SelectObject(context, oldPicture);
        Win32.DeleteObject(picture);
        Win32.DeleteDC(context);
        return coverage;
    }

    public void Dispose()
    {
        if (added) Win32.NotifyIcon(Delete, Data(0));
        added = false;
        if (icon != 0) Win32.DestroyIcon(icon);
        icon = 0;
    }
}
