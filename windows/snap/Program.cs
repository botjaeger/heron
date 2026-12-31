using Heron.App;
using Heron.Core;
using Heron.Core.Tests;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.XamlTypeInfo;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace Heron.Snap;

static class Program
{
    public static int Failed = 1;

    /// <summary>dotnet run --project windows/snap [folder] [light|dark]. Without a mode it draws both. The exit code is 1 when a screen cannot be drawn.</summary>
    [STAThread]
    static int Main(string[] args)
    {
        var folder = Path.GetFullPath(args.FirstOrDefault() ?? Path.Combine("snapshots", "windows"));
        Directory.CreateDirectory(folder);
        WinRT.ComWrappersSupport.InitializeComWrappers();
        Application.Start(start =>
        {
            SynchronizationContext.SetSynchronizationContext(new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
            _ = new SnapApp(folder, args.ElementAtOrDefault(1));
        });
        return Failed;
    }
}

/// <summary>The windows are those of the app, but far outside every screen, and they never take the focus.</summary>
sealed partial class SnapApp(string folder, string? only) : Application, IXamlMetadataProvider, IShell
{
    const int Outside = -20000, Width = 1240, Height = 1300;

    readonly XamlControlsXamlMetaDataProvider types = new();
    public IXamlType GetXamlType(Type type) => types.GetXamlType(type);
    public IXamlType GetXamlType(string fullName) => types.GetXamlType(fullName);
    public XmlnsDefinition[] GetXmlnsDefinitions() => types.GetXmlnsDefinitions();

    World world = null!;
    MainWindow main = null!;
    int pictures;

    IHeronModel IShell.Model => world.Model;
    ISystem IShell.System => world.System;
    public string Version => "1.0.0";
    XamlRoot IShell.Root => main.Root;
    void IShell.Go(PageId page) => main.Go(page);
    string? IShell.ShortcutProblem => null;
    void IShell.PauseShortcut(bool paused) { }
    bool IShell.StripHasNoRoom => false;
    void IShell.RestartToUpdate() { }

    protected override async void OnLaunched(LaunchActivatedEventArgs args)
    {
        try
        {
            DispatcherShutdownMode = DispatcherShutdownMode.OnExplicitShutdown;
            Resources.MergedDictionaries.Add(new XamlControlsResources());
            App.App.SetResources(Resources);
            Theme.Apply(Appearance.Light);
            world = new World();
            world.App = world.Folder;
            world.SaveAccounts(("one", Provider.Claude, "Personal", false));
            world.ClaudeWorks();
            await Fill();
            await Draw();
            Program.Failed = 0;
            Console.WriteLine($"{pictures} pictures in {folder}");
        }
        catch (Exception e) { Console.WriteLine($"FAILED after {pictures} pictures: {e}"); }
        finally
        {
            world?.Dispose();
            Exit();
        }
    }

    /// <summary>Ten minutes of readings that look like a PC at work. They are the same in each run.</summary>
    async Task Fill()
    {
        var random = new Random(7);
        var loads = new double[12];
        for (var i = 0; i <= 120; i++)
        {
            for (var n = 0; n < loads.Length; n++) loads[n] = Math.Clamp(loads[n] * 0.7 + random.NextDouble() * (n % 4 == 0 ? 45 : 12) + (i is > 70 and < 78 ? 40 : 0), 0, 100);
            // The last reading has each kind of ring: empty, a part, full.
            if (i == 120) loads = [0, 4, 25, 50, 75, 100, 12, 61, 88, 33, 2, 45];
            var wave = Math.Sin(i / 9.0) * 0.5 + 0.5;
            world.Read(World.Full with
            {
                Cpu = new(loads.Average(), "AMD Ryzen 5 3600 6-Core Processor", 12, 6, null, [.. loads], loads.Average() * 0.7, loads.Average() * 0.3),
                Gpu = World.Full.Gpu! with { Name = "NVIDIA GeForce RTX 4060", Percent = 12 + 30 * wave },
                Network = World.Full.Network! with { DownPerSecond = 4_200_000 * wave * random.NextDouble(), UpPerSecond = 310_000 * random.NextDouble() },
                Disk = World.Full.Disk! with { ReadPerSecond = 8_500_000 * random.NextDouble(), WritePerSecond = 2_000_000 * wave },
            });
            if (i < 120) world.Pass(5);
        }
        world.Model.RefreshAi();
        for (var i = 0; i < 100 && (i < 5 || world.Model.Ai.Accounts.Any(a => a.Refreshing)); i++) await Task.Delay(50);
    }

