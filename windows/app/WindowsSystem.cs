using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Heron.Core;
using Microsoft.Win32;
using Microsoft.Windows.AppNotifications;
using Microsoft.Windows.AppNotifications.Builder;

namespace Heron.App;

/// <summary>What Windows does for Heron: its clock and dates, the browser, notifications, and the start at sign-in.</summary>
sealed class WindowsSystem : ISystem, IDisposable
{
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    const string ApprovedKey = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
    const string Name = "Heron";
    /// <summary>The start at sign-in opens no window.</summary>
    public const string Background = "--background";
    const string Route = "route";

    bool registered;

    /// <summary>The user clicked a notification. It comes on another thread.</summary>
    public event Action<string?>? Opened;
    /// <summary>The app notifications do not work here: the tray icon has to say it.</summary>
    public event Action<string, string, string?>? Fallback;

    /// <summary>Call it after Opened has its receiver: a click that started Heron comes at once.</summary>
    public void Register()
    {
        try
        {
            if (!AppNotificationManager.IsSupported()) return;
            // The event before Register: else a click on a notification starts another Heron.
            AppNotificationManager.Default.NotificationInvoked += Invoked;
            AppNotificationManager.Default.Register();
            registered = true;
        }
        // Not possible as administrator, or on a Windows without its parts.
        catch (Exception e) { Debug.WriteLine($"No app notifications: {e.GetType().Name}"); }
    }

    void Invoked(AppNotificationManager sender, AppNotificationActivatedEventArgs e) =>
        Opened?.Invoke(e.Arguments.TryGetValue(Route, out var route) ? route : null);

    public void Notify(string title, string body, string? route)
    {
        if (registered)
        {
            try
            {
                var builder = new AppNotificationBuilder().AddText(title).AddText(body);
                if (route is not null) builder.AddArgument(Route, route);
                AppNotificationManager.Default.Show(builder.BuildNotification());
                return;
            }
            catch (Exception e) { Debug.WriteLine($"No notification: {e.GetType().Name}"); }
        }
        Fallback?.Invoke(title, body, route);
    }

    // MARK: Clock and dates

    static unsafe string Pattern(uint type)
    {
        // LOCALE_SSHORTDATE and LOCALE_SSHORTTIME are 80 characters at most.
        const int size = 80;
        var text = stackalloc char[size];
        return Win32.GetLocaleInfoEx(null, type, text, size) > 0 ? new string(text) : "";
    }

    public bool TwelveHour => DateOrder.TwelveHour(Pattern(Win32.ShortTime));
    public bool DayFirst => DateOrder.DayFirst(Pattern(Win32.ShortDate));

    // MARK: Other programs

    /// <summary>Only a web address: a shell can run a file too.</summary>
    public void OpenBrowser(Uri address)
    {
        if (address.IsAbsoluteUri && address.Scheme is "https" or "http") Start(address.AbsoluteUri);
    }

    public static void OpenTaskManager() => Start("taskmgr.exe");

    static void Start(string what)
    {
        try { Process.Start(new ProcessStartInfo(what) { UseShellExecute = true })?.Dispose(); }
        // No browser, or the user said no.
        catch (Win32Exception e) { Debug.WriteLine($"Did not start: {e.NativeErrorCode}"); }
    }

    // MARK: Start with Windows

    static string Command => $"\"{Environment.ProcessPath}\" {Background}";

    public bool StartsWithWindows
    {
        get
        {
            using var run = Registry.CurrentUser.OpenSubKey(RunKey);
            if (run?.GetValue(Name) is not string command || !command.Equals(Command, StringComparison.OrdinalIgnoreCase)) return false;
            // Task Manager and Settings turn an app off here and leave the Run value. An odd first byte is off.
            using var approved = Registry.CurrentUser.OpenSubKey(ApprovedKey);
            return approved?.GetValue(Name) is not byte[] { Length: > 0 } state || state[0] % 2 == 0;
        }
        set
        {
            using var run = Registry.CurrentUser.CreateSubKey(RunKey);
            using var approved = Registry.CurrentUser.OpenSubKey(ApprovedKey, writable: true);
            approved?.DeleteValue(Name, throwOnMissingValue: false);
            if (value) run.SetValue(Name, Command);
            else run.DeleteValue(Name, throwOnMissingValue: false);
        }
    }

    public void Dispose()
    {
        if (!registered) return;
        registered = false;
        try { AppNotificationManager.Default.Unregister(); }
        catch (COMException) { /* Heron ends. */ }
    }
}
