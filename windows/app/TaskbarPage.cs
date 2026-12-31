using System.Globalization;
using System.Runtime.InteropServices.WindowsRuntime;
using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.System;

namespace Heron.App;

/// <summary>The Taskbar page: the strip as it is on the taskbar, what its items have in common, the items in their order, and
/// the options of the selected one. It is the Menu bar page of the Mac, and the tray icon of Windows.</summary>
sealed class TaskbarPage : IPage
{
    static readonly Section[] tips = [Section.Cpu, Section.Memory, Section.Ai, Section.Network, Section.Battery];

    readonly IShell shell;
    readonly StripPreview preview;
    readonly Segments<bool> load, ground, colours, places;
    readonly TextBlock count = PageParts.About();
    readonly TextBlock noRoom = PageParts.About("The taskbar has no room for these items now, so only the tray icon shows. Close some apps or turn an item off.").Wrapped();
    readonly Option icon, colour, red, labels;
    readonly Switch iconSwitch, redSwitch;
    readonly StackPanel cards = Ui.Column(0);
    readonly List<(Section Section, Tick Tick)> cardTicks = [];
    readonly Segments<StripSpacing> spacing;
    readonly ItemList items;
    readonly ContentControl detail = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch, IsTabStop = false };
    readonly Segments<TrayIcon> shows;
    readonly List<(Section Section, Chip Chip)> tooltip = [];
    Section selected = Section.Cpu;
    ItemDetail? open;
    bool busy;
    bool? dark;

    public FrameworkElement Element { get; }

    public TaskbarPage(IShell shell)
    {
        this.shell = shell;
        preview = new StripPreview(shell);
        load = new("Preview", [(false, "Normal"), (true, "Busy")], on => { busy = on; Update(); });
        ground = new("Taskbar of the preview", [(false, "Light"), (true, "Dark")], on => { dark = on; Update(); });

        iconSwitch = new("Show the Heron icon before the items", on => ChangeStrip(s => s with { Icon = on }));
        colours = new("Colour", [(false, "Monochrome"), (true, "Metric")], on => ChangeStrip(s => s with { MetricColours = on }));
        spacing = new("Spacing", [(StripSpacing.Compact, "Compact"), (StripSpacing.Regular, "Regular"), (StripSpacing.Wide, "Wide")],
            one => ChangeStrip(s => s with { Spacing = one }));
        redSwitch = new("Red warnings", on => Change(s => s with { RedWarnings = on }));
        places = new("Labels", [(false, "Beside"), (true, "Above")], on => ChangeStrip(s => s with { LabelsAbove = on }));
        icon = new("Heron icon", "Show the Heron icon before the items", iconSwitch.Element, first: true);
        colour = new("Colour", "Metric colours, or the taskbar’s own ink", colours.Element, below: true);
        red = new("Red warnings", "Busy for a minute, nearly full, low battery, or an AI limit running low", redSwitch.Element);
        labels = new("Labels", "Beside the value, or stacked above it", places.Element, below: true);
        var look = Ui.Sheet(Ui.Column(0, icon.Element, colour.Element,
            new Option("Spacing", "Room between items", spacing.Element, below: true).Element, red.Element, labels.Element), 20, 4);

        shows = new("Icon shows", [(TrayIcon.Heron, "Heron"), (TrayIcon.Cpu, "CPU %"), (TrayIcon.Memory, "Memory %"), (TrayIcon.Ai, "AI %")],
            choice => Change(s => s with { TrayIcon = choice }));
        var chips = new Flow();
        foreach (var section in tips)
        {
            var chip = new Chip($"{Name(section)} in the tooltip", Name(section), on => Change(s => s with
            {
                // In the order of the overview, whatever the order of the clicks.
                Tooltip = [.. s.Order.Where(o => o == section ? on : s.Tooltip.Contains(o))],
            }));
            tooltip.Add((section, chip));
            chips.Children.Add(chip.Element);
        }
        var tray = Ui.Sheet(Ui.Column(0, Ui.Label("Tray icon").Margin(0, 10, 0, 0),
            new Option("Icon shows", "The one icon beside the clock. Windows gives it no room for text", shows.Element, below: true, first: true).Element,
            new Option("In the tooltip", null, chips, below: true).Element,
            PageParts.About("Windows hides new icons. Open the hidden icons (the arrow beside the clock) and drag Heron to the taskbar to keep it in view.")
                .Wrapped().Margin(0, 0, 0, 12)), 20, 4);

        items = new ItemList(section => { selected = section; Update(); }, ChangeStrip);
        var list = Ui.Sheet(Ui.Column(8, Ui.Columns("*,Auto", 8, Ui.Label("Items · in taskbar order"), count).Margin(6, 0, 6, 0), items.Element), 14, 14);
        var head = Ui.Columns("*,Auto,Auto", 10, Ui.Label("In your taskbar"), load.Element, ground.Element);
        var overview = Ui.Sheet(Ui.Column(0, Ui.Label("Cards of the overview").Margin(0, 10, 0, 2),
            PageParts.About("What opens from the tray icon. The order is that of the Overview page.").Wrapped().Margin(0, 0, 0, 6), cards), 20, 6);
        Element = PageParts.Page(PageParts.Widest,
            Ui.Sheet(Ui.Column(12, head, preview.Element, noRoom), 20, 14),
            new BalancedPanel { Children = { Ui.Column(16, look, tray), Ui.Column(16, list, Ui.Sheet(detail, 20, 14), overview) } });
    }

    /// <summary>A check mark for each card. The last one stays: an empty overview would show nothing.</summary>
    void ShowCards(Settings settings, IReadOnlyList<Section> parts)
    {
        if (!cardTicks.Select(c => c.Section).SequenceEqual(parts))
        {
            cardTicks.Clear();
            cards.Children.Clear();
            foreach (var section in parts)
            {
                var tick = new Tick($"Show the card {Name(section)}", Name(section), Ui.Text(), on => Change(s => s with
                {
                    Hidden = on ? [.. s.Hidden.Where(h => h != section)] : [.. s.Hidden, section],
                }));
                cardTicks.Add((section, tick));
                cards.Children.Add(tick.Element);
            }
        }
        var shown = parts.Count(p => !settings.Hidden.Contains(p));
        foreach (var (section, tick) in cardTicks)
        {
            tick.Set(!settings.Hidden.Contains(section));
            ((Control)tick.Element).IsEnabled = shown > 1 || settings.Hidden.Contains(section);
        }
    }

    /// <summary>For windows/snap.</summary>
    public void Show(Section section, bool atWork, bool onDark) { (selected, busy, dark) = (section, atWork, onDark); Update(); }

    internal static string Name(Section section) => section switch { Section.Cpu => "CPU", Section.Gpu => "GPU", Section.Ai => "AI Usage", _ => section.ToString() };

    void Change(Func<Settings, Settings> change) => shell.Model.Settings = change(shell.Model.Settings);
    void ChangeStrip(Func<StripSettings, StripSettings> change) => Change(s => s with { Strip = change(s.Strip) });

    public void Update()
    {
        var model = shell.Model;
        var (settings, strip) = (model.Settings, model.Settings.Strip);
        var onDark = dark ?? Theme.TaskbarDark;
        load.Set(busy);
        ground.Set(onDark);
        preview.Update(model.Strip(busy), model.Tray, onDark);
        noRoom.Visible(shell.StripHasNoRoom);

        // A part that this PC does not have is not in the list.
        var known = model.Parts;
        List<StripItem> there = [.. strip.Items.Where(i => i.Section == Section.Ai || !model.HasReadings || known.Contains(i.Section))];
        if (there.All(i => i.Section != selected)) selected = there[0].Section;
        var one = strip.Of(selected);
        var on = there.Count(i => i.On);
        count.Set($"{on} shown");
        items.Update(there, strip, selected);

        iconSwitch.Set(strip.Icon);
        icon.Grey(on == 0 ? "Turn on at least one item first" : null);
        colours.Set(strip.MetricColours);
        colour.Grey(selected == Section.Disk ? "No metric colour for Disk: it uses the taskbar’s ink" : null);
        spacing.Set(strip.Spacing);
        redSwitch.Set(settings.RedWarnings);
        red.Grey(selected switch
        {
            Section.Network => "A fast transfer is never a problem: Network never turns red",
            Section.Memory => "Windows tells no memory pressure: Memory never turns red",
            _ => null,
        });
        places.Set(strip.LabelsAbove);
        var what = $"{Name(selected)} as {Looks.Name(selected, one.Look)}";
        labels.Grey(selected == Section.Ai ? null : Looks.Label(selected, one.Look) switch
        {
            LabelPlace.Tag => null,
            LabelPlace.OverBar => $"{what} keeps its label over the bar",
            _ => selected == Section.Battery ? "Battery shows its icon, not a label" : $"{what} has no label",
        });

        if (open?.Section != selected)
        {
            open = new ItemDetail(selected, shell, ChangeStrip);
            detail.Content = open.Element;
        }
        open.Update(one, strip);

        shows.Set(settings.TrayIcon);
        ShowCards(settings, known);
        foreach (var (section, chip) in tooltip)
        {
            chip.Set(settings.Tooltip.Contains(section));
            chip.Element.Visible(section == Section.Ai || known.Contains(section));
        }
    }
}

