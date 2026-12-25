using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Heron.Core;
using Microsoft.UI.Dispatching;
using Microsoft.Win32;

namespace Heron.App;

/// <summary>The live items on the taskbar, left of the tray icons. Windows has no place for them, so this is a window of
/// Heron's own above the taskbar: it changes nothing in Explorer. It hides when the taskbar hides or has no room, and
/// while an app fills the screen. The tray icon is always there.</summary>
/// <remarks>Never a child of the taskbar (SetParent): Start would not cover it then, but Windows joins the two programs,
/// and a Heron that hangs made Windows end Explorer.</remarks>
sealed unsafe class StripWindow : IDisposable
{
    const string ClassName = "app.heron.windows.strip";
    const uint MouseActivate = 0x21, LeftUp = 0x202, RightUp = 0x205;
    const nint DoNotActivate = 3;

    static StripWindow? current;

    readonly DispatcherQueue queue = DispatcherQueue.GetForCurrentThread();
    readonly DispatcherQueueTimer timer;
    readonly nint window;
    nint frontHook, moveHook, taskbar, tray, apps;
    Strip? strip;
    string? drawn;
    double width;
    Box? place;
    bool shown, waiting;

    public event Action? Pressed;
    public event Action<NativePoint>? MenuWanted;

    /// <summary>There are items, but the taskbar has no room for them.</summary>
    public bool NoRoom { get; private set; }

    public StripWindow()
    {
        current = this;
        var instance = Win32.GetModuleHandle(null);
        fixed (char* name = ClassName)
            Win32.RegisterClassEx(new Win32.WindowClass
            {
                Size = (uint)sizeof(Win32.WindowClass), Procedure = &Procedure, Instance = instance, ClassName = name, Cursor = Win32.LoadCursor(0, Win32.Arrow),
            });
        window = Win32.CreateWindowEx(Win32.StyleLayered | Win32.StyleNoActivate | Win32.StyleTopmost | (uint)Win32.StyleToolWindow,
            ClassName, "Heron", Win32.StylePopup, 0, 0, 0, 0, 0, 0, instance, 0);
        if (window == 0) throw new InvalidOperationException($"No window for the strip: {Marshal.GetLastPInvokeError()}");
        Privacy.Cover(window);
        timer = queue.CreateTimer();
        // For what sends no event: a page that fills the screen, and a taskbar that came in front of the strip.
        timer.Interval = TimeSpan.FromSeconds(1);
        timer.Tick += (_, _) => Place();
    }

    public void Update(Strip next)
    {
        var before = strip?.Spoken;
        strip = next;
        if (next.Parts.Count == 0) { Stop(); return; }
        if (before != next.Spoken) Win32.SetWindowText(window, $"Heron: {next.Spoken}");
        if (!timer.IsRunning) { timer.Start(); Watch(); }
        Place();
    }

    /// <summary>Explorer started again: its windows are new ones.</summary>
    public void Restarted()
    {
        if (!timer.IsRunning) return;
        Unwatch();
        Watch();
        Place();
    }

    void Watch()
    {
        taskbar = Win32.FindWindow("Shell_TrayWnd", null);
        // With no parent these two would be looked for on the whole desktop.
        tray = taskbar == 0 ? 0 : Win32.FindWindowEx(taskbar, 0, "TrayNotifyWnd", null);
        var bar = taskbar == 0 ? 0 : Win32.FindWindowEx(taskbar, 0, "ReBarWindow32", null);
        apps = bar == 0 ? 0 : Win32.FindWindowEx(bar, 0, "MSTaskSwWClass", null);
        frontHook = Win32.SetWinEventHook(Win32.EventForeground, Win32.EventForeground, 0, &Happened, 0, 0, 0);
        if (taskbar == 0) return;
        var thread = Win32.GetWindowThreadProcessId(taskbar, out var process);
        moveHook = Win32.SetWinEventHook(Win32.EventLocationChange, Win32.EventLocationChange, 0, &Happened, process, thread, 0);
    }

    void Unwatch()
    {
        foreach (var hook in (nint[])[frontHook, moveHook]) if (hook != 0) Win32.UnhookWinEvent(hook);
        frontHook = moveHook = 0;
    }

    void Stop()
    {
        NoRoom = false;
        Hide();
        if (!timer.IsRunning) return;
        timer.Stop();
        Unwatch();
    }

    void Hide()
    {
        if (shown) Win32.ShowWindow(window, 0);
        shown = false;
    }
    static Box ToBox(NativeRect r) => new(r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top);