    async Task Draw()
    {
        var overview = new OverviewView(world.Model, _ => { }, _ => { }, () => { }, () => { }, () => { }, () => { });
        var panel = new PanelView(world.Model, twelveHour: false, _ => { });
        FlyoutWindow overviewWindow = new("Heron snap overview", overview.Element), panelWindow = new("Heron snap details", panel.Element);
        main = new MainWindow(this);
        main.Go(PageId.Home);
        var window = AppWindow.GetFromWindowId(Win32Interop.GetWindowIdFromWindow(main.Handle));
        window.IsShownInSwitchers = false;
        window.MoveAndResize(new(Outside, Outside, Width, Height));
        window.Show(activateWindow: false);
        overview.Update();
        overviewWindow.Show(height => new(Outside, Outside, OverviewView.Width, height), activate: false);

        EachLabelIsDrawn();
        var looks = new[] { Appearance.Light, Appearance.Dark }.Where(l => only is null || l.ToString().Equals(only, StringComparison.OrdinalIgnoreCase)).ToList();
        foreach (var look in looks)
        {
            Theme.Apply(look);
            main.SetTheme(Theme.Element);
            overviewWindow.Root.RequestedTheme = panelWindow.Root.RequestedTheme = Theme.Element;
            var mode = look.ToString().ToLowerInvariant();

            overview.Update();
            await Save(overviewWindow.Handle, $"overview-{mode}");
            foreach (var section in Enum.GetValues<Section>())
            {
                if (!panel.Update(section)) throw new InvalidOperationException($"no panel for {section}");
                panelWindow.Show(height => new(Outside, Outside, PanelView.Width, height), activate: false);
                await Save(panelWindow.Handle, $"panel-{section}-{mode}");
                if (!Point(panelWindow.Root, 0.7)) continue;
                await Save(panelWindow.Handle, $"panel-{section}-{mode}-hover");
                Point(panelWindow.Root, double.NaN);
            }
            var plain = world.Model.Settings;
            foreach (var (name, section, change) in Strips())
            {
                world.Model.Settings = plain with { Strip = change(plain.Strip) };
                main.Go(PageId.Taskbar);
                ((TaskbarPage)main.Page).Show(section, atWork: name == "words", onDark: mode == "dark");
                await Save(main.Handle, $"page-taskbar-{name}-{mode}");
            }
            world.Model.Settings = plain;
            foreach (var page in (PageId[])[PageId.Home, .. PageId.Hardware, PageId.Ai, .. PageId.Settings])
            {
                main.Go(page);
                await Save(main.Handle, $"page-{page.Name}-{mode}");
                if (page != PageId.Home && !PageId.Hardware.Contains(page)) continue;
                Hover(main.Root.Content, true);
                Point(main.Root.Content, 0.7);
                await Save(main.Handle, $"page-{page.Name}-{mode}-hover");
                Hover(main.Root.Content, false);
                Point(main.Root.Content, double.NaN);
                // The next picture has no rest of an animation in it.
                await Task.Delay(500);
                if (page == PageId.Home)
                {
                    var home = (HomePage)main.Page;
                    world.Model.Settings = plain with { HiddenTiles = [Section.Gpu] };
                    home.Edit(true);
                    await Save(main.Handle, $"page-overview-{mode}-edit");
                    world.Model.Settings = plain;
                    home.Edit(false);
                }
                if (page.Section == Section.Cpu)
                {
                    ((HardwarePage)main.Page).PickCore(4);
                    await Save(main.Handle, $"page-processor-{mode}-core");
                    ((HardwarePage)main.Page).PickCore(4);
                }
            }
        }
        await DrawTrouble(overview, overviewWindow, looks);
    }

    /// <summary>The surfaces that change when the PC needs a look.</summary>
    async Task DrawTrouble(OverviewView overview, FlyoutWindow overviewWindow, List<Appearance> looks)
    {
        await Updates(looks, overview, overviewWindow);
        Trouble();
        foreach (var look in looks)
        {
            Theme.Apply(look);
            main.SetTheme(Theme.Element);
            overviewWindow.Root.RequestedTheme = Theme.Element;
            var mode = look.ToString().ToLowerInvariant();
            overview.Update();
            await Save(overviewWindow.Handle, $"overview-{mode}-trouble");
            main.Go(PageId.Home);
            await Save(main.Handle, $"page-overview-{mode}-trouble");
            main.Go(PageId.Alerts);
            await Save(main.Handle, $"page-alerts-{mode}-trouble");
        }
        // The smallest window, and the search.
        var window = AppWindow.GetFromWindowId(Win32Interop.GetWindowIdFromWindow(main.Handle));
        window.MoveAndResize(new(Outside, Outside, 760, 900));
        foreach (var page in new[] { PageId.Home, PageId.Hardware[0], PageId.Ai, PageId.Taskbar })
        {
            main.Go(page);
            await Save(main.Handle, $"small-{page.Name}-{looks[^1]}");
        }
        main.Go(PageId.General);
        main.Search("read");
        await Save(main.Handle, $"small-search-{looks[^1]}");
        await Many(looks[^1]);
    }

