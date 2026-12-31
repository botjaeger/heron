using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Heron.App;

/// <summary>The page of one part of the PC: one chart, the readings under it that it draws, then the lists.</summary>
sealed class HardwarePage : IPage
{
    readonly IShell shell;
    readonly Section section;
    readonly Segments<int> range;
    readonly TextBlock value = Ui.Display("", 36), about = Ui.Text("", 13, Theme.Muted).Wrapped();
    readonly ChartView chart;
    readonly Grid strip = new();
    readonly List<ReadingView> readingViews = [];
    readonly BalancedPanel lists = new();
    readonly List<GroupView> groupViews = [];
    readonly FrameworkElement readings;
    readonly StackPanel coreGroup;
    readonly Grid cores = new() { ColumnSpacing = 6, RowSpacing = 12 };
    readonly List<CoreView> coreViews = [];
    readonly Action<Settings> options;
    string? picked;
    int? core;

    public FrameworkElement Element { get; }
    public string? About { get; private set; }
    public FrameworkElement Controls { get; }

    public HardwarePage(IShell shell, PageId page)
    {
        (this.shell, section) = (shell, page.Section!.Value);
        range = new("Time span", [(60, "1m"), (600, "10m"), (3600, "1h"), (86400, "24h")], seconds => Change(s => s with { GraphSeconds = seconds }));
        (var menu, options) = Menu();
        Controls = Ui.Row(10, range.Element, menu);

        chart = new ChartView(210, scale: true, shell.System.TwelveHour);
        about.VerticalAlignment = VerticalAlignment.Bottom;
        about.Margin(0, 0, 0, 7);
        chart.Names.VerticalAlignment = VerticalAlignment.Bottom;
        chart.Names.Margin(0, 0, 0, 7);
        var top = Ui.Column(12, Ui.Columns("Auto,*,Auto", 10, value, about, chart.Names), chart.Element).Margin(18, 14, 18, 12);
        // The strip goes from edge to edge, so the sheet itself has no room round it.
        Element = PageParts.Page(PageParts.Widest, readings = Ui.Sheet(Ui.Column(0, top, Ui.Dashes(), strip), 0, 0),
            coreGroup = PageParts.Group("Logical Processors", Ui.Sheet(cores, 14, 14), PageParts.About("Click one to see its history")), lists);
    }

    void Change(Func<Settings, Settings> change) => shell.Model.Settings = change(shell.Model.Settings);

    /// <summary>What this page can show or leave out, behind one button.</summary>
    (FrameworkElement Button, Action<Settings> Set) Menu()
    {
        var menu = new MenuFlyout();
        List<(ToggleMenuFlyoutItem Item, Func<Settings, bool> Get)> all = [];
        void Add(string text, Func<Settings, bool> get, Func<Settings, bool, Settings> set)
        {
            var item = new ToggleMenuFlyoutItem { Text = text };
            item.Click += (_, _) => Change(s => set(s, item.IsChecked));
            menu.Items.Add(item);
            all.Add((item, get));
        }
        if (section == Section.Cpu)
        {
            Add("Show Logical Processors", s => s.ShowCores, (s, on) => s with { ShowCores = on });
            Add("Show Top Processes", s => s.ShowCpuProcesses, (s, on) => s with { ShowCpuProcesses = on });
        }
        if (section == Section.Memory) Add("Show Largest Apps", s => s.ShowMemoryProcesses, (s, on) => s with { ShowMemoryProcesses = on });
        if (section == Section.Network) Add("Show Rates in Bits", s => s.NetworkInBits, (s, on) => s with { NetworkInBits = on });
        if (section == Section.Disk)
        {
            // The drives can change while Heron runs, so their list is made each time the menu opens.
            var list = new MenuFlyoutSubItem { Text = "Drives in the Overview" };
            menu.Opening += (_, _) =>
            {
                list.Items.Clear();
                foreach (var drive in shell.Model.Drives)
                {
                    var item = new ToggleMenuFlyoutItem { Text = drive.About is { } about ? $"{drive.Name} {about}" : drive.Name, IsChecked = drive.InOverview };
                    item.Click += (_, _) => shell.Model.ShowDrive(drive.Name, item.IsChecked);
                    list.Items.Add(item);
                }
            };
            menu.Items.Add(list);
        }
        if (menu.Items.Count > 0) menu.Items.Add(new MenuFlyoutSeparator());
        var bar = new MenuFlyoutItem { Text = "Taskbar Settings" };
        bar.Click += (_, _) => shell.Go(PageId.Taskbar);
        menu.Items.Add(bar);
        return (Ui.IconButton(Icons.ViewOptions, "View options", menu), s => { foreach (var (item, get) in all) item.IsChecked = get(s); });
    }

