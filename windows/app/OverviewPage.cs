using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace Heron.App;

/// <summary>The Overview page: what this PC does right now, what else needs a look, and a tile for each part. Edit puts
/// check marks on the tiles and lets the user move them.</summary>
sealed class HomePage : IPage
{
    /// <summary>How much wider the chart is at rest: it grows in from the width of the wave.</summary>
    const double Wide = 1.06;

    readonly IShell shell;
    readonly TextBlock headline = Ui.Display("", 36), sentence = Ui.Text("", 14).Wrapped();
    readonly WaveView wave = new(74, Theme.HeroBack, Theme.HeroWave);
    readonly ChartView strip;
    readonly CompositeTransform stripWidth;
    readonly StackPanel tags = Ui.Row(6), also = Ui.Column(0);
    readonly List<Tag> tagViews = [];
    readonly List<ConcernView> alsoViews = [];
    readonly Border alsoSheet;
    readonly Button show, edit;
    readonly TextBlock showText = Ui.Semi("", 12), editText = Ui.Semi("Edit");
    readonly TilePanel tiles = new();
    readonly List<TileView> tileViews = [];
    readonly StackPanel normal, editor;
    readonly TileEditor cells;
    Section? about;
    bool editing, inside;

    public FrameworkElement Element { get; }
    public string About => shell.Model.Pc.Name;
    public FrameworkElement Controls => edit;

    public HomePage(IShell shell)
    {
        this.shell = shell;
        show = Ui.Button("Show", () => { if (about is { } section) shell.Go(PageId.Of(section)); }).Right();
        show.Content = showText;
        show.VerticalAlignment = VerticalAlignment.Top;
        show.Margin(0, 16, 20, 0);
        edit = Ui.Button("Edit", () => Edit(!editing));
        edit.Content = editText;
        var words = Ui.Column(3, Ui.Label("Right now", Theme.HeroLabel), headline, sentence, tags.Margin(0, 7, 0, 0)).Margin(20, 16, 20, 0);
        words.VerticalAlignment = VerticalAlignment.Top;
        // Under the pointer the wave becomes the chart it is drawn from.
        strip = new ChartView(56, scale: false, shell.System.TwelveHour);
        strip.Element.VerticalAlignment = VerticalAlignment.Bottom;
        strip.Element.Margin(20, 0, 20, 8);
        strip.Element.Opacity = 0;
        stripWidth = strip.Element.Transform(0.5, 0.5);
        stripWidth.ScaleX = Wide;
        var hero = new Grid { Height = 178, Background = Theme.HeroGround, CornerRadius = new(5), BorderBrush = Theme.Edge, BorderThickness = new(1) };
        foreach (var part in new[] { wave.Element, words, strip.Element, show }) hero.Children.Add(part);
        hero.OnHover(over => { inside = over; Hover(); });
        alsoSheet = Ui.Sheet(also, 14, 0);
        normal = Ui.Column(20, hero, alsoSheet, tiles);

        cells = new TileEditor(shell);
        editor = Ui.Column(14, Ui.Columns("*,Auto", 12,
            Ui.Text("Select the tiles to show. Drag a tile to change the order here and in the overview of the tray icon.", 13, Theme.Muted).Wrapped(),
            Ui.Link("Restore Defaults", () => shell.Model.Settings = shell.Model.Settings with { Order = new Settings().Order, HiddenTiles = [] })), cells.Element);
        editor.Visible(false);
        Element = PageParts.Page(PageParts.Widest, normal, editor);
    }

    void Hover()
    {
        // A level has no history, so there is no chart to show.
        var over = inside && about is not Section.Disk;
        Motion.Fade(wave.Element, !over, 0.5);
        Motion.Fade(tags, !over, over ? 0.2 : 0.35, over ? 0 : 0.2);
        Motion.Fade(strip.Element, over, 0.5);
        Motion.Widen(stripWidth, over ? 1 : Wide);
    }