    /// <summary>Each step of an update, on its page and in the overview.</summary>
    async Task Updates(IReadOnlyList<Appearance> looks, OverviewView overview, FlyoutWindow overviewWindow)
    {
        var ai = world.Http.Answer;
        async Task Until(UpdateStep step)
        {
            for (var i = 0; i < 100 && world.Model.Update.Step != step; i++) await Task.Delay(50);
            if (world.Model.Update.Step != step) throw new InvalidOperationException($"no update step {step}");
        }
        async Task Picture(string name, bool both)
        {
            foreach (var look in looks)
            {
                Theme.Apply(look);
                main.SetTheme(Theme.Element);
                overviewWindow.Root.RequestedTheme = Theme.Element;
                main.Go(PageId.Updates);
                main.Update();
                var mode = look.ToString().ToLowerInvariant();
                await Save(main.Handle, $"page-updates-{mode}-{name}");
                if (!both) continue;
                overview.Update();
                await Save(overviewWindow.Handle, $"overview-{mode}-update-{name}");
            }
        }
        // As big as a real one, so the numbers are too.
        var file = new byte[90_000_000];
        world.GitHubHas(file, World.Release("windows-v1.1.0", file));
        world.Model.CheckForUpdates();
        await Until(UpdateStep.Available);
        await Picture("available", both: true);
        var half = new HalfStream(file.Length / 5 * 2);
        var github = world.Http.Answer;
        world.Http.Answer = r => r.Url.Contains("githubusercontent") ? Task.FromResult(new HttpResponseMessage { Content = new StreamContent(half) }) : github(r);
        world.Model.NextUpdateStep();
        await Until(UpdateStep.Downloading);
        for (var i = 0; i < 100 && world.Model.Update.Progress < 0.39; i++) await Task.Delay(50);
        await Picture("downloading", both: false);
        half.Dispose();
        // The file is not the released one: that is the picture of a failure.
        await Until(UpdateStep.Failed);
        await Picture("failed", both: false);
        world.GitHubHas([]);
        world.Model.CheckForUpdates();
        await Until(UpdateStep.Idle);
        world.Http.Answer = ai;
    }

    /// <summary>A download that stops on its way until it is closed.</summary>
    sealed class HalfStream(int length) : Stream
    {
        readonly TaskCompletionSource closed = new();
        int left = length;
        public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken stop = default)
        {
            var count = Math.Min(left, buffer.Length);
            left -= count;
            if (count == 0) await closed.Task.WaitAsync(stop);
            return count;
        }
        protected override void Dispose(bool disposing) { closed.TrySetResult(); base.Dispose(disposing); }
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() { }
        public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    }

    /// <summary>Another PC: four accounts, two of them with free resets of a limit, and 32 processors.</summary>
    async Task Many(Appearance look)
    {
        world.Dispose();
        world = new World();
        world.SaveAccounts(("one", Provider.Claude, "Personal", false), ("two", Provider.Claude, "Work", false), ("three", Provider.OpenCode, "Side project", false), ("four", Provider.Claude, "A studio with a very long name", false));
        world.ClaudeWorks(grants: () => world.ClaudeGrants(world.Grant("first", 6.5), world.Grant("second", 15.4, left: 2)));
        world.Read(World.Full with { Cpu = World.Full.Cpu! with { Logical = 32, Loads = [.. Enumerable.Range(0, 32).Select(i => i * 37 % 101.0)] } });
        world.Model.RefreshAi();
        for (var i = 0; i < 100 && (i < 5 || world.Model.Ai.Accounts.Any(a => a.Refreshing)); i++) await Task.Delay(50);
        main = new MainWindow(this);
        main.SetTheme(Theme.Element);
        var window = AppWindow.GetFromWindowId(Win32Interop.GetWindowIdFromWindow(main.Handle));
        window.IsShownInSwitchers = false;
        window.MoveAndResize(new(Outside, Outside, Width, Height));
        window.Show(activateWindow: false);
        foreach (var page in new[] { PageId.Home, PageId.Hardware[0], PageId.Ai, PageId.Accounts })
        {
            main.Go(page);
            await Save(main.Handle, $"many-{page.Name}-{look}");
        }
    }

