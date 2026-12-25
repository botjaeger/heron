using Heron.Core;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Windows.Graphics;

namespace Heron.App;

/// <summary>One page of the window. It is made when it opens for the first time, and only the open one is updated.</summary>
interface IPage
{
    FrameworkElement Element { get; }
    void Update();
}

/// <summary>A page of the sidebar. A hardware page has its section.</summary>
sealed record PageId(string Name, Section? Section = null)
{
    public static readonly PageId Home = new("Overview"), Ai = new("AI usage", Core.Section.Ai), Taskbar = new("Taskbar"),
        Alerts = new("Alerts"), Settings = new("Settings"), About = new("About");
    public static readonly PageId[] Hardware =
    [
        new("Processor", Core.Section.Cpu), new("Graphics", Core.Section.Gpu), new("Memory", Core.Section.Memory),
        new("Storage", Core.Section.Disk), new("Network", Core.Section.Network), new("Battery", Core.Section.Battery),
    ];
    public static PageId Of(Section section) => section == Core.Section.Ai ? Ai : Hardware.First(p => p.Section == section);
}

/// <summary>What the pages need from the app.</summary>
interface IShell
{
    IHeronModel Model { get; }
    ISystem System { get; }
    string Version { get; }
    XamlRoot Root { get; }
    void Go(PageId page);
    /// <summary>Null when the shortcut works, else why it does not.</summary>
    string? ShortcutProblem { get; }
    void PauseShortcut(bool paused);
    /// <summary>The items of the strip are on, but the taskbar has no room for them now.</summary>
    bool StripHasNoRoom { get; }
}

sealed class MainWindow
{
    const double NavWidth = 232, TitleHeight = 36;

    readonly IShell shell;
    readonly Window window;
    readonly Grid root;
    readonly Dictionary<PageId, (Button Button, Border Face, TextBlock Plain, TextBlock Strong)> links = [];
    readonly Dictionary<PageId, IPage> pages = [];
    readonly ContentControl host = new()
    {
        HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch, IsTabStop = false,
    };
    readonly TextBlock pcName = Ui.Bold("", 13, Theme.OnNavy), pcFacts = Ui.Text("", 12, Theme.OnNavy).Wrapped();
    PageId page = PageId.Home;
    bool sized;

    public nint Handle { get; }
    public XamlRoot Root => root.XamlRoot;
    public Section? Section => page.Section;
    /// <summary>False when it is hidden or minimized: then nothing is drawn.</summary>
    public bool IsOpen { get; private set; }
    /// <summary>For windows/snap.</summary>
    internal IPage Page => pages[page];
    public event Action? Changed;