/// <summary>The end of a taskbar with the strip on it.</summary>
sealed class StripPreview
{
    readonly IShell shell;
    readonly SolidColorBrush ground = new(), ink = new(), warning = new();
    readonly Image image = new() { Stretch = Stretch.Uniform, HorizontalAlignment = HorizontalAlignment.Right };
    readonly TextBlock empty, number, time, date;
    readonly FrameworkElement glyph, redGlyph;
    string? drawn;

    public FrameworkElement Element { get; }

    public StripPreview(IShell shell)
    {
        this.shell = shell;
        empty = Ui.Text("Nothing is shown yet. Turn on an item below.", 12.5, ink).Right();
        number = Ui.Bold("", 17, ink);
        number.HorizontalAlignment = HorizontalAlignment.Center;
        number.CharacterSpacing = -40;
        (glyph, redGlyph) = (Icons.Glyph(20, ink), Icons.Glyph(20, warning));
        (time, date) = (Ui.Text("", 12, ink).Right(), Ui.Text("", 12, ink).Right());
        var clock = Ui.Column(0, time, date);
        clock.VerticalAlignment = VerticalAlignment.Center;
        Element = new Border
        {
            Height = 48, CornerRadius = new(4), Background = ground, Padding = new(14, 0, 14, 0),
            Child = Ui.Columns("*,Auto,Auto,Auto", 14, new Grid { Children = { image, empty } }, Icons.Icon(Icons.ChevronUp, 12, ink),
                new Grid { Width = 26, Height = 24, Children = { glyph, redGlyph, number } }, clock),
        };
    }

