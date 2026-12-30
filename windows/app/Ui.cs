using Heron.Core;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI.Text;

namespace Heron.App;

/// <summary>A piece of the UI that is made once and then changed in place.</summary>
interface IView<in T>
{
    FrameworkElement Element { get; }
    void Update(T item, int index);
}

/// <summary>The parts that every surface is built from.</summary>
static class Ui
{
    // MARK: Text

    // One file for each weight. Segoe UI Variable draws the letters that Mona Sans does not have.
    static FontFamily Font(string file, string family) => new($"ms-appx:///Assets/Fonts/{file}.ttf#{family}, Segoe UI Variable, Segoe UI");
    public static readonly FontFamily Regular = Font("MonaSans-Regular", "Mona Sans");
    static readonly FontFamily semiBold = Font("MonaSans-SemiBold", "Mona Sans");
    static readonly FontFamily bold = Font("MonaSans-Bold", "Mona Sans");
    static readonly FontFamily display = Font("MonaSansExpanded-ExtraBold", "Mona Sans Expanded");

    static T Style<T>(T text, FontFamily font, FontWeight weight, double size, Brush brush) where T : TextElement
    {
        text.FontFamily = font;
        text.FontWeight = weight;
        text.FontSize = size;
        text.Foreground = brush;
        return text;
    }

    static TextBlock Make(string text, FontFamily font, FontWeight weight, double size, Brush? brush) => new()
    {
        Text = text,
        FontFamily = font,
        FontWeight = weight,
        FontSize = size,
        Foreground = brush ?? Theme.Ink,
        TextTrimming = TextTrimming.CharacterEllipsis,
        VerticalAlignment = VerticalAlignment.Center,
    };

    public static TextBlock Text(string text = "", double size = 13, Brush? brush = null) => Make(text, Regular, FontWeights.Normal, size, brush);
    public static TextBlock Semi(string text = "", double size = 13, Brush? brush = null) => Make(text, semiBold, FontWeights.SemiBold, size, brush);
    public static TextBlock Bold(string text = "", double size = 13, Brush? brush = null) => Make(text, bold, FontWeights.Bold, size, brush);

    /// <summary>The wide, heavy face of titles and big numbers.</summary>
    public static TextBlock Display(string text, double size, Brush? brush = null)
    {
        var block = Make(text, display, FontWeights.ExtraBold, size, brush);
        block.CharacterSpacing = -20;
        return block;
    }

    public static TextBlock Heading(string text, double size)
    {
        var block = Display(text, size);
        AutomationProperties.SetHeadingLevel(block, size >= 24 ? Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level1
            : Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level2);
        return block;
    }

    /// <summary>A small heading in capitals. A screen reader gets the normal text: it can spell capitals.</summary>
    public static TextBlock Label(string text, Brush? brush = null)
    {
        var block = Semi(text.ToUpperInvariant(), 11, brush ?? Theme.Muted);
        block.CharacterSpacing = 80;
        return block.Named(text);
    }

    public static TextBlock Wrapped(this TextBlock block) { block.TextWrapping = TextWrapping.Wrap; block.TextTrimming = TextTrimming.None; return block; }

    public static Run Run(string text, Brush brush, bool strong = false, double size = 13) => strong
        ? Style(new Run { Text = text }, semiBold, FontWeights.SemiBold, size, brush)
        : Style(new Run { Text = text }, Regular, FontWeights.Normal, size, brush);

    /// <summary>Sets the text only when it changed: each set makes the layout run again.</summary>
    public static void Set(this TextBlock block, string? text)
    {
        text ??= "";
        if (block.Text != text) block.Text = text;
    }

    /// <summary>Sets the text, and hides the block when there is none.</summary>
    public static void Show(this TextBlock block, string? text)
    {
        block.Set(text);
        block.Visible(!string.IsNullOrEmpty(text));
    }

    public static void Visible(this UIElement element, bool visible)
    {
        var wanted = visible ? Visibility.Visible : Visibility.Collapsed;
        if (element.Visibility != wanted) element.Visibility = wanted;
    }

    // MARK: Layout