    public MainWindow(IShell shell)
    {
        this.shell = shell;

        var top = Ui.Column(2, Link(PageId.Home, Icons.Home, Theme.NavyText), Ui.Label("Hardware").Margin(12, 12, 12, 4));
        foreach (var hardware in PageId.Hardware) top.Children.Add(Link(hardware, Icons.Of(hardware.Section!.Value), Theme.Colour(hardware.Section.Value)));
        top.Children.Add(Ui.Label("Accounts").Margin(12, 12, 12, 4));
        top.Children.Add(Link(PageId.Ai, Icons.Of(Core.Section.Ai), Theme.Colour(Core.Section.Ai)));
        var about = Ui.Link("About", () => Go(PageId.About), size: 12);
        var pc = new Border
        {
            Background = Theme.Navy, CornerRadius = new(4), Padding = new(14, 12, 14, 12), Child = Ui.Column(2, pcName, pcFacts),
        };
        var bottom = Ui.Column(2, Link(PageId.Taskbar, Icons.Tray, Theme.NavyText), Link(PageId.Alerts, Icons.Bell, Theme.Muted),
            Link(PageId.Settings, Icons.Gear, Theme.Muted),
            Ui.Columns("*,Auto", 8, Ui.Text($"Heron {shell.Version}", 12, Theme.Muted), about).Margin(12, 6, 10, 6), pc);
        // A low window scrolls the pages; the rows at the bottom stay.
        var nav = Ui.Rows("*,Auto", new ScrollViewer { Content = top, IsTabStop = false, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }, bottom);
        nav.Padding = new(10, 8, 10, 12);
        AutomationProperties.SetName(nav, "Pages");
        AutomationProperties.SetLandmarkType(nav, Microsoft.UI.Xaml.Automation.Peers.AutomationLandmarkType.Navigation);

        var sheet = Ui.Sheet(host, 0, 0);
        sheet.CornerRadius = new(6);
        sheet.VerticalAlignment = VerticalAlignment.Stretch;
        sheet.Margin(0, 0, 10, 10);

        var title = Ui.Row(9, Icons.Glyph(17, Theme.Ink).Quiet(), Ui.Text("Heron", 12)).Margin(14, 0, 0, 0);
        root = Ui.Rows($"{TitleHeight},*", title, Ui.Columns($"{NavWidth},*", 0, nav, sheet));
        root.Background = Theme.Stock;

        window = new Window { Title = "Heron", Content = root, ExtendsContentIntoTitleBar = true };
        window.SetTitleBar(title);
        Handle = WinRT.Interop.WindowNative.GetWindowHandle(window);
        var app = window.AppWindow;
        app.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "Heron.ico"));
        // Heron stays in the tray when its window closes.
        app.Closing += (_, e) => { e.Cancel = true; app.Hide(); };
        app.Changed += (_, _) => Check();
    }

    Button Link(PageId id, string icon, Microsoft.UI.Xaml.Media.Brush brush)
    {
        TextBlock plain = Ui.Text(id.Name, 14).Quiet(), strong = Ui.Semi(id.Name, 14).Quiet();
        var row = Ui.Columns("Auto,*", 12, Icons.Icon(icon, 18, brush).Quiet(), new Grid { Children = { plain, strong } });
        var face = new Border { Padding = new(11, 6, 11, 7), CornerRadius = new(4), BorderThickness = new(1), Child = row };
        var link = Ui.Surface(face, new(0), () => Go(id), sheet: false).Named(id.Name);
        link.BorderThickness = new(0);
        link.MinHeight = 34;
        links[id] = (link, face, plain, strong);
        return link;
    }

    public void SetTheme(ElementTheme theme)
    {
        root.RequestedTheme = theme;
        // Windows draws the three buttons of the title bar.
        var bar = window.AppWindow.TitleBar;
        bar.ButtonBackgroundColor = bar.ButtonInactiveBackgroundColor = Theme.Clear.Color;
        bar.ButtonForegroundColor = bar.ButtonHoverForegroundColor = bar.ButtonPressedForegroundColor = Theme.Ink.Color;
        bar.ButtonInactiveForegroundColor = Theme.Muted.Color;
        bar.ButtonHoverBackgroundColor = Theme.Selected.Color;
        bar.ButtonPressedBackgroundColor = Theme.Track.Color;
    }

    public void Open(PageId? id = null)
    {
        if (!sized) Size();
        // The page is right before the window shows.
        IsOpen = true;
        Go(id ?? page);
        if (window.AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } presenter) presenter.Restore();
        window.AppWindow.Show();
        window.Activate();
        Win32.SetForegroundWindow(Handle);
        Changed?.Invoke();
    }

    /// <summary>The first size: as designed, or as much as the screen has.</summary>
    void Size()
    {
        sized = true;
        var scale = Win32.GetDpiForWindow(Handle) / 96.0;
        var work = DisplayArea.GetFromWindowId(window.AppWindow.Id, DisplayAreaFallback.Nearest).WorkArea;
        int width = (int)Math.Min(1240 * scale, work.Width * 0.95), height = (int)Math.Min(880 * scale, work.Height * 0.95);
        window.AppWindow.MoveAndResize(new RectInt32(work.X + (work.Width - width) / 2, work.Y + (work.Height - height) / 2, width, height));
        if (window.AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.PreferredMinimumWidth = (int)Math.Min(880 * scale, work.Width);
            presenter.PreferredMinimumHeight = (int)Math.Min(560 * scale, work.Height);
        }
    }

    void Check()
    {
        var open = window.AppWindow.IsVisible && window.AppWindow.Presenter is not OverlappedPresenter { State: OverlappedPresenterState.Minimized };
        if (open == IsOpen) return;
        IsOpen = open;
        if (open) Update();
        Changed?.Invoke();
    }

    public void Go(PageId id)
    {
        // The page first: a page that cannot be made must not become the open one.
        if (!pages.TryGetValue(id, out var shown)) pages[id] = shown = Make(id);
        page = id;
        shown.Update();
        if (!ReferenceEquals(host.Content, shown.Element)) host.Content = shown.Element;
        foreach (var (other, link) in links)
        {
            link.Button.Choose(link.Face, other == id);
            link.Plain.Opacity = other == id ? 0 : 1;
            link.Strong.Opacity = other == id ? 1 : 0;
        }
        UpdateFrame();
        Changed?.Invoke();
    }

    IPage Make(PageId id) =>
        id == PageId.Home ? new HomePage(shell)
        : id == PageId.Ai ? new AiUsagePage(shell)
        : id == PageId.Taskbar ? new TaskbarPage(shell)
        : id == PageId.Alerts ? new AlertsPage(shell)
        : id == PageId.Settings ? new SettingsPage(shell)
        : id == PageId.About ? new AboutPage(shell)
        : new HardwarePage(shell, id);

    public void Update()
    {
        if (!IsOpen) return;
        pages[page].Update();
        UpdateFrame();
    }

    void UpdateFrame()
    {
        var pc = shell.Model.Pc;
        pcName.Set(pc.Name);
        pcFacts.Show(string.Join(" · ", new[] { pc.Hardware, pc.Uptime }.OfType<string>()));
        if (!shell.Model.HasReadings) return;
        // A part that this PC does not have has no page.
        var known = shell.Model.Home.Tiles.Select(t => t.Section).ToHashSet();
        foreach (var hardware in PageId.Hardware) links[hardware].Button.Visible(known.Contains(hardware.Section!.Value));
        if (PageId.Hardware.Contains(page) && !known.Contains(page.Section!.Value)) Go(PageId.Home);
    }
}