    /// <summary>For windows/snap too.</summary>
    public void Edit(bool on)
    {
        editing = on;
        editText.Set(on ? "Done" : "Edit");
        edit.Named(on ? "Done" : "Edit");
        normal.Visible(!on);
        editor.Visible(on);
        Update();
    }

    public void Update()
    {
        if (editing) { cells.Update(shell.Model.Tiles, shell.Model.Settings.HiddenTiles); return; }
        var home = shell.Model.Home;
        headline.Set(home.Headline);
        sentence.Set(home.Sentence);
        var before = about;
        about = home.About;
        show.Visible(about is not null);
        if (about is { } section)
        {
            showText.Set($"Show {PageId.Of(section).Name}");
            show.Named(showText.Text);
        }
        if (inside && before != about) Hover();
        Theme.SetHero(home.Level);
        wave.Update(home.Crest);
        strip.Update(home.Wave, about is { } part ? PageId.Of(part).Name : "CPU", Theme.HeroLabel);
        tags.Sync(tagViews, home.Chips, () => new Tag());
        alsoSheet.Visible(home.Also.Count > 0);
        also.Sync(alsoViews, home.Also, () => new ConcernView(s => shell.Go(PageId.Of(s))));
        tiles.Sync(tileViews, home.Tiles, () => new TileView(s => shell.Go(PageId.Of(s))));
    }

    sealed class Tag : IView<string>
    {
        readonly TextBlock text = Ui.Semi("", 12);
        public FrameworkElement Element { get; }
        public Tag() => Element = new Border { Background = Theme.Sheet, CornerRadius = new(3), Padding = new(8, 3, 8, 3), Child = text };
        public void Update(string item, int index)
        {
            text.Set(item);
            // The value now, the limit it went over, the time of the wave.
            text.Foreground = index == 0 ? Theme.Ink : item.StartsWith("Last ", StringComparison.Ordinal) ? Theme.Muted : Theme.HeroLabel;
        }
    }

    sealed class ConcernView : IView<Concern>
    {
        readonly Border icon = new() { VerticalAlignment = VerticalAlignment.Center };
        readonly TextBlock title = Ui.Semi().Wrapped(), text = Ui.Text("", 11, Theme.Muted).Wrapped(), label = Ui.Semi("", 12);
        readonly FrameworkElement line = PageParts.Line(3);
        readonly Button show;
        Concern? shown;
        public FrameworkElement Element { get; }

        public ConcernView(Action<Section> open)
        {
            show = Ui.Button("Show", () => { if (shown is { } c) open(c.Section); });
            show.Content = label;
            show.VerticalAlignment = VerticalAlignment.Center;
            var words = Ui.Column(1, title, text).Margin(0, 9, 0, 9);
            words.VerticalAlignment = VerticalAlignment.Center;
            var row = Ui.Columns("Auto,*,Auto", 11, icon, words, show);
            row.MinHeight = 52;
            row.Children.Add(line);
            Element = row;
        }

        public void Update(Concern item, int index)
        {
            if (shown?.Level != item.Level) icon.Child = Icons.Warns(item.Level).Quiet();
            shown = item;
            title.Set(item.Title);
            text.Set(item.Text);
            label.Set($"Show {PageId.Of(item.Section).Name}");
            show.Named($"{label.Text}: {item.Title}");
            line.Visible(index > 0);
        }
    }

    sealed class TileView : IView<Tile>
    {
        readonly Button button;
        readonly TileFace face = new();
        Section? section;
        public FrameworkElement Element => button;

        public TileView(Action<Section> open)
        {
            button = Ui.Surface(face.Element, new(0), () => { if (section is { } s) open(s); }, sheet: true).Named("Tile");
            button.CornerRadius = new(5);
            button.VerticalAlignment = VerticalAlignment.Stretch;
        }

        public void Update(Tile tile, int index)
        {
            section = tile.Section;
            face.Update(tile);
            button.Named(string.Join(", ", new[] { tile.Title, tile.Value, tile.Note }.OfType<string>()));
        }
    }
}