    public static T Named<T>(this T element, string name) where T : DependencyObject { AutomationProperties.SetName(element, name); return element; }
    public static T Margin<T>(this T element, double left, double top, double right, double bottom) where T : FrameworkElement
    { element.Margin = new(left, top, right, bottom); return element; }
    public static T At<T>(this T element, int column = 0, int row = 0) where T : FrameworkElement
    { Grid.SetColumn(element, column); Grid.SetRow(element, row); return element; }
    public static T Right<T>(this T element) where T : FrameworkElement { element.HorizontalAlignment = HorizontalAlignment.Right; return element; }
    public static T Left<T>(this T element) where T : FrameworkElement { element.HorizontalAlignment = HorizontalAlignment.Left; return element; }

    /// <summary>For a part that repeats what its surface already says to a screen reader.</summary>
    public static T Quiet<T>(this T element) where T : UIElement
    { AutomationProperties.SetAccessibilityView(element, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw); return element; }

    public static StackPanel Column(double gap, params UIElement[] children) => Stack(Orientation.Vertical, gap, children);
    public static StackPanel Row(double gap, params UIElement[] children) => Stack(Orientation.Horizontal, gap, children);
    static StackPanel Stack(Orientation orientation, double gap, UIElement[] children)
    {
        var panel = new StackPanel { Orientation = orientation, Spacing = gap };
        foreach (var child in children) panel.Children.Add(child);
        return panel;
    }

    /// <summary>Columns from a text as in XAML: "Auto,*,84". The children take the columns in order.</summary>
    public static Grid Columns(string widths, double gap, params FrameworkElement[] children)
    {
        var grid = new Grid { ColumnSpacing = gap };
        foreach (var width in widths.Split(',')) grid.ColumnDefinitions.Add(new() { Width = Length(width) });
        for (var i = 0; i < children.Length; i++) grid.Children.Add(children[i].At(column: i));
        return grid;
    }

    public static Grid Rows(string heights, params FrameworkElement[] children)
    {
        var grid = new Grid();
        foreach (var height in heights.Split(',')) grid.RowDefinitions.Add(new() { Height = Length(height) });
        for (var i = 0; i < children.Length; i++) grid.Children.Add(children[i].At(row: i));
        return grid;
    }

    static GridLength Length(string text) => text switch
    {
        "Auto" => GridLength.Auto,
        "*" => new(1, GridUnitType.Star),
        _ => new(double.Parse(text, System.Globalization.CultureInfo.InvariantCulture)),
    };

    /// <summary>A sheet of paper: every card. Its shadow is the one of Windows.</summary>
    public static Border Sheet(UIElement child, double sides, double top) => new()
    {
        Background = Theme.Sheet,
        BorderBrush = Theme.Edge,
        BorderThickness = new(1),
        CornerRadius = new(4),
        Padding = new(sides, top, sides, top),
        VerticalAlignment = VerticalAlignment.Top,
        Shadow = new ThemeShadow(),
        Translation = new(0, 0, 8),
        Child = child,
    };

    /// <summary>The dashed line between two rows. A line that is 1 long and stretched fills any width.</summary>
    public static Line Dashes() => new()
    {
        X2 = 1,
        Stretch = Stretch.Fill,
        Stroke = Theme.Rule,
        StrokeThickness = 1,
        StrokeDashArray = [3, 3],
        VerticalAlignment = VerticalAlignment.Top,
    };

    /// <summary>Makes the children of a panel match a list: views stay and get their new item.</summary>
    public static void Sync<T, TView>(this Panel panel, List<TView> views, IReadOnlyList<T> items, Func<TView> make) where TView : IView<T>
    {
        while (views.Count > items.Count)
        {
            panel.Children.Remove(views[^1].Element);
            views.RemoveAt(views.Count - 1);
        }
        while (views.Count < items.Count)
        {
            var view = make();
            views.Add(view);
            panel.Children.Add(view.Element);
        }
        for (var i = 0; i < items.Count; i++) views[i].Update(items[i], i);
    }

    // MARK: Buttons