    /// <summary>Draws a processor, or goes back when it is the one that is drawn. For windows/snap too.</summary>
    public void PickCore(int index) { core = core == index ? null : index; Update(); }

    public void Update()
    {
        var settings = shell.Model.Settings;
        range.Set(settings.GraphSeconds);
        options(settings);
        if (shell.Model.Detail(section, settings.GraphTime) is not { } detail) return;
        About = detail.About;
        lists.Sync(groupViews, detail.Groups, () => new GroupView(Theme.Mark(section)));
        // Windows can know the drives and not their rates: the page then has only its lists.
        readings.Visible(detail.Readings.Count > 0);
        if (detail.Readings.Count == 0) return;
        // A reading or a processor that went away gives the chart back to the first reading.
        if (detail.Readings.All(r => r.Key != picked)) picked = detail.Readings[0].Key;
        if (core >= detail.Processors.Count) core = null;
        var reading = detail.Readings.First(r => r.Key == picked);
        var one = core is { } c ? detail.Processors[c] : null;
        var ink = Theme.Value(one is null ? reading.Level : Level.Normal, Theme.Colour(section));
        var name = one?.Name ?? reading.Key;
        value.Set(one?.Value ?? reading.Value);
        value.Foreground = ink;
        about.Set(one is not null ? $"{name}. Click it again to go back" : reading.Note is { } note ? $"{name}. {note}" : name);
        chart.Update(one is null ? reading.Chart : one.Chart, name, Theme.Mark(section));

        while (strip.ColumnDefinitions.Count > detail.Readings.Count) strip.ColumnDefinitions.RemoveAt(0);
        while (strip.ColumnDefinitions.Count < detail.Readings.Count) strip.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        strip.Sync(readingViews, detail.Readings, () => new ReadingView(key => { (picked, core) = (key, null); Update(); }));
        foreach (var view in readingViews) view.Mark(core is null && view.Key == picked, Theme.Colour(section), Theme.Mark(section));

        coreGroup.Visible(detail.Processors.Count > 0);
        var perRow = ChartMath.PerRow(detail.Processors.Count);
        while (cores.ColumnDefinitions.Count > perRow) cores.ColumnDefinitions.RemoveAt(perRow);
        while (cores.ColumnDefinitions.Count < perRow) cores.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        while (cores.RowDefinitions.Count * perRow < detail.Processors.Count) cores.RowDefinitions.Add(new() { Height = GridLength.Auto });
        cores.Sync(coreViews, detail.Processors, () => new CoreView(PickCore));
        for (var i = 0; i < coreViews.Count; i++)
        {
            coreViews[i].Element.At(column: i % perRow, row: i / perRow);
            coreViews[i].Chosen = core == i;
        }
    }

    /// <summary>One reading under the chart; a click draws it.</summary>
    sealed class ReadingView : IView<PageReading>
    {
        readonly Button button;
        readonly Border face, bar = new() { Height = 3, VerticalAlignment = VerticalAlignment.Top };
        readonly TextBlock key = Ui.Text("", 11, Theme.Muted), value = Ui.Display("", 17), note = Ui.Text("", 11, Theme.Muted).Wrapped();
        Level level;
        public string Key { get; private set; } = "";
        public FrameworkElement Element => button;

        public ReadingView(Action<string> pick)
        {
            note.MaxLines = 2;
            var words = Ui.Column(1, key, value, note).Margin(14, 13, 14, 10);
            words.VerticalAlignment = VerticalAlignment.Top;
            face = new Border { Child = new Grid { Children = { words, bar } } };
            button = Ui.Surface(face, new(0), () => pick(Key), sheet: false).Named("Reading");
            button.BorderThickness = new(0);
            button.CornerRadius = new(0);
            button.VerticalAlignment = VerticalAlignment.Stretch;
        }

        public void Update(PageReading item, int index)
        {
            (Key, level) = (item.Key, item.Level);
            button.At(column: index);
            key.Set(item.Key);
            value.Set(item.Value);
            note.Show(item.Note);
            button.Named(string.Join(", ", new[] { item.Key, item.Value, item.Note }.OfType<string>()));
        }

