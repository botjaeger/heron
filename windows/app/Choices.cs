using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Windows.Foundation;

namespace Heron.App;

/// <summary>A setting that can lose its use: then it is faint, cannot be changed, and says why.</summary>
sealed class Option
{
    readonly TextBlock about = PageParts.About().Wrapped();
    readonly ContentControl holder;
    readonly string? normal;

    public FrameworkElement Element { get; }

    /// <param name="below">The control is under the words, not beside them.</param>
    public Option(string title, string? about, FrameworkElement control, bool below = false, bool first = false)
    {
        normal = about;
        holder = new ContentControl { Content = control, IsTabStop = false, HorizontalContentAlignment = HorizontalAlignment.Stretch };
        var words = Ui.Column(2, Ui.Bold(title, 14).Wrapped(), this.about);
        FrameworkElement row = below ? Ui.Column(8, words, holder) : Ui.Columns("*,Auto", 16, words, holder);
        words.VerticalAlignment = holder.VerticalAlignment = VerticalAlignment.Center;
        row.Margin(0, 12, 0, 12);
        Element = new Grid { Children = { row } };
        if (!first) ((Grid)Element).Children.Add(Ui.Dashes());
        Grey(null);
    }

    public void Grey(string? why)
    {
        about.Show(why ?? normal);
        Element.Opacity = why is null ? 1 : 0.45;
        holder.IsEnabled = why is null;
    }
}

/// <summary>A choice as a button that is navy when it is on.</summary>
sealed class Chip
{
    readonly ToggleButton button;
    readonly Border face;
    readonly TextBlock on, off;
    bool setting;

    public FrameworkElement Element => button;

    /// <param name="one">One of a few: a click on the chosen one does not clear it.</param>
    public Chip(string name, string text, Action<bool> changed, bool one = false)
    {
        // Both weights are there, one on the other: the width does not change with the choice.
        (on, off) = (Ui.Semi(text, 13, Theme.OnNavy).Quiet(), Ui.Text(text).Quiet());
        on.HorizontalAlignment = off.HorizontalAlignment = HorizontalAlignment.Center;
        face = new Border { Height = 32, Padding = new(13, 0, 13, 1), CornerRadius = new(4), BorderThickness = new(1), Child = new Grid { Children = { off, on } } };
        button = Ui.Toggle(face).Named(name);
        button.Padding = new(0);
        button.BorderThickness = new(0);
        button.MinWidth = 0;
        button.CornerRadius = new(4);
        button.Checked += (_, _) => { Draw(true); if (!setting) changed(true); };
        button.Unchecked += (_, _) =>
        {
            Draw(false);
            if (setting) return;
            if (one) Set(true); else changed(false);
        };
        Draw(false);
    }

    public void Set(bool chosen)
    {
        if (button.IsChecked == chosen) return;
        setting = true;
        button.IsChecked = chosen;
        setting = false;
    }

    void Draw(bool chosen)
    {
        face.Background = chosen ? Theme.Navy : Theme.Sheet;
        face.BorderBrush = chosen ? Theme.Navy : Theme.Edge;
        (on.Opacity, off.Opacity) = chosen ? (1, 0) : (0, 1);
    }
}

/// <summary>A row with a check mark.</summary>
sealed class Tick
{
    readonly ToggleButton button;
    readonly Border box;
    readonly FrameworkElement mark = Icons.Icon("M5 12l5 5L19 7", 11, Theme.OnNavy);
    bool setting;

    public FrameworkElement Element => button;

    public Tick(string name, string text, TextBlock value, Action<bool> changed)
    {
        box = new Border { Width = 16, Height = 16, CornerRadius = new(3), BorderThickness = new(1.5), VerticalAlignment = VerticalAlignment.Center, Child = mark };
        button = Ui.Toggle(Ui.Columns("Auto,*,Auto", 10, box, Ui.Text(text), value)).Named(name);
        AutomationProperties.SetLocalizedControlType(button, "check box");
        button.HorizontalAlignment = button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.Padding = new(20, 5, 0, 5);
        button.BorderThickness = new(0);
        void Flip(bool on) { Draw(on); if (!setting) changed(on); }
        button.Checked += (_, _) => Flip(true);
        button.Unchecked += (_, _) => Flip(false);
        Draw(false);
    }

    public void Set(bool on)
    {
        if (button.IsChecked == on) return;
        setting = true;
        button.IsChecked = on;
        setting = false;
    }

    void Draw(bool on)
    {
        box.Background = on ? Theme.Navy : Theme.Sheet;
        box.BorderBrush = on ? Theme.Navy : Theme.Muted;
        mark.Visible(on);
    }
}

/// <summary>Children side by side; the next line starts when a line is full.</summary>
sealed partial class Flow : Panel
{
    const double Gap = 8;

    Size Run(double width, bool place)
    {
        double x = 0, y = 0, line = 0, widest = 0;
        foreach (var child in Children)
        {
            if (child.Visibility == Visibility.Collapsed) continue;
            var size = child.DesiredSize;
            if (x > 0 && x + size.Width > width) (x, y, line) = (0, y + line + Gap, 0);
            if (place) child.Arrange(new(x, y, size.Width, size.Height));
            x += size.Width + Gap;
            line = Math.Max(line, size.Height);
            widest = Math.Max(widest, x - Gap);
        }
        return new(widest, y + line);
    }

    protected override Size MeasureOverride(Size availableSize)
    {
        foreach (var child in Children) child.Measure(availableSize);
        return Run(availableSize.Width, place: false);
    }

    protected override Size ArrangeOverride(Size finalSize) { Run(finalSize.Width, place: true); return finalSize; }
}