    /// <summary>Sets the colours of a control for each of its states. The names are those of the styles of WinUI.</summary>
    static void Paint(ButtonBase button, string kind, Brush rest, Brush hover, Brush pressed, Brush text, Brush edge)
    {
        void Put(string part, Brush normal, Brush over, Brush down, Brush off)
        {
            button.Resources[kind + part] = normal;
            button.Resources[kind + part + "PointerOver"] = over;
            button.Resources[kind + part + "Pressed"] = down;
            button.Resources[kind + part + "Disabled"] = off;
        }
        Put("Background", rest, hover, pressed, rest);
        Put("Foreground", text, text, text, Theme.Muted);
        Put("BorderBrush", edge, edge, edge, edge);
        button.Background = rest;
        button.Foreground = text;
        button.BorderBrush = edge;
        button.FocusVisualPrimaryBrush = Theme.NavyText;
        button.FocusVisualSecondaryBrush = Theme.Clear;
        button.FocusVisualMargin = new(-3);
        button.UseSystemFocusVisuals = true;
    }

    public static Button Button(string text, Action click, bool primary = false)
    {
        var label = Semi(text);
        // The text takes the colour of the button, so it is grey when the button is off.
        label.ClearValue(TextBlock.ForegroundProperty);
        var button = new Button
        {
            Content = label,
            MinHeight = 32,
            Padding = new(13, 5, 13, 6),
            CornerRadius = new(4),
            BorderThickness = new(1),
        }.Named(text);
        if (primary) Paint(button, "Button", Theme.Navy, Theme.Navy, Theme.Navy, Theme.OnNavy, Theme.Navy);
        else Paint(button, "Button", Theme.Sheet, Theme.Selected, Theme.Track, Theme.Ink, Theme.Edge);
        button.Click += (_, _) => click();
        return button;
    }

    /// <summary>A small button with an icon that opens a menu, or acts.</summary>
    public static Button IconButton(string icon, string name, MenuFlyout? menu = null, Action? click = null)
    {
        var button = Button(name, () => click?.Invoke());
        button.Content = Icons.Icon(icon, 16, Theme.Ink).Quiet();
        button.Padding = new(8, 0, 8, 0);
        button.Flyout = menu;
        ToolTipService.SetToolTip(button, name);
        return button;
    }

    /// <summary>A text that acts. It is 24 high, so it is easy to hit.</summary>
    public static Button Link(string text, Action click, Brush? brush = null, double size = 13)
    {
        var label = Semi(text, size);
        label.ClearValue(TextBlock.ForegroundProperty);
        var button = new Button
        {
            Content = label,
            MinHeight = 24,
            Padding = new(2, 0, 2, 0),
            CornerRadius = new(4),
            BorderThickness = new(0),
        }.Named(text);
        Paint(button, "Button", Theme.Clear, Theme.Selected, Theme.Track, brush ?? Theme.NavyText, Theme.Clear);
        button.Click += (_, _) => click();
        return button;
    }

    /// <summary>A whole surface that acts: a card, a tile, a page in the sidebar.</summary>
    public static Button Surface(UIElement content, Thickness padding, Action click, bool sheet)
    {
        var button = new Button
        {
            Content = content,
            Padding = padding,
            CornerRadius = new(4),
            BorderThickness = new(1),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            VerticalContentAlignment = VerticalAlignment.Stretch,
        };
        if (sheet)
        {
            Paint(button, "Button", Theme.Sheet, Theme.Sheet, Theme.Selected, Theme.Ink, Theme.Edge);
            button.Shadow = new ThemeShadow();
            button.Translation = new(0, 0, 8);
        }
        else Paint(button, "Button", Theme.Clear, Theme.Selected, Theme.Track, Theme.Ink, Theme.Clear);
        button.Click += (_, _) => click();
        return button;
    }

    /// <summary>The sidebar row of the page that is open looks like a sheet. Its face covers the colours of the button:
    /// WinUI refuses to replace a colour in the resources of a button (0x800F0902).</summary>
    public static void Choose(this Button button, Border face, bool chosen)
    {
        face.Background = chosen ? Theme.Sheet : Theme.Clear;
        face.BorderBrush = chosen ? Theme.Edge : Theme.Clear;
        AutomationProperties.SetItemStatus(button, chosen ? "Current page" : "");
    }