/// <summary>What is on a tile: its icon and name, the value, a line about it, and the wave of the last ten minutes along its foot.</summary>
sealed class TileFace
{
    readonly Border icon = new();
    readonly TextBlock title = Ui.Semi(), value = Ui.Display("", 22), note = Ui.Text("", 11, Theme.Muted);
    readonly WaveView wave = new(32, Theme.Clear, Theme.Clear, faint: 0.28);
    (Section, bool)? drawn;

    public Grid Element { get; }

    public TileFace()
    {
        var words = Ui.Column(0, Ui.Columns("Auto,*", 7, icon, title), value.Margin(0, 5, 0, 0), note).Margin(14, 12, 14, 0);
        words.VerticalAlignment = VerticalAlignment.Top;
        Element = new Grid { Height = 134, Children = { wave.Element, words } };
    }

    public void Update(Tile tile)
    {
        var warns = tile.Level == Level.Warning;
        if (drawn != (tile.Section, warns))
        {
            drawn = (tile.Section, warns);
            icon.Child = (warns ? Icons.Warns(Level.Warning) : Icons.Tile(tile.Section)).Quiet();
        }
        title.Set(tile.Title);
        value.Set(tile.Value);
        value.Foreground = Theme.Value(tile.Level, Theme.Ink);
        note.Set(tile.Note);
        wave.Update(tile.Wave, Theme.Mark(tile.Section));
    }
}

/// <summary>Every tile of this PC with a check mark, in an order that the user can change.</summary>
sealed class TileEditor(IShell shell)
{
    readonly TilePanel panel = new TilePanel().Named("Tiles of the overview");
    readonly List<Cell> cells = [];
    Section? selected;

    public FrameworkElement Element => panel;

    public void Update(IReadOnlyList<Tile> tiles, IReadOnlyList<Section> hidden)
    {
        // The cells follow their sections, so the focus stays on the tile that moved.
        foreach (var gone in cells.Where(c => tiles.All(t => t.Section != c.Section)).ToList()) { cells.Remove(gone); panel.Children.Remove(gone.Element); }
        var last = tiles.Count(t => !hidden.Contains(t.Section)) == 1;
        for (var i = 0; i < tiles.Count; i++)
        {
            var at = cells.FindIndex(c => c.Section == tiles[i].Section);
            if (at < 0)
            {
                cells.Insert(i, new Cell(this, tiles[i].Section));
                panel.Children.Insert(i, cells[i].Element);
            }
            else if (at != i)
            {
                var cell = cells[at];
                cells.RemoveAt(at);
                cells.Insert(i, cell);
                panel.Children.Move((uint)at, (uint)i);
            }
            var shown = !hidden.Contains(tiles[i].Section);
            cells[i].Update(tiles[i], shown, locked: shown && last, selected == tiles[i].Section, i, tiles.Count);
        }
    }

    void Select(Section section)
    {
        selected = section;
        Update(shell.Model.Tiles, shell.Model.Settings.HiddenTiles);
    }

    void Move(Section section, int to)
    {
        selected = section;
        var place = cells.FindIndex(c => c.Section == section);
        if (to < 0 || to >= cells.Count || to == place) { Select(section); return; }
        // Among all sections: the ones that this PC does not have are stepped over.
        var target = cells[to].Section;
        var order = shell.Model.Settings.Order.ToList();
        var index = order.IndexOf(target);
        order.Remove(section);
        order.Insert(index, section);
        shell.Model.Settings = shell.Model.Settings with { Order = order };
    }

    void Show(Section section, bool on) => shell.Model.Settings = shell.Model.Settings with
    {
        HiddenTiles = on ? [.. shell.Model.Settings.HiddenTiles.Where(s => s != section)] : [.. shell.Model.Settings.HiddenTiles, section],
    };

    void Mark(int from, int over)
    {
        for (var i = 0; i < cells.Count; i++) cells[i].Mark(over: i == over && from != over, dragged: i == from);
    }