    public void Update(Strip strip, Tray tray, bool dark)
    {
        ground.Color = Theme.Rgb(Palette.Taskbar.In(dark));
        ink.Color = Theme.Rgb(Palette.Ink.In(dark));
        warning.Color = Theme.Rgb(Palette.Warning.In(dark));
        var alarm = tray.Level == Level.Warning;
        glyph.Visible(tray.Text is null && !alarm);
        redGlyph.Visible(tray.Text is null && alarm);
        number.Show(tray.Text);
        number.Foreground = alarm ? warning : ink;
        var now = DateTime.Now;
        time.Set(now.ToString(shell.System.TwelveHour ? "h:mm tt" : "HH:mm", CultureInfo.InvariantCulture));
        date.Set(now.ToString("d", CultureInfo.CurrentCulture));

        empty.Visible(strip.Parts.Count == 0);
        image.Visible(strip.Parts.Count > 0);
        Element.Named($"Preview of the taskbar: {strip.Spoken}");
        if (strip.Parts.Count == 0) return;
        var scale = Element.XamlRoot?.RasterizationScale ?? 1;
        var wanted = $"{dark} {scale} {strip.Key}";
        if (wanted == drawn) return;
        drawn = wanted;
        int width = (int)Math.Ceiling(StripPicture.Width(strip, dark, scale) * scale), height = (int)Math.Ceiling(40 * scale);
        var pixels = new byte[width * height * 4];
        unsafe { fixed (byte* start = pixels) StripPicture.Draw(start, width, height, scale, strip, dark, 0); }
        var picture = new WriteableBitmap(width, height);
        pixels.CopyTo(picture.PixelBuffer);
        picture.Invalidate();
        image.Source = picture;
        // A strip that is too wide gets smaller; it never gets larger than on the taskbar.
        (image.MaxWidth, image.MaxHeight) = (width / scale, height / scale);
    }
}