    public static ToggleButton Toggle(UIElement content)
    {
        var button = new ToggleButton { Content = content };
        Paint(button, "ToggleButton", Theme.Clear, Theme.Clear, Theme.Clear, Theme.Ink, Theme.Clear);
        foreach (var state in (string[])["Checked", "CheckedPointerOver", "CheckedPressed", "CheckedDisabled"])
        {
            button.Resources["ToggleButtonBackground" + state] = Theme.Clear;
            button.Resources["ToggleButtonForeground" + state] = Theme.Ink;
            button.Resources["ToggleButtonBorderBrush" + state] = Theme.Clear;
        }
        return button;
    }
}

/// <summary>A switch: a square knob in a well.</summary>
sealed class Switch
{
    readonly ToggleButton button;
    readonly Border well, knob;
    bool setting;

    public FrameworkElement Element => button;

    public Switch(string name, Action<bool> changed)
    {
        knob = new Border { Width = 18, Height = 18, CornerRadius = new(3) };
        well = new Border { Width = 40, Height = 24, CornerRadius = new(5), Padding = new(2), BorderThickness = new(1), Child = knob };
        button = Ui.Toggle(well).Named(name);
        AutomationProperties.SetLocalizedControlType(button, "switch");
        button.Padding = new(0, 4, 0, 4);
        button.BorderThickness = new(0);
        button.MinWidth = 0;
        button.HorizontalAlignment = HorizontalAlignment.Right;
        void Flip(bool on) { Draw(on); if (!setting) changed(on); }
        button.Checked += (_, _) => Flip(true);
        button.Unchecked += (_, _) => Flip(false);
        Draw(false);
    }

    /// <summary>Shows a value. It is not a change by the user, so it calls nothing.</summary>
    public void Set(bool on)
    {
        if (button.IsChecked == on) return;
        setting = true;
        button.IsChecked = on;
        setting = false;
    }

    public bool Enabled { set => button.IsEnabled = value; }

    void Draw(bool on)
    {
        well.Background = on ? Theme.Navy : Theme.Track;
        well.BorderBrush = on ? Theme.Navy : Theme.OffEdge;
        knob.Background = on ? Theme.KnobOn : Theme.Muted;
        knob.HorizontalAlignment = on ? HorizontalAlignment.Right : HorizontalAlignment.Left;
    }
}

/// <summary>A few choices side by side, one chosen.</summary>
sealed class Segments<T> where T : notnull
{
    readonly List<(T Value, ToggleButton Button, Border Face, TextBlock On, TextBlock Off)> all = [];
    bool setting;

    public FrameworkElement Element { get; }

    public Segments(string name, IReadOnlyList<(T Value, string Text)> choices, Action<T> changed)
    {
        var row = Ui.Row(2);
        foreach (var (value, text) in choices)
        {
            // Both weights are there, one on the other: the width does not change with the choice.
            TextBlock on = Ui.Semi(text).Quiet(), off = Ui.Text(text).Quiet();
            on.HorizontalAlignment = off.HorizontalAlignment = HorizontalAlignment.Center;
            var both = new Grid();
            both.Children.Add(off);
            both.Children.Add(on);
            var face = new Border { MinHeight = 26, Padding = new(10, 0, 10, 0), CornerRadius = new(4), BorderThickness = new(1), Child = both };
            var button = Ui.Toggle(face).Named($"{name}: {text}");
            button.Padding = new(0);
            button.BorderThickness = new(0);
            button.MinWidth = 0;
            button.CornerRadius = new(4);
            button.Checked += (_, _) => { if (setting) return; Set(value); changed(value); };
            // A click on the chosen one does not clear it.
            button.Unchecked += (_, _) => { if (!setting) Set(value); };
            all.Add((value, button, face, on, off));
            row.Children.Add(button);
        }
        Element = new Border
        {
            Background = Theme.Track,
            BorderBrush = Theme.Edge,
            BorderThickness = new(1),
            CornerRadius = new(5),
            Padding = new(2),
            HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Center,
            Child = row,
        };
        AutomationProperties.SetName(Element, name);
    }