    void Place()
    {
        if (strip is not { Parts.Count: > 0 }) return;
        NoRoom = false;
        // Right after its start Explorer has a taskbar with no tray in it.
        if (!Win32.IsWindow(taskbar) || !Win32.IsWindow(tray)) { Unwatch(); Watch(); }
        if (tray == 0 || !Win32.IsWindowVisible(taskbar) || !Win32.GetWindowRect(taskbar, out var bar) || !Win32.GetWindowRect(tray, out var right)) { Hide(); return; }
        var monitor = Win32.MonitorFromRect(bar, Win32.NearestMonitor);
        var info = new MonitorInfo { Size = (uint)sizeof(MonitorInfo) };
        Win32.GetMonitorInfo(monitor, ref info);
        if (IsCovered(monitor)) { Hide(); return; }

        var scale = Math.Max(96, Win32.GetDpiForWindow(taskbar)) / 96.0;
        var height = bar.Bottom - bar.Top;
        var wanted = $"{Theme.TaskbarDark} {scale} {height} {strip.Key}";
        var changed = wanted != drawn;
        if (changed) (width, drawn) = (Math.Ceiling(StripPicture.Width(strip, Theme.TaskbarDark, scale) * scale), wanted);
        double used = apps != 0 && Win32.GetWindowRect(apps, out var buttons) ? buttons.Right : bar.Left;
        var (box, screen) = (ToBox(bar), ToBox(info.Monitor));
        if (Placement.Strip(box, screen, used, right.Left - Widgets() * scale, width, scale) is not { } to)
        {
            // A taskbar that hides is below the screen: then room is not the reason.
            NoRoom = box.Bottom <= screen.Bottom + 1;
            // What is drawn is old when the room comes back.
            place = null;
            Hide();
            return;
        }
        if (changed || place != to) Draw(to, scale);
        place = to;
        if (!shown) Win32.ShowWindow(window, 4); // SW_SHOWNOACTIVATE
        shown = true;
        if (IsBehind()) Win32.SetWindowPos(window, -1, 0, 0, 0, 0, Win32.OnlyOrder);
    }
    void Draw(Box to, double scale)
    {
        int w = (int)to.Width, h = (int)to.Height;
        var context = Win32.CreateCompatibleDC(0);
        var picture = Win32.CreateDIBSection(0, new Win32.BitmapHeader
        {
            Size = (uint)sizeof(Win32.BitmapHeader), Width = w, Height = -h, Planes = 1, BitCount = 32,
        }, 0, out var bits, 0, 0);
        if (picture != 0)
        {
            // A click goes through a pixel with no alpha: the least alpha there is keeps it.
            StripPicture.Draw(bits, w, h, scale, strip!, Theme.TaskbarDark, 1u << 24);
            var before = Win32.SelectObject(context, picture);
            Win32.UpdateLayeredWindow(window, 0, new NativePoint { X = (int)Math.Round(to.X), Y = (int)to.Y }, new NativePoint { X = w, Y = h }, context, default, 0,
                new Win32.Blend { Alpha = 255, Format = 1 }, 2);
            Win32.SelectObject(context, before);
            Win32.DeleteObject(picture);
        }
        Win32.DeleteDC(context);
    }

    /// <summary>With the app buttons on the left, Windows 11 puts the widgets beside the tray and tells nobody how wide they are.</summary>
    static double Widgets() =>
        Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced", "TaskbarAl", null) is 0 ? 160 : 0;

    /// <summary>An app fills the screen of the taskbar: a game, a film, a presentation.</summary>
    static bool IsCovered(nint monitor)
    {
        const int busy = 2, game = 3, presentation = 4;
        return Win32.QueryUserNotificationState(out var state) == 0 && state is busy or game or presentation
            && Win32.GetForegroundWindow() is not 0 and var front && Win32.GetWindowRect(front, out var rect) && Win32.MonitorFromRect(rect, Win32.NearestMonitor) == monitor;
    }

    /// <summary>The taskbar is above the strip: it comes to the front with a click on it.</summary>
    bool IsBehind()
    {
        const uint above = 3; // GW_HWNDPREV
        var one = window;
        for (var i = 0; i < 200 && (one = Win32.GetWindow(one, above)) != 0; i++) if (one == taskbar) return true;
        return false;
    }

    // Both run on this thread, from its message loop. No exception may go back into Windows: the work runs from the queue.
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    static void Happened(nint hook, uint happened, nint window, int item, int child, uint thread, uint time)
    {
        if (current is not { waiting: false } strip) return;
        if (happened == Win32.EventLocationChange && (item != 0 || window != strip.taskbar && window != strip.tray && window != strip.apps)) return;
        strip.waiting = true;
        strip.queue.Later(() => { strip.waiting = false; if (strip.timer.IsRunning) strip.Place(); });
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    static nint Procedure(nint window, uint message, nuint wParam, nint lParam)
    {
        if (current is { } strip)
        {
            switch (message)
            {
                // The overview keeps the focus, so a second click can close it.
                case MouseActivate: return DoNotActivate;
                case LeftUp: strip.queue.Later(() => strip.Pressed?.Invoke()); break;
                case RightUp:
                    Win32.GetCursorPos(out var at);
                    strip.queue.Later(() => strip.MenuWanted?.Invoke(at));
                    break;
            }
        }
        return Win32.DefWindowProc(window, message, wParam, lParam);
    }

    public void Dispose()
    {
        if (current is null) return;
        Stop();
        current = null;
        Win32.DestroyWindow(window);
    }
}