/// <summary>The items in their order: a switch for each, the grip or Alt+↑ and Alt+↓ to move them.</summary>
sealed class ItemList
{
    const double High = 52;
    const string Grip = "M9.5 7h.01M14.5 7h.01M9.5 12h.01M14.5 12h.01M9.5 17h.01M14.5 17h.01";

    readonly Action<Section> select;
    readonly Action<Func<StripSettings, StripSettings>> change;
    readonly StackPanel panel = Ui.Column(0).Named("Items in taskbar order");
    readonly List<RowView> rows = [];

    public FrameworkElement Element => panel;

    public ItemList(Action<Section> select, Action<Func<StripSettings, StripSettings>> change) => (this.select, this.change) = (select, change);

    public void Update(IReadOnlyList<StripItem> items, StripSettings strip, Section selected)
    {
        // The views follow their sections, so the focus stays on the item that moved.
        foreach (var gone in rows.Where(r => items.All(i => i.Section != r.Section)).ToList())
        {
            rows.Remove(gone);
            panel.Children.Remove(gone.Element);
        }
        for (var i = 0; i < items.Count; i++)
        {
            var at = rows.FindIndex(r => r.Section == items[i].Section);
            if (at < 0)
            {
                rows.Insert(i, new RowView(this, items[i].Section));
                panel.Children.Insert(i, rows[i].Element);
            }
            else if (at != i)
            {
                var row = rows[at];
                rows.RemoveAt(at);
                rows.Insert(i, row);
                panel.Children.Move((uint)at, (uint)i);
            }
            rows[i].Update(items[i], strip, items[i].Section == selected);
        }
    }

    /// <summary>Puts an item at a place in the list that the user sees.</summary>
    void Move(Section section, int to)
    {
        if (to < 0 || to >= rows.Count || rows[to].Section == section) return;
        var target = rows[to].Section;
        change(s => s.Move(section, s.Items.ToList().FindIndex(i => i.Section == target)));
        select(section);
    }

    int PlaceOf(Section section) => rows.FindIndex(r => r.Section == section);

    void Mark(int from, int over)
    {
        for (var i = 0; i < rows.Count; i++) rows[i].Mark(above: i == over && over < from, below: i == over && over > from, dragged: i == from);
    }

    sealed class RowView
    {
        readonly Border face, above, below;
        readonly TextBlock about = Ui.Text("", 12, Theme.Muted);
        readonly Button pick;
        readonly Switch toggle;

        public Section Section { get; }
        public FrameworkElement Element { get; }