        public void Mark(bool chosen, SolidColorBrush ink, Brush mark)
        {
            face.Background = chosen ? Theme.Selected : Theme.Clear;
            bar.Background = chosen ? mark : Theme.Clear;
            value.Foreground = Theme.Value(level, chosen ? ink : Theme.Ink);
            AutomationProperties.SetItemStatus(button, chosen ? "In the chart" : "");
        }
    }

    /// <summary>One logical processor: a bar as high as its load, and its number.</summary>
    sealed class CoreView : IView<ProcessorView>
    {
        const double High = 104;
        readonly Button button;
        readonly Border fill = new() { Background = Theme.Mark(Core.Section.Cpu), VerticalAlignment = VerticalAlignment.Bottom, CornerRadius = new(3) };
        readonly Border ring = new() { BorderBrush = Theme.NavyText, BorderThickness = new(2), CornerRadius = new(4), Opacity = 0, IsHitTestVisible = false };
        readonly TextBlock plain = Ui.Text("", 11, Theme.Muted).Quiet(), strong = Ui.Bold("", 11).Quiet();
        int place;
        public FrameworkElement Element => button;

        public CoreView(Action<int> pick)
        {
            plain.HorizontalAlignment = strong.HorizontalAlignment = HorizontalAlignment.Center;
            var well = new Border { Height = High, Background = Theme.Track, CornerRadius = new(3), Child = fill };
            button = Ui.Surface(Ui.Column(4, new Grid { Children = { well, ring } }, new Grid { Children = { plain, strong } }), new(0), () => pick(place), sheet: false).Named("Processor");
            button.BorderThickness = new(0);
            button.MinWidth = 0;
        }

        public bool Chosen
        {
            set => (ring.Opacity, strong.Opacity, plain.Opacity) = value ? (1, 1, 0) : (0, 0, 1);
        }

        public void Update(ProcessorView item, int index)
        {
            place = index;
            plain.Set($"{index}");
            strong.Set($"{index}");
            var high = Math.Round(Math.Clamp(item.Fraction, 0, 1) * High);
            if (fill.Height != high) fill.Height = high;
            button.Named($"{item.Name}: {item.Value}");
            ToolTipService.SetToolTip(button, $"{item.Name}: {item.Value}");
        }
    }
}

/// <summary>A list under its name: rows with a bar, or plain ones.</summary>
sealed class GroupView : IView<PageGroup>
{
    readonly Brush colour;
    readonly TextBlock title = Ui.Heading("", 14), note = Ui.Text("", 11, Theme.Muted);
    readonly StackPanel rows = Ui.Column(0);
    readonly List<RowView> views = [];
    public FrameworkElement Element { get; }

    public GroupView(Brush colour)
    {
        this.colour = colour;
        Element = PageParts.Group(title, Ui.Sheet(rows, 14, 4), note);
    }

    public void Update(PageGroup group, int index)
    {
        title.Set(group.Title);
        note.Set(group.Note);
        rows.Sync(views, group.Rows, () => new RowView(colour));
    }

    sealed class RowView : IView<PageRow>
    {
        readonly Brush colour;
        readonly TextBlock key = Ui.Text(), value = Ui.Text("", 13, Theme.Muted), hint = Ui.Text("", 11, Theme.Muted);
        readonly Bar bar = new(4);
        readonly FrameworkElement line = PageParts.Line(1);
        public FrameworkElement Element { get; }

        public RowView(Brush colour)
        {
            this.colour = colour;
            var words = Ui.Column(5, Ui.Columns("*,Auto", 10, key, value), bar.Element, hint);
            words.VerticalAlignment = VerticalAlignment.Center;
            Element = new Grid { MinHeight = 38, Padding = new(0, 7, 0, 7), Children = { words } };
            ((Grid)Element).Children.Add(line.Margin(0, -7, 0, 0));
        }

        public void Update(PageRow row, int index)
        {
            key.Set(row.Key);
            value.Set(row.Value);
            value.Foreground = Theme.Value(row.Level, Theme.Muted);
            hint.Show(row.Hint);
            bar.Element.Visible(row.Fraction is not null);
            if (row.Fraction is { } share) bar.Set(share, Theme.Value(row.Level, (SolidColorBrush)colour));
            line.Visible(index > 0);
        }
    }
}
