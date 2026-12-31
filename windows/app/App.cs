using System.Reflection;
using Heron.Core;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.XamlTypeInfo;

namespace Heron.App;

/// <summary>Wires the parts together. Everything here runs on the UI thread.</summary>
sealed partial class App : Application, IXamlMetadataProvider, IShell
{
    // A project with a .xaml file gets this from the compiler. The controls of WinUI need it.
    readonly XamlControlsXamlMetaDataProvider types = new();
    public IXamlType GetXamlType(Type type) => types.GetXamlType(type);
    public IXamlType GetXamlType(string fullName) => types.GetXamlType(fullName);
    public XmlnsDefinition[] GetXmlnsDefinitions() => types.GetXmlnsDefinitions();

    readonly bool openWindow;
    readonly DispatcherQueue queue = DispatcherQueue.GetForCurrentThread();
    // Set in OnLaunched, before anything can call the members below.
    HeronModel model = null!;
    WindowsSystem system = null!;
    MessageWindow messages = null!;
    TaskbarIcon tray = null!;
    StripWindow strip = null!;
    Flyouts flyouts = null!;
    MainWindow? main;

    Appearance? appearance;
    string? shortcut;
    bool shortcutTaken, shortcutPaused, wasOpen, quitting;
    string? balloonRoute;

    public App(bool openWindow)
    {
        this.openWindow = openWindow;
        // Closing the last window does not end Heron: it lives in the tray.
        DispatcherShutdownMode = DispatcherShutdownMode.OnExplicitShutdown;
        UnhandledException += (_, e) => CrashLog.Write(e.Exception);
    }

    IHeronModel IShell.Model => model;
    ISystem IShell.System => system;
    public string Version { get; } = Assembly.GetExecutingAssembly().GetCustomAttribute<AssemblyInformationalVersionAttribute>()!.InformationalVersion;
    XamlRoot IShell.Root => main!.Root;
    void IShell.Go(PageId page) => main!.Go(page);

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        // Not in the constructor: the styles of the controls load only after the start.
        Resources.MergedDictionaries.Add(new XamlControlsResources());
        SetResources(Resources);

