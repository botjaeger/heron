using System.Runtime.InteropServices;

namespace Heron.App;

[StructLayout(LayoutKind.Sequential)]
public struct NativePoint { public int X, Y; }

[StructLayout(LayoutKind.Sequential)]
public struct NativeRect { public int Left, Top, Right, Bottom; }

[StructLayout(LayoutKind.Sequential)]
public struct MonitorInfo { public uint Size; public NativeRect Monitor, Work; public uint Flags; }

/// <summary>The Windows calls of the app. Each line names its page under https://learn.microsoft.com/en-us/windows/win32/api/
/// The calls that read the hardware are in the probe (Native.cs).</summary>
static unsafe partial class Win32
{
    // MARK: Windows and messages

    // winuser/ns-winuser-wndclassexw
    [StructLayout(LayoutKind.Sequential)]
    public struct WindowClass
    {
        public uint Size, Style;
        public delegate* unmanaged[Stdcall]<nint, uint, nuint, nint, nint> Procedure;
        public int ClassExtra, WindowExtra;
        public nint Instance, Icon, Cursor, Background;
        public char* MenuName, ClassName;
        public nint SmallIcon;
    }

    // winuser/nf-winuser-registerclassexw
    [LibraryImport("user32.dll", EntryPoint = "RegisterClassExW", SetLastError = true)]
    public static partial ushort RegisterClassEx(in WindowClass windowClass);