        public RowView(ItemList list, Section section)
        {
            Section = section;
            var name = TaskbarPage.Name(section);
            var grip = new Border { Width = 24, Background = Theme.Clear, Child = Icons.Icon(Grip, 24, Theme.Muted), ManipulationMode = ManipulationModes.None }.Quiet();
            ToolTipService.SetToolTip(grip, "Drag to reorder, or select the item and press Alt+↑ or Alt+↓");
            Follow(list, grip);
            var words = Ui.Column(0, Ui.Semi(name, 14), about);
            words.VerticalAlignment = VerticalAlignment.Center;
            var content = Ui.Columns("Auto,*", 10, Icons.Icon(Icons.Of(section), 18, Theme.Colour(section)), words);
            pick = Ui.Surface(content, new(4, 0, 4, 0), () => list.select(section), sheet: false).Named(name);
            pick.BorderThickness = new(0);
            pick.VerticalAlignment = VerticalAlignment.Stretch;
            pick.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
            var menu = new MenuFlyout();
            foreach (var (key, step, text) in new[] { (VirtualKey.Up, -1, "Move up"), (VirtualKey.Down, 1, "Move down") })
            {
                void Step() => list.Move(section, list.PlaceOf(section) + step);
                var keys = new KeyboardAccelerator { Key = key, Modifiers = VirtualKeyModifiers.Menu, ScopeOwner = pick };
                keys.Invoked += (_, e) => { e.Handled = true; Step(); };
                pick.KeyboardAccelerators.Add(keys);
                var item = new MenuFlyoutItem { Text = text };
                item.Click += (_, _) => Step();
                menu.Items.Add(item);
            }
            pick.ContextFlyout = menu;
            toggle = new Switch($"Show {name} in the taskbar", on => { list.change(s => s.Change(section, i => i with { On = on })); list.select(section); });
            face = new Border
            {
                CornerRadius = new(4), BorderThickness = new(1), Padding = new(2, 0, 8, 0), Child = Ui.Columns("Auto,*,Auto", 4, grip, pick, toggle.Element),
            };
            above = Line(VerticalAlignment.Top);
            below = Line(VerticalAlignment.Bottom);
            Element = new Grid { Height = High, Children = { face, above, below } };
        }

        static Border Line(VerticalAlignment side) => new() { Height = 2, Background = Theme.NavyText, VerticalAlignment = side, Visibility = Visibility.Collapsed };

        void Follow(ItemList list, UIElement grip)
        {
            int from = -1, over = -1;
            void End() { from = over = -1; list.Mark(-1, -1); }
            grip.PointerPressed += (_, e) =>
            {
                if (!e.GetCurrentPoint(grip).Properties.IsLeftButtonPressed || !grip.CapturePointer(e.Pointer)) return;
                from = over = list.PlaceOf(Section);
                list.Mark(from, over);
                e.Handled = true;
            };
            grip.PointerMoved += (_, e) =>
            {
                if (from < 0) return;
                over = Math.Clamp((int)(e.GetCurrentPoint(list.panel).Position.Y / High), 0, list.rows.Count - 1);
                list.Mark(from, over);
            };
            grip.PointerReleased += (_, e) =>
            {
                var (start, to) = (from, over);
                End();
                grip.ReleasePointerCapture(e.Pointer);
                if (start >= 0) list.Move(Section, to);
            };
            grip.PointerCaptureLost += (_, _) => End();
        }

        public void Mark(bool above, bool below, bool dragged)
        {
            this.above.Visible(above);
            this.below.Visible(below);
            face.Opacity = dragged ? 0.45 : 1;
        }

        public void Update(StripItem item, StripSettings strip, bool chosen)
        {
            about.Set(Looks.About(item, strip));
            toggle.Set(item.On);
            face.Background = chosen ? Theme.Stock : Theme.Clear;
            face.BorderBrush = chosen ? Theme.Edge : Theme.Clear;
            AutomationProperties.SetItemStatus(pick, chosen ? $"Selected. {about.Text}" : about.Text);
        }
    }
}

/// <summary>The options of one item.</summary>
sealed class ItemDetail
{
    readonly IShell shell;
    readonly Action<Func<StripSettings, StripSettings>> change;
    readonly TextBlock about = PageParts.About().Wrapped();
    readonly List<Action<StripItem, StripSettings>> updates = [];

    public Section Section { get; }
    public FrameworkElement Element { get; }

