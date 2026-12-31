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
    /// <summary>The small line over the title.</summary>
    string? About => null;
    /// <summary>What stands on the right of the title.</summary>
    FrameworkElement? Controls => null;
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
    /// <summary>Ends Heron, puts the downloaded one in its place and opens that.</summary>
    void RestartToUpdate();
}

sealed class MainWindow
{
    const double NavWidth = 212, TitleHeight = 36, HeadHeight = 66;

    readonly IShell shell;
    readonly Window window;
    readonly Grid root;
    readonly Dictionary<PageId, (Button Button, Border Face, TextBlock Plain, TextBlock Strong)> links = [];
    readonly Dictionary<PageId, IPage> pages = [];
    readonly ContentControl host = new()
    {
        HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch, IsTabStop = false,
    };
    readonly TextBlock line = Ui.Label(""), title = Ui.Heading("", 24);
    readonly ContentControl controls = new() { IsTabStop = false, VerticalAlignment = VerticalAlignment.Center };
    readonly SearchBox search;
    readonly ColumnDefinition side;
    readonly ScrollViewer nav;
    readonly Border sheet;
    readonly Button toggle;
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

        static TextBlock Part(string name) => Ui.Label(name).Margin(11, 14, 11, 4);
        var top = Ui.Column(1, Link(PageId.Home, Theme.NavyText), Part("Hardware"));
        foreach (var hardware in PageId.Hardware) top.Children.Add(Link(hardware, Theme.Mark(hardware.Section!.Value)));
        foreach (var child in new UIElement[]
        {
            Part("Accounts"), Link(PageId.Ai, Theme.Mark(Core.Section.Ai)), Part("Settings"),
            Link(PageId.General, Theme.Muted), Link(PageId.Taskbar, Theme.Muted), Link(PageId.Alerts, Theme.Muted),
            Link(PageId.Accounts, Theme.Muted), Link(PageId.Updates, Theme.Muted), Link(PageId.About, Theme.Muted),
        }) top.Children.Add(child);
        top.Padding = new(10, 8, 10, 12);
        nav = new ScrollViewer { Content = top, IsTabStop = false, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        AutomationProperties.SetName(nav, "Pages");
        AutomationProperties.SetLandmarkType(nav, Microsoft.UI.Xaml.Automation.Peers.AutomationLandmarkType.Navigation);

        search = new SearchBox(() => shell.Model.Parts, Go);
        var words = Ui.Column(0, line, title);
        words.VerticalAlignment = VerticalAlignment.Center;
        var head = Ui.Columns("*,Auto,Auto", 10, words, controls, search.Element);
        head.Padding = new(20, 0, 16, 0);
        // In a small window the title needs the room.
        head.SizeChanged += (_, e) => search.Width = e.NewSize.Width < 620 ? 100 : 168;
        sheet = Ui.Sheet(Ui.Rows($"{HeadHeight},*", head, host), 0, 0);
        sheet.CornerRadius = new(6);
        sheet.VerticalAlignment = VerticalAlignment.Stretch;

        var name = Ui.Row(9, Icons.Glyph(17, Theme.Ink).Quiet(), Ui.Text("Heron", 12)).Margin(14, 0, 0, 0);
        toggle = Ui.IconButton(Icons.Sidebar, "Hide the sidebar", click: () => shell.Model.Settings = shell.Model.Settings with { SidebarHidden = !shell.Model.Settings.SidebarHidden });
        toggle.MinHeight = 26;
        toggle.Background = toggle.BorderBrush = Theme.Clear;
        toggle.VerticalAlignment = VerticalAlignment.Center;
        var body = Ui.Columns($"{NavWidth},*", 0, nav, sheet);
        side = body.ColumnDefinitions[0];
        // The title bar takes the pointer for moving the window: the button stands beside it.
        root = Ui.Rows($"{TitleHeight},*", Ui.Columns("Auto,Auto,*", 10, name, toggle, new Grid()), body);
        root.Background = Theme.Stock;

        window = new Window { Title = "Heron", Content = root, ExtendsContentIntoTitleBar = true };
        window.SetTitleBar((FrameworkElement)((Grid)root.Children[0]).Children[2]);
        Handle = WinRT.Interop.WindowNative.GetWindowHandle(window);
        var app = window.AppWindow;
        app.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "Heron.ico"));
        // Heron stays in the tray when its window closes.
        app.Closing += (_, e) => { e.Cancel = true; app.Hide(); };
        app.Changed += (_, _) => Check();
    }

    Button Link(PageId id, Microsoft.UI.Xaml.Media.Brush brush)
    {
        TextBlock plain = Ui.Text(id.Name).Quiet(), strong = Ui.Semi(id.Name).Quiet();
        var row = Ui.Columns("Auto,*", 10, Icons.Icon(Icons.Of(id), 17, brush).Quiet(), new Grid { Children = { plain, strong } });
        var face = new Border { Padding = new(10, 0, 10, 1), Height = 32, CornerRadius = new(4), BorderThickness = new(1), Child = row };
        var link = Ui.Surface(face, new(0), () => Go(id), sheet: false).Named(id.Name);
        link.BorderThickness = new(0);
        link.MinHeight = 32;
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
        int width = (int)Math.Min(1180 * scale, work.Width * 0.95), height = (int)Math.Min(760 * scale, work.Height * 0.95);
        window.AppWindow.MoveAndResize(new RectInt32(work.X + (work.Width - width) / 2, work.Y + (work.Height - height) / 2, width, height));
        if (window.AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.PreferredMinimumWidth = (int)Math.Min(760 * scale, work.Width);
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
        if (!ReferenceEquals(host.Content, shown.Element)) (host.Content, controls.Content) = (shown.Element, shown.Controls);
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
        : id == PageId.General ? new GeneralPage(shell)
        : id == PageId.Accounts ? new AccountsPage(shell)
        : id == PageId.Updates ? new UpdatesPage(shell)
        : id == PageId.About ? new AboutPage(shell)
        : new HardwarePage(shell, id);

    public void Update()
    {
        if (!IsOpen) return;
        pages[page].Update();
        UpdateFrame();
    }

    /// <summary>For windows/snap.</summary>
    internal void Search(string text) => search.Show(text);

    void UpdateFrame()
    {
        var shown = pages[page];
        var about = shown.About ?? "Settings";
        line.Set(about.ToUpperInvariant());
        line.Named(about);
        title.Set(page.Name);
        var hidden = shell.Model.Settings.SidebarHidden;
        nav.Visible(!hidden);
        side.Width = new(hidden ? 0 : NavWidth);
        sheet.Margin(hidden ? 8 : 0, 0, 8, 8);
        var says = hidden ? "Show the sidebar" : "Hide the sidebar";
        if (AutomationProperties.GetName(toggle) != says) { toggle.Named(says); ToolTipService.SetToolTip(toggle, says); }
        if (!shell.Model.HasReadings) return;
        // A part that this PC does not have has no page.
        var known = shell.Model.Parts;
        foreach (var hardware in PageId.Hardware) links[hardware].Button.Visible(known.Contains(hardware.Section!.Value));
        if (PageId.Hardware.Contains(page) && !known.Contains(page.Section!.Value)) Go(PageId.Home);
    }
}
