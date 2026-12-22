using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Microsoft.UI.Dispatching;

namespace Heron.App;

/// <summary>A window that is never shown. It gets what Windows sends to the app: clicks on the icon, the shortcut, a new
/// theme, a second start. It is a normal window: a message-only window does not get what Windows sends to all.</summary>
sealed unsafe class MessageWindow : IDisposable
{
    public const string ClassName = "app.heron.windows";
    public const uint TrayMessage = 0x8001; // WM_APP + 1
    const uint EndSession = 0x16, SettingChange = 0x1A, SystemColours = 0x15, DisplayChange = 0x7E, ThemeChanged = 0x31A, HotKey = 0x312;
    const uint ContextMenu = 0x7B, ButtonDown = 0x201, Select = 0x400, KeySelect = 0x401, BalloonClick = 0x405;
    const int HotKeyId = 1;

    static MessageWindow? current;
    static readonly uint taskbarCreated = Win32.RegisterWindowMessage("TaskbarCreated");
    static readonly uint openMessage = Win32.RegisterWindowMessage("app.heron.windows.open");

    readonly DispatcherQueue queue = DispatcherQueue.GetForCurrentThread();

    public nint Handle { get; }

    /// <summary>The mouse went down on the icon; the click follows.</summary>
    public event Action? IconPressed;
    /// <summary>True for a click, false for Return or space on the icon.</summary>
    public event Action<bool>? IconChosen;
    public event Action<NativePoint>? MenuWanted;
    public event Action? BalloonClicked, TaskbarRestarted, LookChanged, ShortcutPressed, OpenWanted;
    /// <summary>Windows signs the user out. The app has a few seconds. This one is called at once, not through the queue.</summary>
    public event Action? SessionEnds;

    public MessageWindow()
    {
        current = this;
        var instance = Win32.GetModuleHandle(null);
        fixed (char* name = ClassName)
            Win32.RegisterClassEx(new Win32.WindowClass
            {
                Size = (uint)sizeof(Win32.WindowClass), Procedure = &Procedure, Instance = instance, ClassName = name,
            });
        Handle = Win32.CreateWindowEx(0, ClassName, "Heron", Win32.StylePopup, 0, 0, 0, 0, 0, 0, instance, 0);
        if (Handle == 0) throw new InvalidOperationException($"No window for messages: {Marshal.GetLastPInvokeError()}");
    }

    /// <summary>Tells the first Heron to open its window. False when it does not run.</summary>
    public static bool AskToOpen()
    {
        var window = Win32.FindWindow(ClassName, null);
        if (window == 0) return false;
        // Only the program in front can let another one come to the front.
        Win32.GetWindowThreadProcessId(window, out var process);
        Win32.AllowSetForegroundWindow(process);
        return Win32.PostMessage(window, openMessage, 0, 0);
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    static nint Procedure(nint window, uint message, nuint wParam, nint lParam)
    {
        // No exception may go back into Windows. Nothing here throws: the work runs later, from the queue.
        current?.Receive(message, wParam, lParam);
        return Win32.DefWindowProc(window, message, wParam, lParam);
    }

    void Receive(uint message, nuint wParam, nint lParam)
    {
        void Later(Action? act) { if (act is not null) queue.TryEnqueue(() => act()); }
        switch (message)
        {
            case TrayMessage:
                // NOTIFYICON_VERSION_4: the event is in the low word of lParam, the place of the icon in wParam.
                switch ((uint)lParam & 0xFFFF)
                {
                    case ButtonDown: Later(IconPressed); break;
                    case Select: Later(() => IconChosen?.Invoke(true)); break;
                    case KeySelect: Later(() => IconChosen?.Invoke(false)); break;
                    case BalloonClick: Later(BalloonClicked); break;
                    case ContextMenu:
                        var at = new NativePoint { X = (short)wParam, Y = (short)(wParam >> 16) };
                        Later(() => MenuWanted?.Invoke(at));
                        break;
                }
                break;
            case HotKey: Later(ShortcutPressed); break;
            case SettingChange or SystemColours or DisplayChange or ThemeChanged: Later(LookChanged); break;
            case EndSession when wParam != 0:
                try { SessionEnds?.Invoke(); } catch (Exception) { /* The session ends in any case. */ }
                break;
            default:
                if (message == taskbarCreated) Later(TaskbarRestarted);
                else if (message == openMessage) Later(OpenWanted);
                break;
        }
    }

    /// <summary>Takes a shortcut for the whole PC. False when another app has it.</summary>
    public bool TakeShortcut(Shortcut? shortcut)
    {
        Win32.UnregisterHotKey(Handle, HotKeyId);
        return shortcut is not { } s || Win32.RegisterHotKey(Handle, HotKeyId, s.Modifiers | Win32.NoRepeat, (uint)s.Key);
    }

    /// <summary>Shows a menu and waits. The result is the place of the chosen item, or null.</summary>
    public int? Ask(NativePoint at, params string?[] items)
    {
        var menu = Win32.CreatePopupMenu();
        for (var i = 0; i < items.Length; i++)
            Win32.AppendMenu(menu, items[i] is null ? Win32.MenuSeparator : 0, (nuint)(i + 1), items[i]);
        // Without these two lines around it, a click elsewhere does not close the menu (winuser/nf-winuser-trackpopupmenuex).
        Win32.SetForegroundWindow(Handle);
        var chosen = Win32.TrackPopupMenuEx(menu, Win32.MenuReturnsCommand | Win32.MenuBottomAlign | Win32.MenuRightButton, at.X, at.Y, Handle, 0);
        Win32.PostMessage(Handle, 0, 0, 0);
        Win32.DestroyMenu(menu);
        return chosen > 0 ? chosen - 1 : null;
    }

    public void Dispose()
    {
        Win32.UnregisterHotKey(Handle, HotKeyId);
        Win32.DestroyWindow(Handle);
        current = null;
    }
}