    public ItemDetail(Section section, IShell shell, Action<Func<StripSettings, StripSettings>> change)
    {
        (Section, this.shell, this.change) = (section, shell, change);
        var column = Ui.Column(4, Ui.Label("Selected item"), Ui.Heading(TaskbarPage.Name(section), 22), about);
        if (section == Section.Ai) AddLimits(column); else AddLooks(column);
        if (section == Section.Disk) AddDrives(column);
        if (section == Section.Network)
        {
            var units = new Segments<bool>("Units", [(false, "Bytes"), (true, "Bits")],
                on => shell.Model.Settings = shell.Model.Settings with { NetworkInBits = on });
            column.Children.Add(new Option("Units", "Bytes like File Explorer, or bits like your internet plan. Everywhere in Heron", units.Element, below: true)
                .Element.Margin(0, 8, 0, 0));
            updates.Add((_, _) => units.Set(shell.Model.Settings.NetworkInBits));
        }
        Element = column;
    }

    public void Update(StripItem item, StripSettings strip)
    {
        var what = Section switch
        {
            Section.Cpu => "How busy the processor is",
            Section.Gpu => "How busy the graphics card is",
            Section.Memory => "How much of the memory is in use",
            Section.Network => "Download and upload speed",
            Section.Disk => "Space on your drives",
            Section.Battery => "Charge",
            _ => "The AI limits you choose",
        };
        about.Set($"{what} · {(item.On ? "In the taskbar" : "Hidden")}");
        foreach (var update in updates) update(item, strip);
    }