    // winuser/nf-winuser-createwindowexw
    [LibraryImport("user32.dll", EntryPoint = "CreateWindowExW", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    public static partial nint CreateWindowEx(
        uint extendedStyle, string className, string title, uint style, int x, int y, int width, int height,
        nint parent, nint menu, nint instance, nint parameter);
    public const uint StylePopup = 0x80000000;

    [LibraryImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool DestroyWindow(nint window);

    [LibraryImport("user32.dll", EntryPoint = "DefWindowProcW")]
    public static partial nint DefWindowProc(nint window, uint message, nuint wParam, nint lParam);

    // libloaderapi/nf-libloaderapi-getmodulehandlew
    [LibraryImport("kernel32.dll", EntryPoint = "GetModuleHandleW", StringMarshalling = StringMarshalling.Utf16)]
    public static partial nint GetModuleHandle(string? name);

    // winuser/nf-winuser-registerwindowmessagew
    [LibraryImport("user32.dll", EntryPoint = "RegisterWindowMessageW", StringMarshalling = StringMarshalling.Utf16)]
    public static partial uint RegisterWindowMessage(string name);

    [LibraryImport("user32.dll", EntryPoint = "FindWindowW", StringMarshalling = StringMarshalling.Utf16)]
    public static partial nint FindWindow(string? className, string? title);

    [LibraryImport("user32.dll", EntryPoint = "PostMessageW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool PostMessage(nint window, uint message, nuint wParam, nint lParam);

    [LibraryImport("user32.dll")]
    public static partial uint GetWindowThreadProcessId(nint window, out uint processId);

    // winuser/nf-winuser-allowsetforegroundwindow
    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool AllowSetForegroundWindow(uint processId);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool SetForegroundWindow(nint window);

    [LibraryImport("user32.dll")]
    public static partial nint GetForegroundWindow();

    // winuser/nf-winuser-getwindowlongptrw
    [LibraryImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    public static partial nint GetWindowLongPtr(nint window, int index);
    [LibraryImport("user32.dll", EntryPoint = "SetWindowLongPtrW")]
    public static partial nint SetWindowLongPtr(nint window, int index, nint value);
    public const int ExtendedStyle = -20;
    /// <summary>Not in Alt+Tab and not on the taskbar: winuser/extended-window-styles (WS_EX_TOOLWINDOW, WS_EX_APPWINDOW).</summary>
    public const nint StyleToolWindow = 0x80, StyleAppWindow = 0x40000;

    // dwmapi/nf-dwmapi-dwmsetwindowattribute. Windows 10 refuses the attribute and keeps square corners.
    [LibraryImport("dwmapi.dll")]
    public static partial int DwmSetWindowAttribute(nint window, uint attribute, in int value, uint size);
    public const uint CornerPreference = 33;
    public const int RoundCorners = 2;

    // winuser/nf-winuser-setwindowdisplayaffinity
    [LibraryImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool SetWindowDisplayAffinity(nint window, uint affinity);
    public const uint ShowInCaptures = 0, ExcludeFromCaptures = 0x11;

    // winuser/nf-winuser-enumthreadwindows
    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool EnumThreadWindows(uint thread, delegate* unmanaged[Stdcall]<nint, nint, int> each, nint parameter);

    [LibraryImport("kernel32.dll")]
    public static partial uint GetCurrentThreadId();

    // winuser/nf-winuser-setwineventhook
    [LibraryImport("user32.dll")]
    public static partial nint SetWinEventHook(
        uint first, uint last, nint module, delegate* unmanaged[Stdcall]<nint, uint, nint, int, int, uint, uint, void> callback,
        uint process, uint thread, uint flags);
    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool UnhookWinEvent(nint hook);
    public const uint EventObjectShow = 0x8002, EventForeground = 3, EventLocationChange = 0x800B;

    // MARK: The strip on the taskbar

    // winuser/extended-window-styles
    public const uint StyleLayered = 0x80000, StyleNoActivate = 0x8000000, StyleTopmost = 8;

    [LibraryImport("user32.dll", EntryPoint = "FindWindowExW", StringMarshalling = StringMarshalling.Utf16)]
    public static partial nint FindWindowEx(nint parent, nint after, string className, string? title);
    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetWindowRect(nint window, out NativeRect rect);
    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool IsWindow(nint window);
    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool IsWindowVisible(nint window);
    [LibraryImport("user32.dll")]
    public static partial nint GetWindow(nint window, uint which);
    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool ShowWindow(nint window, int how);
    [LibraryImport("user32.dll", EntryPoint = "SetWindowTextW", StringMarshalling = StringMarshalling.Utf16)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool SetWindowText(nint window, string text);
    [LibraryImport("user32.dll", EntryPoint = "LoadCursorW")]
    public static partial nint LoadCursor(nint instance, nint name);
    public const nint Arrow = 32512;

    // winuser/nf-winuser-setwindowpos: not the place, not the size, not the focus.
    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool SetWindowPos(nint window, nint after, int x, int y, int width, int height, uint flags);
    public const uint OnlyOrder = 0x1 | 0x2 | 0x10;

    // winuser/nf-winuser-updatelayeredwindow
    [StructLayout(LayoutKind.Sequential)]
    public struct Blend { public byte Operation, Flags, Alpha, Format; }
    [LibraryImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool UpdateLayeredWindow(
        nint window, nint screen, in NativePoint place, in NativePoint size, nint source, in NativePoint from, uint key, in Blend blend, uint flags);

    // shellapi/nf-shellapi-shqueryusernotificationstate
    [LibraryImport("shell32.dll", EntryPoint = "SHQueryUserNotificationState")]
    public static partial int QueryUserNotificationState(out int state);

    // MARK: Screens

    // winuser/nf-winuser-monitorfromrect
    [LibraryImport("user32.dll")]
    public static partial nint MonitorFromRect(in NativeRect rect, uint flags);
    public const uint NearestMonitor = 2;

    [LibraryImport("user32.dll", EntryPoint = "GetMonitorInfoW")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetMonitorInfo(nint monitor, ref MonitorInfo info);

    // shellscalingapi/nf-shellscalingapi-getdpiformonitor
    [LibraryImport("shcore.dll")]
    public static partial int GetDpiForMonitor(nint monitor, int type, out uint x, out uint y);

    [LibraryImport("user32.dll")]
    public static partial uint GetDpiForWindow(nint window);

    // winuser/nf-winuser-getsystemmetricsfordpi
    [LibraryImport("user32.dll")]
    public static partial int GetSystemMetricsForDpi(int index, uint dpi);
    public const int SmallIconWidth = 49;

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetCursorPos(out NativePoint point);

    // winuser/nf-winuser-getsyscolor
    [LibraryImport("user32.dll")]
    public static partial uint GetSysColor(int index);

    // winuser/ns-winuser-highcontrastw
    [StructLayout(LayoutKind.Sequential)]
    public struct HighContrast { public uint Size, Flags; public nint Scheme; }

    [LibraryImport("user32.dll", EntryPoint = "SystemParametersInfoW")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool SystemParametersInfo(uint action, uint parameter, void* value, uint flags);
    public const uint GetHighContrast = 0x42;

    // MARK: Tray icon

    // shellapi/ns-shellapi-notifyicondataw
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct NotifyIconData
    {
        public uint Size;
        public nint Window;
        public uint Id, Flags, CallbackMessage;
        public nint Icon;
        public fixed char Tip[128];
        public uint State, StateMask;
        public fixed char Info[256];
        public uint Version;
        public fixed char InfoTitle[64];
        public uint InfoFlags;
        public Guid Item;
        public nint BalloonIcon;
    }

    // shellapi/nf-shellapi-shell_notifyiconw
    [LibraryImport("shell32.dll", EntryPoint = "Shell_NotifyIconW")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool NotifyIcon(uint message, in NotifyIconData data);

    // shellapi/ns-shellapi-notifyiconidentifier
    [StructLayout(LayoutKind.Sequential)]
    public struct NotifyIconIdentifier { public uint Size; public nint Window; public uint Id; public Guid Item; }

    // shellapi/nf-shellapi-shell_notifyicongetrect
    [LibraryImport("shell32.dll", EntryPoint = "Shell_NotifyIconGetRect")]
    public static partial int NotifyIconGetRect(in NotifyIconIdentifier icon, out NativeRect rect);

    // winuser/nf-winuser-createpopupmenu and the calls of a menu
    [LibraryImport("user32.dll")]
    public static partial nint CreatePopupMenu();
    [LibraryImport("user32.dll", EntryPoint = "AppendMenuW", StringMarshalling = StringMarshalling.Utf16)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool AppendMenu(nint menu, uint flags, nuint id, string? text);
    public const uint MenuSeparator = 0x800;
    [LibraryImport("user32.dll")]
    public static partial int TrackPopupMenuEx(nint menu, uint flags, int x, int y, nint window, nint parameters);
    public const uint MenuReturnsCommand = 0x100, MenuBottomAlign = 0x20, MenuRightButton = 0x2;
    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool DestroyMenu(nint menu);

    // MARK: Drawing the icon

    // winuser/ns-winuser-iconinfo
    [StructLayout(LayoutKind.Sequential)]
    public struct IconInfo { public int IsIcon; public uint HotspotX, HotspotY; public nint Mask, Colour; }
    [LibraryImport("user32.dll")]
    public static partial nint CreateIconIndirect(in IconInfo info);
    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool DestroyIcon(nint icon);

    // wingdi/ns-wingdi-bitmapinfoheader
    [StructLayout(LayoutKind.Sequential)]
    public struct BitmapHeader
    {
        public uint Size;
        public int Width, Height;
        public ushort Planes, BitCount;
        public uint Compression, ImageSize;
        public int PixelsPerMeterX, PixelsPerMeterY;
        public uint ColoursUsed, ColoursImportant;
    }
    [LibraryImport("gdi32.dll")]
    public static partial nint CreateDIBSection(nint context, in BitmapHeader info, uint usage, out byte* bits, nint section, uint offset);
    [LibraryImport("gdi32.dll")]
    public static partial nint CreateBitmap(int width, int height, uint planes, uint bitCount, byte* bits);
    [LibraryImport("gdi32.dll")]
    public static partial nint CreateCompatibleDC(nint context);
    [LibraryImport("gdi32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool DeleteDC(nint context);
    [LibraryImport("gdi32.dll")]
    public static partial nint SelectObject(nint context, nint item);
    [LibraryImport("gdi32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool DeleteObject(nint item);
    [LibraryImport("gdi32.dll", EntryPoint = "CreateFontW", StringMarshalling = StringMarshalling.Utf16)]
    public static partial nint CreateFont(
        int height, int width, int escapement, int orientation, int weight, uint italic, uint underline, uint strikeOut,
        uint charSet, uint outPrecision, uint clipPrecision, uint quality, uint pitch, string face);
    /// <summary>Grey edges, never coloured ones: the grey is used as the alpha.</summary>
    public const uint Antialiased = 4;
    [LibraryImport("gdi32.dll")]
    public static partial uint SetTextColor(nint context, uint colour);
    public const uint White = 0xFFFFFF;
    [LibraryImport("gdi32.dll")]
    public static partial int SetBkMode(nint context, int mode);
    [LibraryImport("gdi32.dll", EntryPoint = "GetTextExtentPoint32W", StringMarshalling = StringMarshalling.Utf16)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetTextExtentPoint32(nint context, string text, int length, out NativePoint size);
    [LibraryImport("gdi32.dll", EntryPoint = "TextOutW", StringMarshalling = StringMarshalling.Utf16)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool TextOut(nint context, int x, int y, string text, int length);
    [LibraryImport("gdi32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GdiFlush();

    // MARK: Shortcut

    // winuser/nf-winuser-registerhotkey
    [LibraryImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool RegisterHotKey(nint window, int id, uint modifiers, uint key);
    public const uint NoRepeat = 0x4000;
    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool UnregisterHotKey(nint window, int id);

    // MARK: Credentials

    // wincred/ns-wincred-credentialw
    [StructLayout(LayoutKind.Sequential)]
    public struct Credential
    {
        public uint Flags, Type;
        public char* TargetName, Comment;
        public long LastWritten;
        public uint BlobSize;
        public byte* Blob;
        public uint Persist, AttributeCount;
        public nint Attributes;
        public char* TargetAlias, UserName;
    }
    public const uint GenericCredential = 1, PersistLocalMachine = 2;
    /// <summary>CRED_MAX_CREDENTIAL_BLOB_SIZE: 5 * 512 bytes.</summary>
    public const int MaxCredentialBlob = 2560;

    // wincred/nf-wincred-credwritew, credreadw, creddeletew, credenumeratew, credfree
    [LibraryImport("advapi32.dll", EntryPoint = "CredWriteW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool CredWrite(in Credential credential, uint flags);
    [LibraryImport("advapi32.dll", EntryPoint = "CredReadW", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool CredRead(string target, uint type, uint flags, out Credential* credential);
    [LibraryImport("advapi32.dll", EntryPoint = "CredDeleteW", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool CredDelete(string target, uint type, uint flags);
    [LibraryImport("advapi32.dll", EntryPoint = "CredEnumerateW", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool CredEnumerate(string filter, uint flags, out uint count, out Credential** credentials);
    [LibraryImport("advapi32.dll")]
    public static partial void CredFree(void* buffer);

    // MARK: Locale

    // winnls/nf-winnls-getlocaleinfoex. A null name is the user's own locale, with the changes made in Settings.
    [LibraryImport("kernel32.dll", EntryPoint = "GetLocaleInfoEx", StringMarshalling = StringMarshalling.Utf16)]
    public static partial int GetLocaleInfoEx(string? locale, uint type, char* text, int size);
    public const uint ShortDate = 0x1F, ShortTime = 0x79;
}