        system = new WindowsSystem();
        model = new HeronModel(new WindowsHardware(), new CredentialStore(), system,
            // An address that sends a sign-in on to another server gets no answer from Heron.
            new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false, PooledConnectionLifetime = TimeSpan.FromMinutes(5) },
            TimeProvider.System, Program.DataFolder, HeronModel.ClaudeFolder, HeronModel.CodexFolder, Version, appFolder: Program.IsRelease ? AppContext.BaseDirectory : null);
        Theme.Apply(model.Settings.Appearance);

        messages = new MessageWindow();
        tray = new TaskbarIcon(messages);
        flyouts = new Flyouts(model, tray, Version, system.TwelveHour, section => Open(PageId.Of(section)), () => Open(null), WindowsSystem.OpenTaskManager, () => Quit(), () => Open(PageId.Updates));
        flyouts.Changed += TellModel;

        messages.IconPressed += () => wasOpen = flyouts.IsOpen || Environment.TickCount64 - flyouts.ClosedAt < 300;
        messages.IconChosen += click =>
        {
            // The press on the icon already took the focus from the overview and closed it: the click must not open it again.
            var close = click ? wasOpen : flyouts.IsOpen;
            wasOpen = false;
            if (close) flyouts.Close(); else flyouts.Open();
        };
        messages.MenuWanted += ShowMenu;
        strip = new StripWindow();
        strip.Pressed += flyouts.Toggle;
        strip.MenuWanted += ShowMenu;
        messages.TaskbarRestarted += () => { tray.PutBack(); strip.Restarted(); };
        messages.LookChanged += () => { ApplyTheme(); tray.Update(model.Tray); strip.Update(model.Strip()); };
        messages.ShortcutPressed += flyouts.Toggle;
        messages.OpenWanted += () => Open(null);
        messages.BalloonClicked += () => OpenRoute(balloonRoute);
        messages.SessionEnds += SaveNow;
        system.Opened += route => queue.Later(() => OpenRoute(route));
        system.Fallback += (title, body, route) => { balloonRoute = route; tray.Say(title, body); };
        system.Register();

        model.Changed += Update;
        Update();
        model.Start();
        if (openWindow) Open(null);
    }

    /// <summary>The font and the main button of the controls that WinUI draws. The brushes follow the theme by themselves.</summary>
    internal static void SetResources(ResourceDictionary resources)
    {
        resources["ContentControlThemeFontFamily"] = Ui.Regular;
        resources["ContentDialogBackground"] = Theme.Stock;
        resources["ContentDialogTopOverlay"] = Theme.Sheet;
        resources["ContentDialogBorderBrush"] = Theme.Edge;
        foreach (var state in (string[])["", "PointerOver", "Pressed"])
        {
            resources["AccentButtonBackground" + state] = Theme.Navy;
            resources["AccentButtonForeground" + state] = Theme.OnNavy;
            resources["AccentButtonBorderBrush" + state] = Theme.Navy;
        }
    }

    // MARK: Updates

    /// <summary>New readings, or a new setting.</summary>
    void Update()
    {
        if (quitting) return;
        var settings = model.Settings;
        if (appearance != settings.Appearance) { appearance = settings.Appearance; ApplyTheme(); }
        Privacy.Set(settings.PrivacyMode);
        if (shortcut != settings.Shortcut) { shortcut = settings.Shortcut; TakeShortcut(); }
        tray.Update(model.Tray);
        strip.Update(model.Strip());
        flyouts.Update();
        main?.Update();
    }

    void ApplyTheme()
    {
        Theme.Apply(model.Settings.Appearance);
        flyouts.SetTheme(Theme.Element);
        main?.SetTheme(Theme.Element);
    }

    void TellModel()
    {
        var page = main is { IsOpen: true } ? main.Section : null;
        // One of the two can want the list of processes.
        model.Show(flyouts.IsOpen, flyouts.Section is Section.Cpu or Section.Memory ? flyouts.Section : page ?? flyouts.Section, main is { IsOpen: true });
    }

    // MARK: Windows

    void Open(PageId? page)
    {
        if (quitting) return;
        if (main is null)
        {
            main = new MainWindow(this);
            main.SetTheme(Theme.Element);
            main.Changed += TellModel;
            Privacy.Cover(main.Handle);
        }
        flyouts.Close();
        main.Open(page);
    }

    /// <summary>A notification names the section it is about.</summary>
    void OpenRoute(string? route) => Open(Enum.TryParse<Section>(route, out var section) && Enum.IsDefined(section) ? PageId.Of(section) : null);

    void ShowMenu(NativePoint at)
    {
        flyouts.Close();
        var update = model.Update;
        switch (messages.Ask(at, "Open Heron", "Settings", update.Waiting ? $"Update to Heron {update.Version}…" : "Check for Updates…", null, "Quit"))
        {
            case 0: Open(null); break;
            case 1: Open(PageId.General); break;
            case 2:
                if (!update.Waiting) model.CheckForUpdates();
                Open(PageId.Updates);
                break;
            case 4: Quit(); break;
        }
    }

    // MARK: Shortcut

    string? IShell.ShortcutProblem => shortcut is null || shortcutTaken || shortcutPaused ? null
        : $"{Shortcut.Parse(shortcut)?.Label ?? shortcut} does not work: another app has it. Choose another shortcut.";

    bool IShell.StripHasNoRoom => strip.NoRoom;

    void IShell.PauseShortcut(bool paused) { shortcutPaused = paused; TakeShortcut(); }

    void TakeShortcut()
    {
        var wanted = Shortcut.Parse(shortcut);
        shortcutTaken = messages.TakeShortcut(shortcutPaused ? null : wanted) && (wanted is not null || shortcut is null);
    }

    // MARK: End

    void IShell.RestartToUpdate() => Quit(restart: true);

    async void Quit(bool restart = false)
    {
        if (quitting) return;
        quitting = true;
        flyouts.Close();
        strip.Dispose();
        tray.Dispose();
        // Without this window, a new start does not take this Heron for a running one.
        messages.Dispose();
        var update = model.ReadyUpdate;
        try { await model.DisposeAsync(); }
        finally
        {
            system.Dispose();
            if (update is not null) UpdateInstaller.Begin(update, AppContext.BaseDirectory, restart ? [] : null);
            Exit();
        }
    }

    /// <summary>Windows signs out and does not wait for the queue. With no context the rest of the work runs on other threads,
    /// so this thread can wait for it.</summary>
    void SaveNow()
    {
        if (quitting) return;
        quitting = true;
        strip.Dispose();
        tray.Dispose();
        SynchronizationContext.SetSynchronizationContext(null);
        model.DisposeAsync().AsTask().Wait(TimeSpan.FromSeconds(3));
        // An installer can ask in the same way, and then Windows does not end the process.
        Exit();
    }
}
