using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace Heron.App;

/// <summary>The search of the window: a text, and the pages it finds in a list below. ↑ and ↓ choose one, Return opens it.
/// The list of WinUI's own search box is only as wide as the box, and cuts the names.</summary>
sealed class SearchBox
{
    const double ListWidth = 230, High = 36;

    readonly Func<IReadOnlyCollection<Section>> parts;
    readonly Action<PageId> open;
    readonly TextBox box = new TextBox { PlaceholderText = "Search", Width = 168, Height = High }.Named("Search the pages and settings");
    readonly StackPanel list = Ui.Column(1);
    readonly TextBlock none = Ui.Text("", 12, Theme.Muted).Wrapped().Margin(8, 6, 8, 6);
    readonly Popup popup;
    readonly List<(PageId Page, Button Button, Border Face)> rows = [];
    int chosen;

    public Grid Element { get; }
    public double Width { set { box.Width = value; popup.HorizontalOffset = value - ListWidth; } }

    /// <param name="parts">The parts that this PC has.</param>
    public SearchBox(Func<IReadOnlyCollection<Section>> parts, Action<PageId> open)
    {
        (this.parts, this.open) = (parts, open);
        var sheet = Ui.Sheet(new ScrollViewer { Content = list, IsTabStop = false, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, MaxHeight = 420 }, 5, 5);
        sheet.Width = ListWidth;
        popup = new Popup { Child = sheet, VerticalOffset = High + 4, HorizontalOffset = box.Width - ListWidth };
        Element = new Grid { VerticalAlignment = VerticalAlignment.Center, Children = { box, popup } };
        AutomationProperties.SetLiveSetting(none, AutomationLiveSetting.Polite);
        box.TextChanged += (_, _) => Find();
        box.GotFocus += (_, _) => Find();
        box.LostFocus += (_, _) => popup.IsOpen = false;
        box.PreviewKeyDown += (_, e) => e.Handled = Take(e.Key);
        var find = new KeyboardAccelerator { Key = VirtualKey.F, Modifiers = VirtualKeyModifiers.Control };
        find.Invoked += (_, e) => { e.Handled = true; box.Focus(FocusState.Keyboard); box.SelectAll(); };
        Element.KeyboardAccelerators.Add(find);
        Element.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
    }

    /// <summary>For windows/snap.</summary>
    public void Show(string text) { box.Text = text; Find(); }

    void Find()
    {
        var text = box.Text.Trim();
        rows.Clear();
        list.Children.Clear();
        foreach (var match in PageSearch.Find(text, parts()))
        {
            var name = Ui.Semi(match.Page.Name);
            FrameworkElement words = match.Term is { } term ? Ui.Column(0, name, Ui.Text(term, 11, Theme.Muted)) : name;
            var icon = Icons.Icon(Icons.Of(match.Page), 16, match.Page.Section is { } s ? Theme.Mark(s) : Theme.Muted).Quiet();
            var face = new Border { CornerRadius = new(4), Padding = new(8, 6, 8, 6), Child = Ui.Columns("Auto,*", 9, icon, words) };
            var button = Ui.Surface(face, new(0), () => Open(match.Page), sheet: false).Named(match.Term is null ? match.Page.Name : $"{match.Page.Name}, {match.Term}");
            button.BorderThickness = new(0);
            // The keyboard stays in the box: without it the list closes before the click.
            button.AllowFocusOnInteraction = button.IsTabStop = false;
            rows.Add((match.Page, button, face));
            list.Children.Add(button);
        }
        if (rows.Count == 0)
        {
            none.Set($"No results for “{text}”");
            list.Children.Add(none);
        }
        popup.IsOpen = text.Length > 0;
        Choose(0);
    }

    void Choose(int index)
    {
        chosen = Math.Clamp(index, 0, Math.Max(0, rows.Count - 1));
        for (var i = 0; i < rows.Count; i++) rows[i].Face.Background = i == chosen ? Theme.Selected : Theme.Clear;
        if (rows.Count == 0)
        {
            AutomationProperties.SetItemStatus(box, popup.IsOpen ? none.Text : "");
            return;
        }
        rows[chosen].Button.StartBringIntoView();
        AutomationProperties.SetItemStatus(box, $"{AutomationProperties.GetName(rows[chosen].Button)}, {chosen + 1} of {rows.Count}");
    }

    bool Take(VirtualKey key)
    {
        if (!popup.IsOpen) return false;
        switch (key)
        {
            case VirtualKey.Down: Choose(chosen + 1); return true;
            case VirtualKey.Up: Choose(chosen - 1); return true;
            case VirtualKey.Enter when rows.Count > 0: Open(rows[chosen].Page); return true;
            case VirtualKey.Escape: box.Text = ""; return true;
            default: return false;
        }
    }

    void Open(PageId page)
    {
        box.Text = "";
        popup.IsOpen = false;
        open(page);
    }
}
