using System.Reflection;
using Heron.Core;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;

namespace Heron.App;

static class Program
{
    /// <summary>The folder of this user on this PC: settings, history and the names of the AI accounts.</summary>
    public static string DataFolder { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Heron");

    /// <summary>Only the zip that scripts/package-windows.ps1 makes updates itself, not a build of a developer.</summary>
    public static bool IsRelease { get; } = typeof(Program).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>().Any(a => a is { Key: "Updates", Value: "true" });

    [STAThread]
    static int Main(string[] args)
    {
        // This is the new Heron, started by the old one from the folder of the download.
        if (args.FirstOrDefault() == UpdateInstaller.Argument) return UpdateInstaller.Install(AppContext.BaseDirectory, args) ? 0 : 1;
        // One Heron for each user session. A second start opens the window of the first.
        using var only = new Mutex(initiallyOwned: true, @"Local\app.heron.windows", out var first);
        if (!first)
        {
            if (args.Contains(WindowsSystem.Background)) return 0;
            // The first one can still be on its way up, or on its way out: then this one takes its place.
            for (var i = 0; !Take(only); i++)
            {
                if (i == 50 || MessageWindow.AskToOpen()) return 0;
                Thread.Sleep(100);
            }
        }
        // Downloaded before the PC was turned off: it goes in now, before anything is open.
        if (IsRelease && UpdateInstaller.Waiting(DataFolder, typeof(Program).Assembly.GetName().Version!.ToString(3)) is { } update
            && UpdateInstaller.Begin(update, AppContext.BaseDirectory, args)) return 0;
        AppDomain.CurrentDomain.UnhandledException += (_, e) => CrashLog.Write(e.ExceptionObject as Exception);
        WinRT.ComWrappersSupport.InitializeComWrappers();
        // Windows starts Heron for a click on a notification that is older than this Heron.
        var background = args.Contains(WindowsSystem.Background) || args.Any(a => a.Contains("----AppNotificationActivated:", StringComparison.Ordinal));
        Application.Start(start =>
        {
            SynchronizationContext.SetSynchronizationContext(new UiContext(DispatcherQueue.GetForCurrentThread()));
            _ = new App(openWindow: !background);
        });
        return 0;
    }

    static bool Take(Mutex only)
    {
        try { return only.WaitOne(0); }
        catch (AbandonedMutexException) { return true; }
    }
}

/// <summary>Work for the UI thread, through the queue below.</summary>
sealed class UiContext(DispatcherQueue queue) : SynchronizationContext
{
    public override void Post(SendOrPostCallback d, object? state) => queue.Later(() => d(state));
    public override void Send(SendOrPostCallback d, object? state) => throw new NotSupportedException();
    public override SynchronizationContext CreateCopy() => new UiContext(queue);
}

static class CrashLog
{
    /// <summary>An error in the queue ends Heron, and no handler hears of it: it is written down here.</summary>
    public static void Later(this DispatcherQueue queue, Action act) => queue.TryEnqueue(() =>
    {
        try { act(); }
        catch (Exception e) { Write(e); throw; }
    });

    /// <summary>The type and the place only. The text of an exception can hold a path or an account name.</summary>
    public static void Write(Exception? e)
    {
        try
        {
            Directory.CreateDirectory(Program.DataFolder);
            File.WriteAllText(Path.Combine(Program.DataFolder, "crash.log"),
                $"{DateTime.Now:yyyy-MM-dd HH:mm:ss}\n{e?.GetType().FullName} 0x{e?.HResult:X8}\n{e?.StackTrace}\n");
        }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { }
    }
}
