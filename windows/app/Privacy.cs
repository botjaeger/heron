using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

namespace Heron.App;

/// <summary>Privacy Mode: screen sharing and recordings do not show Heron's windows. The icon and its tooltip are drawn by
/// Windows, so they stay visible.</summary>
static unsafe class Privacy
{
    static bool on;
    static nint hook;

    public static void Set(bool wanted)
    {
        if (wanted == on) return;
        on = wanted;
        Win32.EnumThreadWindows(Win32.GetCurrentThreadId(), &Each, 0);
        // A menu, a list or a tooltip can have a window of its own, made when it opens.
        if (on) hook = Win32.SetWinEventHook(Win32.EventObjectShow, Win32.EventObjectShow, 0, &Shown, (uint)Environment.ProcessId, 0, 0);
        else if (hook != 0) { Win32.UnhookWinEvent(hook); hook = 0; }
    }

    /// <summary>For a new window, before it shows.</summary>
    public static void Cover(nint window) =>
        Win32.SetWindowDisplayAffinity(window, on ? Win32.ExcludeFromCaptures : Win32.ShowInCaptures);

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    static int Each(nint window, nint parameter) { Cover(window); return 1; }

    // Windows calls this on the thread that set the hook, from its message loop. A child window refuses the call.
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    static void Shown(nint hook, uint happened, nint window, int item, int child, uint thread, uint time)
    {
        if (window != 0 && item == 0 && on) Cover(window);
    }
}