    sealed class Cell
    {
        readonly TileFace face = new();
        readonly CheckMark check;
        bool over;
        readonly Border ring = new() { BorderBrush = Theme.NavyText, BorderThickness = new(2), CornerRadius = new(5), IsHitTestVisible = false };
        readonly ContentControl holder;
        readonly MenuFlyoutItem earlier = new() { Text = "Move earlier" }, later = new() { Text = "Move later" }, hide = new();
        bool shown, chosen;

        public Section Section { get; }
        public FrameworkElement Element => holder;

        public Cell(TileEditor list, Section section)
        {
            Section = section;
            check = new CheckMark($"Show {PageId.Of(section).Name} in the overview", on => list.Show(section, on));
            check.Element.Right().Margin(0, 9, 8, 0).VerticalAlignment = VerticalAlignment.Top;
            var sheet = Ui.Sheet(face.Element, 0, 0);
            sheet.CornerRadius = new(5);
            holder = new ContentControl
            {
                Content = new Grid { Background = Theme.Clear, Children = { sheet, check.Element, ring } }, IsTabStop = true, UseSystemFocusVisuals = true,
                HorizontalContentAlignment = HorizontalAlignment.Stretch, KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden,
            };
            ToolTipService.SetToolTip(sheet, "Drag to change the order, or click it and press Alt+↑ or Alt+↓");
            foreach (var (key, step, item) in new[] { (VirtualKey.Up, -1, earlier), (VirtualKey.Down, 1, later) })
            {
                void Step() => list.Move(section, list.cells.FindIndex(c => c.Section == section) + step);
                var keys = new KeyboardAccelerator { Key = key, Modifiers = VirtualKeyModifiers.Menu, ScopeOwner = holder };
                keys.Invoked += (_, e) => { e.Handled = true; Step(); };
                holder.KeyboardAccelerators.Add(keys);
                item.Click += (_, _) => Step();
            }
            hide.Click += (_, _) => list.Show(section, !shown);
            holder.ContextFlyout = new MenuFlyout { Items = { earlier, later, hide } };
            Follow(list, sheet);
        }

        void Follow(TileEditor list, UIElement sheet)
        {
            int from = -1, over = -1;
            void End() { from = over = -1; list.Mark(-1, -1); }
            sheet.PointerPressed += (_, e) =>
            {
                if (!e.GetCurrentPoint(sheet).Properties.IsLeftButtonPressed || !sheet.CapturePointer(e.Pointer)) return;
                from = over = list.cells.FindIndex(c => c.Section == Section);
                holder.Focus(FocusState.Pointer);
                e.Handled = true;
            };
            sheet.PointerMoved += (_, e) =>
            {
                if (from < 0) return;
                over = list.panel.PlaceAt(e.GetCurrentPoint(list.panel).Position);
                list.Mark(over == from ? -1 : from, over);
            };
            sheet.PointerReleased += (_, e) =>
            {
                var (start, to) = (from, over);
                End();
                sheet.ReleasePointerCapture(e.Pointer);
                if (start >= 0) list.Move(Section, to);
            };
            sheet.PointerCaptureLost += (_, _) => End();
        }

        public void Mark(bool over, bool dragged)
        {
            this.over = over;
            ring.Visible(over || chosen);
            holder.Opacity = dragged ? 0.45 : 1;
        }

        public void Update(Tile tile, bool on, bool locked, bool chosen, int place, int count)
        {
            (shown, this.chosen) = (on, chosen);
            face.Update(tile);
            face.Element.Opacity = on ? 1 : 0.5;
            // An empty overview would show nothing: the last tile stays.
            check.Set(on);
            check.Enabled = !locked;
            hide.Text = on ? "Hide from the overview" : "Show in the overview";
            hide.IsEnabled = !locked;
            (earlier.IsEnabled, later.IsEnabled) = (place > 0, place < count - 1);
            ring.Visible(over || chosen);
            AutomationProperties.SetName(holder, on ? $"{tile.Title}, {place + 1} of {count}" : $"{tile.Title}, hidden");
        }
    }
}
