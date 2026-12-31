using Heron.Core;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Input;
using VirtualKey = Windows.System.VirtualKey;

namespace Heron.App;

/// <summary>The overview at the taskbar and the panel beside it, as one: they open, follow the keys and close together.</summary>
sealed class Flyouts
{
    readonly IHeronModel model;
    readonly TaskbarIcon tray;
    readonly OverviewView overview;
    readonly PanelView panel;
    readonly FlyoutWindow overviewWindow, panelWindow;
    readonly DispatcherQueue queue = DispatcherQueue.GetForCurrentThread();
    Box place, work;
    double scale = 1;

    /// <summary>The section whose panel is open.</summary>
    public Section? Section { get; private set; }
    public bool IsOpen => overviewWindow.IsOpen;
    /// <summary>When the overview closed because the user clicked elsewhere, in ms since the start of Windows.</summary>
    public long ClosedAt { get; private set; }
    /// <summary>A surface opened or closed: the model has to know.</summary>
    public event Action? Changed;

    public Flyouts(IHeronModel model, TaskbarIcon tray, string version, bool twelveHour, Action<Section> openPage, Action openHeron, Action taskManager, Action quit, Action openUpdates)
    {
        (this.model, this.tray) = (model, tray);
        void Then(Action act) { Close(); act(); }
        overview = new OverviewView(model, Pick, Enter, () => Then(taskManager), () => Then(openHeron), quit, () => Then(openUpdates));
        panel = new PanelView(model, twelveHour, section => Then(() => openPage(section)));
        overviewWindow = new FlyoutWindow("Heron overview", overview.Element);
        panelWindow = new FlyoutWindow("Heron details", panel.Element);
        foreach (var window in (FlyoutWindow[])[overviewWindow, panelWindow])
        {
            window.Left += () => queue.Later(CloseWhenLeft);
            window.Closed += Close;
        }
        overviewWindow.Root.PreviewKeyDown += (_, e) => e.Handled = OnOverviewKey(e.Key);
        panelWindow.Root.PreviewKeyDown += (_, e) => e.Handled = OnPanelKey(e.Key);
    }

    public void SetTheme(ElementTheme theme) => overviewWindow.Root.RequestedTheme = panelWindow.Root.RequestedTheme = theme;

    public void Toggle() { if (IsOpen) Close(); else Open(); }

    public void Open()
    {
        if (IsOpen) return;
        // The size of the first picture comes from what the model has now.
        overview.Choose(null);
        overview.Update();
        overviewWindow.Show(PlaceOverview, activate: true);
        overview.Focus();
        Changed?.Invoke();
    }

    public void Close()
    {
        if (!IsOpen) return;
        Section = null;
        overview.Choose(null);
        panelWindow.Hide();
        overviewWindow.Hide();
        Changed?.Invoke();
    }

    /// <summary>New readings. A closed surface draws nothing.</summary>
    public void Update()
    {
        if (!IsOpen) return;
        overview.Update();
        if (Section is { } section && !panel.Update(section)) ClosePanel();
    }

    Box PlaceOverview(double height)
    {
        var icon = tray.Rect;
        var monitor = Win32.MonitorFromRect(icon, Win32.NearestMonitor);
        var info = new MonitorInfo();
        unsafe { info.Size = (uint)sizeof(MonitorInfo); }
        Win32.GetMonitorInfo(monitor, ref info);
        scale = Win32.GetDpiForMonitor(monitor, 0, out var dpi, out _) == 0 ? dpi / 96.0 : 1;
        work = ToBox(info.Work);
        return place = Placement.Overview(ToBox(icon), ToBox(info.Monitor), work, OverviewView.Width + overviewWindow.Root.BorderThickness.Left * 2, height, scale);
    }

    static Box ToBox(NativeRect r) => new(r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top);

    /// <summary>A card was chosen: its details open beside the overview, which keeps the keyboard.</summary>
    void Pick(Section section)
    {
        if (!IsOpen || Section == section) return;
        if (!panel.Update(section)) { ClosePanel(); return; }
        Section = section;
        overview.Choose(section);
        panelWindow.Show(height => Placement.Panel(place, place.Y + overview.TopOf(section, overviewWindow.Root) * scale, work,
            PanelView.Width + panelWindow.Root.BorderThickness.Left * 2, height, scale), activate: false);
        Changed?.Invoke();
    }

    /// <summary>A click, Return or the right arrow on a card: the keyboard goes into its details.</summary>
    void Enter(Section section)
    {
        Pick(section);
        if (Section != section) return;
        panelWindow.Activate();
        panel.Focus();
    }

    void ClosePanel()
    {
        Section = null;
        overview.Choose(null);
        panelWindow.Hide();
        Changed?.Invoke();
    }

    /// <summary>The keyboard can go from one of the two windows to the other. Only a third window closes them.</summary>
    void CloseWhenLeft()
    {
        var front = Win32.GetForegroundWindow();
        if (!IsOpen || front == overviewWindow.Handle || front == panelWindow.Handle) return;
        ClosedAt = Environment.TickCount64;
        Close();
    }

    bool OnOverviewKey(VirtualKey key)
    {
        switch (key)
        {
            case VirtualKey.Escape: Close(); return true;
            case VirtualKey.Down: overview.Move(1); return true;
            case VirtualKey.Up: overview.Move(-1); return true;
            case VirtualKey.Right when overview.Current is { } section: Enter(section); return true;
            default: return false;
        }
    }

    bool OnPanelKey(VirtualKey key)
    {
        switch (key)
        {
            case VirtualKey.Escape: Close(); return true;
            case VirtualKey.Left:
                overviewWindow.Activate();
                overview.Focus();
                return true;
            default: return false;
        }
    }
}