    /// <summary>A PC that needs a look: the CPU busy for a minute, the drive nearly full, the battery low.</summary>
    void Trouble()
    {
        for (var i = 0; i < 16; i++)
        {
            world.Pass(5);
            world.Read(World.Full with
            {
                Cpu = new(97, "AMD Ryzen 5 3600 6-Core Processor", 12, 6, null, [.. Enumerable.Repeat(97.0, 12)], 82, 15),
                Disk = World.Full.Disk! with { Volumes = [World.Full.Disk!.Volumes[0], World.Full.Disk.Volumes[1] with { Free = 6UL << 30 }] },
                Battery = World.Full.Battery! with { Percent = 12, Charging = false, PluggedIn = false },
            });
        }
    }

    /// <summary>The strip with each kind of drawing in it.</summary>
    /// <summary>For the labels beside a number: one over a bar takes no width. A label that the strip has and the picture leaves out: then nobody can tell C: from D:.</summary>
    static void EachLabelIsDrawn()
    {
        foreach (var section in Enum.GetValues<Section>())
            foreach (var look in Looks.Of(section).Where(l => Looks.Label(section, l) == LabelPlace.Tag))
            {
                double Width(string? label) => StripPicture.Width(new([new(section, look, label, "1%", "1%", "", Level.Normal)], false, false, StripSpacing.Regular, false, false), dark: false, 1);
                if (Width("C:") <= Width(null)) throw new InvalidOperationException($"{section} {look}: its label is not drawn");
            }
    }

    static IEnumerable<(string Name, Section Selected, Func<StripSettings, StripSettings> Change)> Strips()
    {
        static StripSettings Show(StripSettings s, params (Section Section, Look Look)[] items) =>
            s with { Items = [.. items.Select(i => new StripItem(i.Section, true, i.Look))], AlwaysShow = true };
        yield return ("approved", Section.Cpu, s => Show(s, (Section.Cpu, Look.Bar), (Section.Network, Look.Both), (Section.Memory, Look.Bar), (Section.Ai, Look.Limits)));
        yield return ("colour", Section.Ai, s => Show(s, (Section.Cpu, Look.Percent), (Section.Gpu, Look.Graph), (Section.Memory, Look.Gauge), (Section.Ai, Look.Limits))
            with { MetricColours = true, Icon = true, OnlyChosen = true, Chosen = ["one/session", "one/weekly"] });
        yield return ("above", Section.Network, s => Show(s, (Section.Cpu, Look.Percent), (Section.Disk, Look.Bar), (Section.Network, Look.Graph), (Section.Ai, Look.Limits))
            with { LabelsAbove = true, ProviderNames = true, Limits = 1, Spacing = StripSpacing.Wide });
        yield return ("words", Section.Battery, s => Show(s, (Section.Memory, Look.Used), (Section.Disk, Look.Free), (Section.Battery, Look.Both))
            with { Spacing = StripSpacing.Compact });
        yield return ("drives", Section.Disk, s => Show(s, (Section.Cpu, Look.Percent), (Section.Disk, Look.Free)) with { Drives = ["C:", "D:"] });
    }

    static IEnumerable<FrameworkElement> Under(DependencyObject root)
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            if (child is FrameworkElement element) yield return element;
            foreach (var deeper in Under(child)) yield return deeper;
        }
    }

    static bool Point(DependencyObject root, double place)
    {
        var charts = Under(root).Select(e => e.Tag).OfType<ChartView>().ToList();
        foreach (var chart in charts) chart.PointAt(place);
        return charts.Count > 0;
    }

    static void Hover(DependencyObject root, bool inside)
    {
        foreach (var set in Under(root).Select(e => e.Tag).OfType<Action<bool>>().ToList()) set(inside);
    }

    async Task Save(nint window, string name)
    {
        // Under the pointer: longer than every animation. The rest needs its layout only.
        await Task.Delay(name.EndsWith("-hover", StringComparison.Ordinal) ? 700 : 250);
        // Windows draws a new window when it has the time: two pictures that are the same are the last one.
        var (pixels, width, height) = Capture.Take(window);
        for (var i = 0; ; i++)
        {
            await Task.Delay(100);
            var next = Capture.Take(window);
            var ready = next.Pixels.AsSpan().SequenceEqual(pixels) && next.Pixels.AsSpan().Count(next.Pixels[0]) < next.Pixels.Length;
            (pixels, width, height) = next;
            if (ready) break;
            if (i == 50) throw new InvalidOperationException($"{name} is empty or does not come to rest");
        }
        using var memory = new InMemoryRandomAccessStream();
        var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, memory);
        encoder.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, (uint)width, (uint)height, 96, 96, pixels);
        await encoder.FlushAsync();
        using var file = File.Create(Path.Combine(folder, name.Replace(' ', '-').ToLowerInvariant() + ".png"));
        await memory.AsStreamForRead().CopyToAsync(file);
        pictures++;
    }
}