    public void Set(T value)
    {
        setting = true;
        foreach (var (item, button, face, on, off) in all)
        {
            var chosen = EqualityComparer<T>.Default.Equals(item, value);
            button.IsChecked = chosen;
            face.Background = chosen ? Theme.Segment : Theme.Clear;
            face.BorderBrush = chosen ? Theme.Edge : Theme.Clear;
            on.Opacity = chosen ? 1 : 0;
            off.Opacity = chosen ? 0 : 1;
        }
        setting = false;
    }
}

/// <summary>A bar that is filled from the left.</summary>
sealed class Bar
{
    readonly ColumnDefinition full = new(), empty = new();
    readonly Border fill;
    double shown = -1;

    public Grid Element { get; }

    public Bar(double height)
    {
        fill = new Border { CornerRadius = new(2) };
        Element = new Grid { Height = height, CornerRadius = new(2), Background = Theme.Track, VerticalAlignment = VerticalAlignment.Center };
        Element.ColumnDefinitions.Add(full);
        Element.ColumnDefinitions.Add(empty);
        Element.Children.Add(fill);
        // The number beside the bar says the same.
        Element.Quiet();
    }

    public void Set(double fraction, Brush brush)
    {
        if (!ReferenceEquals(fill.Background, brush)) fill.Background = brush;
        // A thousandth is less than a pixel of the widest bar.
        fraction = Math.Round(Math.Clamp(double.IsFinite(fraction) ? fraction : 0, 0, 1), 3);
        if (fraction == shown) return;
        shown = fraction;
        full.Width = new(fraction, GridUnitType.Star);
        empty.Width = new(1 - fraction, GridUnitType.Star);
    }
}

/// <summary>A name and its value, with a dashed line above each row but the first.</summary>
sealed class KeyValueView : IView<Row>, IView<ProcessRow>
{
    readonly TextBlock key = Ui.Text(), value = Ui.Semi();
    readonly Line line = Ui.Dashes();
    readonly Grid grid;

    public FrameworkElement Element => grid;

    public KeyValueView()
    {
        grid = Ui.Columns("*,Auto", 10, key.Margin(0, 7, 0, 7), value);
        Grid.SetColumnSpan(line, 2);
        grid.Children.Add(line);
    }

    public void Update(Row row, int index)
    {
        // The name of a reading is short and stays whole; a long value goes on in a second line. A program has it the other way round.
        if (grid.ColumnDefinitions[0].Width.IsStar)
        {
            (grid.ColumnDefinitions[0].Width, grid.ColumnDefinitions[1].Width) = (GridLength.Auto, new(1, GridUnitType.Star));
            value.Wrapped().Margin(0, 7, 0, 7).TextAlignment = TextAlignment.Right;
        }
        Update(row.Key, row.Value, row.Level, index);
    }
    public void Update(ProcessRow row, int index) => Update(row.Name, row.Value, Level.Normal, index);

    void Update(string name, string text, Level level, int index)
    {
        key.Set(name);
        value.Set(text);
        value.Foreground = Theme.Value(level, Theme.Ink);
        line.Visible(index > 0);
    }
}

/// <summary>"45" large and "%" small.</summary>
sealed class FigureView
{
    readonly Run number, unit;
    public TextBlock Element { get; }

    public FigureView()
    {
        Element = Ui.Bold("", 20);
        number = new Run();
        unit = Ui.Run("", Theme.Muted, strong: true, size: 12);
        Element.Inlines.Add(number);
        Element.Inlines.Add(unit);
    }

    public void Update(Figure? figure, Brush brush, double size = 20)
    {
        if (Element.FontSize != size) Element.FontSize = size;
        Element.Visible(figure is not null);
        if (figure is null) return;
        if (number.Text != figure.Value) number.Text = figure.Value;
        if (unit.Text != figure.Unit) unit.Text = figure.Unit;
        Element.Foreground = brush;
    }
}