    /// <summary>Which drives the item reads. The list is made each time it opens: a drive can come and go.</summary>
    void AddDrives(StackPanel column)
    {
        var text = Ui.Text();
        var menu = new MenuFlyout { Placement = FlyoutPlacementMode.BottomEdgeAlignedRight };
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            foreach (var drive in shell.Model.Drives)
            {
                var item = new ToggleMenuFlyoutItem { Text = drive.About is { } about ? $"{drive.Name} {about}" : drive.Name, IsChecked = drive.OnStrip };
                item.Click += (_, _) => shell.Model.ShowDriveOnStrip(drive.Name, item.IsChecked);
                menu.Items.Add(item);
            }
        };
        var button = Ui.Button("Drives", () => { });
        button.Content = Ui.Row(8, text, Icons.Icon(Icons.PopUp, 13, Theme.Muted).Quiet());
        button.Padding = new(11, 3, 7, 4);
        button.MinHeight = 28;
        button.Flyout = menu;
        column.Children.Add(new Option("Drives", "Each one is its own item", button).Element.Margin(0, 8, 0, 0));
        updates.Add((_, _) =>
        {
            var names = shell.Model.Drives.Where(d => d.OnStrip).Select(d => d.Name).ToList();
            text.Set(names.Count > 1 ? $"{string.Join(", ", names[..^1])} and {names[^1]}" : names.FirstOrDefault() ?? "None");
            button.Named($"Drives: {text.Text}");
        });
    }

    void AddLooks(StackPanel column)
    {
        var word = Section == Section.Disk ? shell.Model.Drives.FirstOrDefault(d => d.OnStrip)?.Name ?? "C:" : Looks.Word(Section);
        var text = PageParts.About();
        var label = new Switch($"Show the label of {TaskbarPage.Name(Section)}", on => change(s => s.Change(Section, i => i with { Label = on })));
        column.Children.Add(Ui.Columns("*,Auto,Auto", 8, Ui.Label("Shows as"), text, label.Element).Margin(0, 8, 0, 0));
        var chips = new Flow();
        foreach (var look in Looks.Of(Section))
        {
            var chip = new Chip($"Shows as: {Looks.Name(Section, look)}", Looks.Name(Section, look),
                _ => change(s => s.Change(Section, i => i with { Look = look })), one: true);
            chips.Children.Add(chip.Element);
            updates.Add((item, _) => chip.Set(item.Look == look));
        }
        column.Children.Add(chips.Margin(0, 4, 0, 6));
        updates.Add((item, _) =>
        {
            var has = Looks.Label(Section, item.Look) is not null;
            text.Set(has ? $"Label “{word}”" : "No label");
            label.Set(has && item.Label);
            label.Enabled = has;
            label.Element.Opacity = text.Opacity = has ? 1 : 0.45;
        });
    }

    // MARK: AI usage

    void AddLimits(StackPanel column)
    {
        var mode = new Segments<bool>("Shows", [(false, "Most urgent"), (true, "Chosen")], on => change(s => s with { OnlyChosen = on }));
        column.Children.Add(new Option("Shows", "The limits running out first, or exactly the ones ticked below", mode.Element, below: true, first: true).Element);

        var count = PageParts.About();
        var list = Ui.Column(0);
        var well = new ContentControl
        {
            IsTabStop = false, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Content = new Border
            {
                Background = Theme.Stock, BorderBrush = Theme.Edge, BorderThickness = new(1), CornerRadius = new(4), Padding = new(12, 4, 12, 8), Child = list,
            },
        };
        var none = PageParts.About("Add an account in AI Accounts to choose its limits.").Wrapped();
        column.Children.Add(Ui.Columns("*,Auto", 8, Ui.Label("Limits in the taskbar"), count).Margin(0, 6, 0, 4));
        column.Children.Add(none);
        column.Children.Add(well.Margin(0, 0, 0, 8));
        List<(string Id, Tick Tick, TextBlock Value)> ticks = [];
        string? made = null;
        updates.Add((_, strip) =>
        {
            mode.Set(strip.OnlyChosen);
            var choices = shell.Model.StripChoices;
            var now = string.Join('|', choices.Select(c => $"{c.Id} {c.Provider} {c.Account} {c.Title}"));
            if (now != made)
            {
                made = now;
                list.Children.Clear();
                ticks.Clear();
                foreach (var account in choices.GroupBy(c => c.AccountId))
                {
                    var first = account.First();
                    list.Children.Add(Ui.Columns("Auto,*", 8, Ui.Bold(first.Provider, 13), PageParts.About(first.Account)).Margin(0, 6, 0, 0));
                    foreach (var choice in account)
                    {
                        var value = PageParts.About();
                        var tick = new Tick($"Show {first.Provider} {choice.Title} in the taskbar", choice.Title, value, on => change(s => s with
                        {
                            Chosen = on ? [.. s.Chosen, choice.Id] : [.. s.Chosen.Where(c => c != choice.Id)],
                        }));
                        ticks.Add((choice.Id, tick, value));
                        list.Children.Add(tick.Element);
                    }
                }
            }
            foreach (var (id, tick, value) in ticks)
            {
                tick.Set(strip.Chosen.Contains(id));
                value.Set(choices.First(c => c.Id == id).Value);
            }
            none.Visible(choices.Count == 0);
            well.Visible(choices.Count > 0);
            count.Show(choices.Count == 0 ? null : $"{choices.Count(c => strip.Chosen.Contains(c.Id))} of {choices.Count} chosen");
            well.IsEnabled = strip.OnlyChosen;
            well.Opacity = strip.OnlyChosen ? 1 : 0.45;
        });

        var many = new Segments<int>("How many", [(0, "Icon only"), .. Enumerable.Range(1, 5).Select(n => (n, $"{n}"))], n => change(s => s with { Limits = n }));
        var always = new Switch("Always show limits, not only those running out", on => change(s => s with { AlwaysShow = on }));
        var names = new Segments<bool>("Providers as", [(false, "Logo"), (true, "Name")], on => change(s => s with { ProviderNames = on }));
        var title = new Switch("Show the limit’s name", on => change(s => s with { LimitNames = on }));
        Option howMany = new("How many", "For Most urgent; more show as “+N”", many.Element, below: true);
        Option all = new("Always show", "Running out, use it or lose it, then used up", always.Element);
        column.Children.Add(Ui.Column(0, howMany.Element, all.Element,
            new Option("Providers as", "Its logo, or its name", names.Element, below: true).Element,
            new Option("Show the limit’s name", "“WEEKLY 62%” or just “62%”", title.Element).Element));
        updates.Add((_, strip) =>
        {
            many.Set(strip.Limits);
            always.Set(strip.AlwaysShow);
            names.Set(strip.ProviderNames);
            title.Set(strip.LimitNames);
            howMany.Grey(strip.OnlyChosen ? "For Most urgent only" : null);
            all.Grey(strip.OnlyChosen ? "For Most urgent only" : null);
        });
    }
}
