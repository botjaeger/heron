using Heron.Core;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Graphics;

namespace Heron.App;

/// <summary>A window with no frame that stays above the others and is not in Alt+Tab: the overview and the panel beside it.
/// It is made once and then hidden and shown.</summary>
sealed class FlyoutWindow
{
    readonly Window window;
    readonly FrameworkElement content;
    Func<double, Box>? place;

    public nint Handle { get; }
    public bool IsOpen { get; private set; }
    public Border Root { get; }
    /// <summary>The user went to another window. It can also be the other one of the two.</summary>
    public event Action? Left;

    /// <param name="content">Its width is set, in units of the design.</param>
    public FlyoutWindow(string title, FrameworkElement content)
    {
        this.content = content;
        content.VerticalAlignment = VerticalAlignment.Top;
        Root = new Border
        {
            Background = Theme.Stock,
            BorderBrush = Theme.Edge,
            Child = new ScrollViewer
            {
                Content = content,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                HorizontalScrollMode = ScrollMode.Disabled,
                IsTabStop = false,
            },
        };
        window = new Window { Title = title, Content = Root };
        Handle = WinRT.Interop.WindowNative.GetWindowHandle(window);

        var presenter = OverlappedPresenter.Create();
        presenter.IsResizable = presenter.IsMaximizable = presenter.IsMinimizable = false;
        presenter.IsAlwaysOnTop = true;
        presenter.SetBorderAndTitleBar(true, false);
        window.AppWindow.SetPresenter(presenter);
        var style = Win32.GetWindowLongPtr(Handle, Win32.ExtendedStyle);
        Win32.SetWindowLongPtr(Handle, Win32.ExtendedStyle, style & ~Win32.StyleAppWindow | Win32.StyleToolWindow);
        // Windows 11 rounds the corners and draws the edge. Windows 10 does neither.
        if (Win32.DwmSetWindowAttribute(Handle, Win32.CornerPreference, Win32.RoundCorners, sizeof(int)) != 0) Root.BorderThickness = new(1);

        content.SizeChanged += (_, _) => Place();
        window.Activated += (_, e) => { if (e.WindowActivationState == WindowActivationState.Deactivated) Left?.Invoke(); };
        // Alt+F4 hides it, like Escape. A closed window cannot be shown again.
        window.AppWindow.Closing += (_, e) => { e.Cancel = true; Closed?.Invoke(); };
    }

    public event Action? Closed;

    /// <param name="place">Gives the place on the screen for a height in units of the design.</param>
    public void Show(Func<double, Box> place, bool activate)
    {
        this.place = place;
        Place();
        if (!IsOpen) window.AppWindow.Show(activate);
        IsOpen = true;
        if (activate) Activate();
    }

    public void Activate()
    {
        window.Activate();
        Win32.SetForegroundWindow(Handle);
    }

    public void Hide()
    {
        if (!IsOpen) return;
        IsOpen = false;
        window.AppWindow.Hide();
    }

    /// <summary>Puts the window where it belongs. Its content became higher or lower, or it moved to a screen with another scale.</summary>
    public void Place()
    {
        if (place is null) return;
        if (content.ActualHeight <= 0) content.Measure(new(content.Width, double.PositiveInfinity));
        var height = content.ActualHeight > 0 ? content.ActualHeight : content.DesiredSize.Height;
        if (height <= 0) return;
        var box = place(height + Root.BorderThickness.Top + Root.BorderThickness.Bottom);
        // Two times: on a screen with another scale the edge has another width, and that is known only there.
        for (var i = 0; i < 2; i++)
        {
            // Windows keeps an edge that nobody sees around the window: left, right and below.
            var (at, size, inside) = (window.AppWindow.Position, window.AppWindow.Size, window.AppWindow.ClientSize);
            int sides = size.Width - inside.Width, below = size.Height - inside.Height;
            var rect = new RectInt32((int)Math.Round(box.X) - sides / 2, (int)Math.Round(box.Y), (int)Math.Round(box.Width) + sides, (int)Math.Round(box.Height) + below);
            if (at.X == rect.X && at.Y == rect.Y && size.Width == rect.Width && size.Height == rect.Height) break;
            window.AppWindow.MoveAndResize(rect);
        }
    }
}
