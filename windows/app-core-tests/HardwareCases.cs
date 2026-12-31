namespace Heron.Core.Tests;

static partial class Cases
{
    static readonly TimeSpan TenMinutes = TimeSpan.FromMinutes(10);

    static string Whole(Figure? f) => f is null ? "" : f.Value + f.Unit;
    static Card? CardOf(this HeronModel m, Section s) => m.Overview.Cards.SingleOrDefault(c => c.Section == s);
    static Tile? TileOf(this HeronModel m, Section s) => m.Home.Tiles.SingleOrDefault(c => c.Section == s);
    static string? RowOf(this Detail? d, string key) => d?.Rows.SingleOrDefault(r => r.Key == key)?.Value;

    // MARK: 6a, one text on every surface

    public static void R6a_CardPanelHomeAndTrayAgree()
    {
        using var w = new World();
        w.Read(World.Full, 5);
        var m = w.Model;
        m.Settings = m.Settings with { Tooltip = Enum.GetValues<Section>() };
        // 45.2 is not a whole number: each surface must round it the same way.
        Check.Equal("45%", Whole(m.CardOf(Section.Cpu)!.Figure));
        Check.Equal("45%", Whole(m.Detail(Section.Cpu, TenMinutes)!.Hero));
        Check.Equal("45%", m.TileOf(Section.Cpu)!.Value);
        Check.Equal("45%", m.Detail(Section.Cpu, TenMinutes)!.Readings[0].Value);
        Check.Equal("CPU 45% now | Last 10 min", string.Join(" | ", m.Home.Chips));
        Check.Equal("CPU at 45% · 14.6 GB of memory free · 341 GB free on C:", m.Home.Sentence);
        Check.Equal("Heron · CPU 45% · GPU 29% · Memory 54% · ↓ 4.2 MB/s ↑ 310 KB/s · C: 341 GB free · Battery 72%", m.Tray.Tooltip);
        foreach (var (icon, text) in new[] { (TrayIcon.Cpu, "45"), (TrayIcon.Memory, "54"), (TrayIcon.Heron, null), (TrayIcon.Ai, null) })
        {
            m.Settings = m.Settings with { TrayIcon = icon };
            Check.Equal(text, m.Tray.Text, $"{icon}");
        }
        var chart = m.Detail(Section.Cpu, TenMinutes)!.Chart!;
        Check.Equal("45%", chart.Text(chart.Series[0].Points[^1].Value!.Value), "the last point");
    }

    public static void R6a_EachCardHasTheTextOfTheMockup()
    {
        using var w = new World();
        w.Read(World.Full, 5);
        static string Line(Card c) => string.Join("; ", c.Title, Whole(c.Figure), c.Second, c.Note, c.Foot, c.Fraction?.ToString("0.00"), string.Join(", ", [.. c.Parts.Select(p => $"{p.Key} {p.Value}"), .. c.Drives.Select(d => $"{d.Name} {d.About} {d.Used:0.00} {d.Free}")]));
        Check.Sequence(
        [
            "CPU; 45%; ; Fast · 16 threads; ; ; User 30%, System 15%", "GPU; 29%; ; Fast GPU; ; ; Memory 3.1 of 8.0 GB",
            "Memory; 17.4 of 32.0 GB; ; DDR5 · 6000 MHz · 2 × 16 GB; ; 0.54; In use 17.4 GB, Cached 9.8 GB, Free 4.8 GB",
            "Network; ↓ 4.2 MB/s; ↑ 310 KB/s; Wi-Fi · Radio 7; ; ; ",
            "Disk; ; ; 2 drives; Read 8.5 MB/s · Write 2.0 MB/s; ; C: Samsung 990 PRO 0.64 341 GB, D: Kingston KC600 0.33 1.17 TB", "Battery; 72%; ; About 4h 10m left; ; 0.72; ",
        ], w.Model.Overview.Cards.Select(Line));
        Check.Sequence(
        [
            "Processor; 45%; User 30%, system 15%", "Graphics; 29%; 3.1 of 8.0 GB memory", "Memory; 17.4 GB; 54% of 32.0 GB",
            "Network; 4.2 MB/s; Upload 310 KB/s", "Storage; 341 GB; Free on C:, of 953 GB", "Battery; 72%; On battery, 4h 10m left",
        ], w.Model.Home.Tiles.Select(t => $"{t.Title}; {t.Value}; {t.Note}"));
        Check.Equal(("Test PC", "up 3d 4h", "All normal"), (w.Model.Overview.PcName, w.Model.Overview.Uptime, w.Model.Overview.Status));
        Check.Equal(new PcSummary("Test PC", "16 threads · 32.0 GB", "up 3d 4h"), w.Model.Pc);
    }

    public static void R6a_EachPanelHasItsRows()
    {
        using var w = new World();
        w.Read(World.Full, 5);
        string Rows(Section s) => string.Join("; ", w.Model.Detail(s, TenMinutes)!.Rows.Select(r => $"{r.Key} {r.Value}"));
        Check.Equal("In use 17.4 GB; Cached 9.8 GB; Free 4.8 GB; Committed 22.1 of 38.0 GB", Rows(Section.Memory));
        Check.Equal("Read 8.5 MB/s; Write 2.0 MB/s", Rows(Section.Disk));
        Check.Sequence(["C: Windows, 341 GB of 953 GB, Samsung 990 PRO 1TB · NVMe SSD, Read 8.5 MB/s · Write 1.9 MB/s", "D: Data, 1.17 TB of 1.75 TB, Kingston KC600 · SATA SSD, Read 0 B/s · Write 100 KB/s"],
            w.Model.Detail(Section.Disk, TenMinutes)!.Drives.Select(d => $"{d.Name} {d.Label}, {d.Free} of {d.Total}, {d.Hardware}, {d.Rates}"));
        string Made(Section s) => w.Model.Detail(s, TenMinutes)!.Made is { } made ? $"{made.Title}: {string.Join("; ", made.Rows.Select(r => $"{r.Key} {r.Value}"))}" : "none";
        Check.Equal("Modules: Kind DDR5, 6000 MHz; Slot A2 16 GB · Fast Memory · FM-6000; Slot B2 16 GB · Fast Memory · FM-6000", Made(Section.Memory));
        Check.Equal("Other GPU: Radeon Graphics 2%", Made(Section.Gpu));
        Check.Equal("none", Made(Section.Cpu));
        Check.Sequence(["Fast CPU", "NVIDIA Fast GPU", "DDR5 · 6000 MHz · 2 × 16 GB", "Wi-Fi · Radio 7", "2 drives"],
            new[] { Section.Cpu, Section.Gpu, Section.Memory, Section.Network, Section.Disk }.Select(s => w.Model.Detail(s, TenMinutes)!.Subtitle));
        Check.Equal("User 30%; System 15%; Cores 8, with 16 threads; Speed 3.4 GHz", Rows(Section.Cpu));
        Check.Equal("Download 4.2 MB/s; Upload 310 KB/s; Since Heron started ↓ 20 MB · ↑ 1 MB; Interface Wi-Fi; Adapter Radio 7 Network Adapter #2", Rows(Section.Network));
        Check.Equal("Power On battery; Time left 4h 10m; Health 91%; Charge cycles 212", Rows(Section.Battery));
        var cpu = w.Model.Detail(Section.Cpu, TenMinutes)!;
        // The idle program would be a row with 0%.
        Check.Sequence(["Chrome (31) 9% 1.00", "Code (14) 6% 0.67"], cpu.Processes.Select(p => $"{p.Name} {p.Value} {p.Fraction:0.00}"));
        Check.Sequence(["Chrome (31) 4.7 GB", "Code (14) 2.9 GB", "Idle tool 10 MB"],
            w.Model.Detail(Section.Memory, TenMinutes)!.Processes.Select(p => $"{p.Name} {p.Value}"));
    }

    public static async Task R6a_EachLogicalProcessorHasItsLoadAndItsHistory()
    {
        using var w = new World();
        Snapshot Loads(params double[] loads) => World.Full with { Cpu = World.Full.Cpu! with { Loads = loads } };
        w.Read(Loads(0, 45.2, 130), 20);
        IReadOnlyList<ProcessorView> Shown() => w.Model.Detail(Section.Cpu, TenMinutes)!.Processors;
        Check.Sequence(["CPU 0 0%", "CPU 1 45%", "CPU 2 100%"], Shown().Select(p => $"{p.Name} {p.Value}"));
        Check.Equal(0.452, Math.Round(Shown()[1].Chart!.Series[0].Points[^1].Value!.Value, 3), "the last point of CPU 1");
        Check.Equal(0, w.Model.Detail(Section.Memory, TenMinutes)!.Processors.Count, "another section");
        await w.Restart();
        w.Read(Loads(0, 45.2, 100));
        Check.True(Shown()[1].Chart!.Series[0].Points.Count > 3, "the history after a restart");
        w.Pass(5);
        w.Read(Loads(1, double.NaN, 3));
        Check.Equal(0, Shown().Count, "one with no number");
        w.Pass(5);
        w.Read(World.Full);
        Check.Equal(0, Shown().Count, "a PC that does not give them");
    }

    public static void R6a_ATileHasTheHistoryOfItsNumber()
    {
        using var w = new World();
        w.Read(World.Full, 20);
        // A share has its own full scale; a rate with none reaches two thirds up at its highest.
        Check.Sequence(["Cpu 0.45", "Gpu 0.29", "Memory 0.54", "Network 0.67", "Disk 0.67", "Battery 0.72"],
            w.Model.Home.Tiles.Select(t => $"{t.Section} {t.Wave[^1]:0.00}"));
        // Ten minutes of readings fill all the places of the wave.
        w.Read(World.Full, 620);
        Check.Equal((24, "0.45"), (w.Model.Home.Crest.Count, $"{w.Model.Home.Crest[^1]:0.00}"), "the wave of the page");
    }

    public static void R6a_APartThatIsNotThereHasNoSurface()
    {
        using var w = new World();
        w.Read(World.Full with { Gpu = null, Battery = null, Disk = new([], null, null), Cpu = World.Full.Cpu! with { Ghz = null, Cores = null, Name = null } });
        var m = w.Model;
        Check.Sequence([Section.Cpu, Section.Memory, Section.Network], m.Overview.Cards.Select(c => c.Section));
        Check.Sequence(["Processor", "Memory", "Network"], m.Home.Tiles.Select(t => t.Title));
        foreach (var gone in new[] { Section.Gpu, Section.Battery, Section.Disk, Section.Ai }) Check.Equal(null, m.Detail(gone, TenMinutes), $"{gone}");
        Check.Sequence([Section.Cpu, Section.Memory, Section.Network], m.Parts, "the pages");
        Check.Equal("CPU at 45% · 14.6 GB of memory free", m.Home.Sentence);
        Check.Sequence(["CPU load above 90% for 1 min", "Memory used above 90% for 1 min", "Drive C: below 10 GB free"], m.Rules.Select(r => r.Title));
    }

    public static void R6a_ValuesThatAreNoNumbersAreNoReading()
    {
        using var w = new World();
        w.Read(World.Full with
        {
            Cpu = World.Full.Cpu! with { Percent = double.NaN }, Gpu = new(140, null, null, 0), Memory = new(5, 0, null, null, null),
            Network = new("Wi-Fi", null, double.PositiveInfinity, 1), Disk = new([new("C:", null, 10, 20), new("E:", null, 0, 0)], double.NaN, -4),
        });
        Check.Sequence(["GPU 100%", "Disk 10 B free of 10 B", "Battery 72%"], w.Model.Overview.Cards.Select(c => $"{c.Title} {Whole(c.Figure)}"));
        Check.Equal("Write 0 B/s", w.Model.CardOf(Section.Disk)!.Foot);
    }

    public static void R6a_BeforeTheFirstReadingThereIsNoNumber()
    {
        using var w = new World();
        var m = w.Model;
        Check.Equal((false, 0, "", "Heron", (string?)null), (m.HasReadings, m.Overview.Cards.Count, m.Overview.Status, m.Tray.Tooltip, m.Tray.Text));
        Check.Equal((0, 0, ""), (m.Home.Tiles.Count, m.Home.Chips.Count, m.Home.Sentence));
        Check.Equal(null, m.Detail(Section.Cpu, TenMinutes));
        Check.Equal(new PcSummary("Test PC", null, null), m.Pc);
    }

    public static void R6a_TheOrderAndHiddenSectionsAreTheUsers()
    {
        using var w = new World();
        w.Read();
        w.Model.Settings = w.Model.Settings with { Order = [Section.Battery, Section.Cpu], Hidden = [Section.Gpu, Section.Memory] };
        Check.Sequence([Section.Battery, Section.Cpu, Section.Network, Section.Disk], w.Model.Overview.Cards.Select(c => c.Section));
    }

    public static void R6a_TheTooltipKeepsWholePartsInTheRoomOfWindows()
    {
        using var w = new World();
        w.Model.Settings = w.Model.Settings with { Tooltip = Enum.GetValues<Section>() };
        w.SaveAccounts();
        w.Read(World.Full with { Disk = new([new(new string('V', 90), null, 2_000_000_000_000, 1_000_000_000_000)], null, null) });
        Check.Equal("Heron · CPU 45% · GPU 29% · Memory 54% · ↓ 4.2 MB/s ↑ 310 KB/s · Battery 72%", w.Model.Tray.Tooltip);
    }

    // MARK: 6b, warnings

    static Level LevelAt(this World w, Section s, Snapshot at, int seconds = 0) { w.Read(at, seconds); return w.Model.CardOf(s)!.Level; }

    public static void R6b_BusyIsAtNinetyForTheWholeMinute()
    {
        Snapshot Cpu(double percent) => World.Full with { Cpu = World.Full.Cpu! with { Percent = percent } };
        using var w = new World();
        Check.Equal(Level.Normal, w.LevelAt(Section.Cpu, Cpu(90), 55), "55 s");
        w.Pass(5);
        Check.Equal(Level.Warning, w.LevelAt(Section.Cpu, Cpu(90)), "60 s at exactly 90%");
        Check.Equal(("CPU busy for a minute", Level.Warning, Level.Warning), (w.Model.Overview.Status, w.Model.Home.Level, w.Model.Tray.Level));
        w.Pass(5);
        Check.Equal(Level.Normal, w.LevelAt(Section.Cpu, Cpu(89.9)), "one reading below 90%");
        // A sleep in the minute: Heron did not see all of it.
        using var slept = new World();
        slept.Read(Cpu(99), 40);
        slept.Pass(3600);
        Check.Equal(Level.Normal, slept.LevelAt(Section.Cpu, Cpu(99), 30), "after a sleep");
    }

    public static void R6b_ADriveIsNearlyFullUnderTenGigabytesOrOver95Percent()
    {
        Snapshot Disk(ulong total, ulong free) => World.Full with { Disk = new([new("C:", null, total, free), new("D:", null, 500 * World.GB, 400 * World.GB)], null, null) };
        using var w = new World();
        Check.Equal(Level.Normal, w.LevelAt(Section.Disk, Disk(100 * World.GB, 10 * World.GB)), "exactly 10 GB free");
        Check.Equal(Level.Warning, w.LevelAt(Section.Disk, Disk(100 * World.GB, 10 * World.GB - 1)), "one byte less");
        Check.Equal("C: nearly full", w.Model.Overview.Status);
        Check.Equal(Level.Normal, w.LevelAt(Section.Disk, Disk(1000 * World.GB, 50 * World.GB)), "exactly 95% used");
        Check.Equal(Level.Warning, w.LevelAt(Section.Disk, Disk(1000 * World.GB, 50 * World.GB - 1024)), "more than 95% used");
        Check.Sequence([Level.Warning, Level.Normal], w.Model.Detail(Section.Disk, TenMinutes)!.Drives.Select(r => r.Level), "drives");
    }

    /// <summary>What StrFormatByteSize of Windows gives for each size; File Explorer shows the same.</summary>
    public static void R6a_ADriveHasTheSizesOfFileExplorer()
    {
        foreach (var (bytes, text) in new (ulong, string)[]
        {
            (0, "0 B"), (1023, "1023 B"), (1024, "1.00 KB"), (1_048_575, "0.99 MB"), (524_288_000, "500 MB"), (1_048_576_000, "0.97 GB"),
            (8_200_000_000, "7.63 GB"), (10 * World.GB - 1, "9.99 GB"), (10 * World.GB, "10.0 GB"), (107_363_444_982, "99.9 GB"),
            (641_990_236_570, "597 GB"), (1_072_668_082_176, "999 GB"), (1000 * World.GB, "0.97 TB"), (1200 * World.GB, "1.17 TB"), (13_577_869_091_406, "12.3 TB"),
        }) Check.Equal(text, Text.DiskBytes(bytes), $"{bytes}");
    }

    public static void R6b_TheAlertAndTheWarningBothMeanTheGigabytesOnTheScreen()
    {
        foreach (var (free, below) in new[] { (10 * World.GB, false), (10 * World.GB - 1, true) })
        {
            using var w = new World();
            w.Read(World.Full with { Disk = new([new("C:", null, 100 * World.GB, free)], null, null) });
            Check.Equal((below ? Level.Warning : Level.Normal, below ? 1 : 0), (w.Model.CardOf(Section.Disk)!.Level, w.System.Notices.Count), $"{free}");
        }
    }

    public static void R6b_TheBatteryIsLowUnder20PercentWithoutTheCharger()
    {
        Snapshot Battery(double percent, bool plugged = false) => World.Full with { Battery = new(percent, false, plugged, null, null, null) };
        using var w = new World();
        Check.Equal(Level.Normal, w.LevelAt(Section.Battery, Battery(20)), "exactly 20%");
        Check.Equal(Level.Warning, w.LevelAt(Section.Battery, Battery(19.9)), "19.9%");
        Check.Equal(Level.Normal, w.LevelAt(Section.Battery, Battery(5, plugged: true)), "with the charger");
    }

    public static void R6b_RedWarningsOffLeavesTheIconPlain()
    {
        using var w = new World();
        var m = w.Model;
        w.Read(World.Full with { Battery = new(5, false, false, null, null, null) });
        Check.Equal(Level.Warning, m.Tray.Level);
        // The number in the icon is the CPU: a low battery does not make it red.
        m.Settings = m.Settings with { TrayIcon = TrayIcon.Cpu };
        Check.Equal(Level.Normal, m.Tray.Level, "the CPU number");
        m.Settings = m.Settings with { TrayIcon = TrayIcon.Heron, RedWarnings = false };
        Check.Equal((Level.Normal, Level.Warning), (m.Tray.Level, m.Overview.StatusLevel), "the icon only, as on the Mac");
        m.Settings = m.Settings with { RedWarnings = true, Hidden = [Section.Battery] };
        Check.Equal(("All normal", Level.Normal), (m.Overview.Status, m.Tray.Level), "a hidden section");
    }

    // MARK: 6c, history

    static List<ChartPoint> Points(this HeronModel m, TimeSpan span) => [.. m.Detail(Section.Cpu, span)!.Chart!.Series[0].Points];

    public static async Task R6c_HistoryKeepsADayAndSurvivesARestart()
    {
        using var w = new World();
        for (var minute = 0; minute <= 25 * 60; minute++) { w.Read(World.Full with { Cpu = new(minute % 100, null, 4, null, null) }); w.Pass(60); }
        w.Model.Settings = w.Model.Settings with { UpdateSeconds = 60 };
        w.Read();
        var before = w.Model.Points(TimeSpan.FromHours(24));
        Check.True(before.Count is >= 1440 and <= 1442, $"24 h of minutes, got {before.Count}");
        var chart = w.Model.Detail(Section.Cpu, TimeSpan.FromHours(24))!.Chart!;
        Check.Equal(("24 h ago", "Now", 1.0), (chart.StartLabel, chart.EndLabel, chart.Max));
        Check.Equal("1 h ago", w.Model.Detail(Section.Cpu, TimeSpan.FromHours(1))!.Chart!.StartLabel);
        await w.Restart();
        w.Read();
        var after = w.Model.Points(TimeSpan.FromHours(24));
        Check.Sequence(before.SkipLast(1).TakeLast(1000), after.SkipLast(1).TakeLast(1000), "after a restart");
    }

    public static async Task R6c_ASleepAndAStopAreGaps()
    {
        using var w = new World();
        w.Read(World.Full, 60);
        w.Pass(120);
        w.Read(World.Full, 60);
        // The first point is the start of the axis, so "10 min ago" is true.
        Check.Sequence([true, true], w.Model.Points(TenMinutes).Where(p => p.Value is null).Select(_ => true), "fine gaps");
        Check.Equal(w.Time.GetUtcNow() - TenMinutes, w.Model.Points(TenMinutes)[0].At, "the start of the axis");
        await w.Restart();
        w.Pass(1200);
        w.Read(World.Full, 60);
        Check.Equal(2, w.Model.Points(TimeSpan.FromHours(1)).Count(p => p.Value is null), "coarse gaps");
    }

    public static async Task R6c_ADamagedFileGivesAnEmptyHistory()
    {
        using var w = new World();
        w.Read(World.Full, 60);
        await w.Restart();
        var good = File.ReadAllBytes(w.Data("history.bin"));
        w.Read();
        Check.True(w.Model.Points(TenMinutes).Count > 10, "the whole file reads");
        var flipped = good.ToArray();
        flipped[good.Length / 2] ^= 1;
        foreach (var (name, bytes) in new[] { ("cut", good[..^40]), ("empty", []), ("text", "not a history"u8.ToArray()), ("one bit", flipped), ("short", good[..5]) })
        {
            await w.Restart();
            File.WriteAllBytes(w.Data("history.bin"), bytes);
            // The model that is made next reads the file.
            var again = new HeronModel(w.Hardware, w.Secrets, w.System, w.Http, w.Time, Path.Combine(w.Folder, "data"), "", "", "1");
            again.Apply(World.Full with { At = w.Time.GetUtcNow() });
            Check.Equal(null, again.Detail(Section.Cpu, TenMinutes)!.Chart, name);
            await again.DisposeAsync();
        }
    }

    public static void R6c_AClockThatIsSetBackLeavesNoFuture()
    {
        using var w = new World();
        w.Read(World.Full, 300);
        w.Time.SetClock(TimeSpan.FromMinutes(-3));
        w.Read(World.Full, 10);
        var points = w.Model.Points(TenMinutes);
        Check.True(points.All(p => p.At <= w.Time.GetUtcNow()), "a point after now");
        Check.True(points.Zip(points.Skip(1)).All(p => p.First.At < p.Second.At), "points out of order");
        Check.True(points.Count > 20, "the points before the change stay");
    }

    public static async Task R6c_ClearHistoryEmptiesTheFile()
    {
        using var w = new World();
        w.Read(World.Full, 300);
        await w.Restart();
        Check.True(new FileInfo(w.Data("history.bin")).Length > 1000, "a history to clear");
        w.Model.ClearHistory();
        UiLoop.Until(() => new FileInfo(w.Data("history.bin")).Length < 100, "empty file");
        w.Read();
        Check.Equal(null, w.Model.Detail(Section.Cpu, TenMinutes)!.Chart);
    }

    public static void R6c_TheBarsAreTheTimeOfTheGraphs()
    {
        using var w = new World();
        w.Read(World.Full with { Cpu = new(100, null, 4, null, null) }, 60);
        w.Pass(60);
        w.Read(World.Full with { Cpu = new(50, null, 4, null, null) }, 30);
        w.Model.Settings = w.Model.Settings with { GraphSeconds = 60 };
        var bars = w.Model.CardOf(Section.Cpu)!.Bars.Select(b => b.All).ToList();
        Check.Equal(60, bars.Count);
        Check.True(bars.Take(28).All(b => b == 0) && bars.TakeLast(30).All(b => b == 0.5), $"half a minute of 0.5, got {string.Join(" ", bars)}");
        w.Model.Settings = w.Model.Settings with { GraphSeconds = 600 };
        bars = [.. w.Model.CardOf(Section.Cpu)!.Bars.Select(b => b.All)];
        // Ten seconds each: a minute at 100%, a minute of pause, half a minute at 50%.
        Check.True(bars.Count(b => b == 1) is 6 or 7 && bars.Count(b => b == 0.5) is 3 or 4 && bars[^1] == 0.5 && bars[0] == 0, $"got {string.Join(" ", bars)}");
    }

    // MARK: Drives

    static VolumeReading Volume(string name, ulong free, bool external = false, string? model = null, string? label = null) =>
        new(name, label, 500 * World.GB, free * World.GB) { External = external, Model = model };

    static Snapshot With(params VolumeReading[] drives) => World.Full with { Disk = new(drives, 1000, 0) };

    public static void Drives_AnyDriveThatIsNearlyFullWarnsOnEachSurface()
    {
        using var w = new World();
        w.Read(With(Volume("C:", 300), Volume("D:", 5)));
        var m = w.Model;
        m.Settings = m.Settings with { Tooltip = [Section.Disk] };
        Check.Equal(("D: nearly full", Level.Warning), (m.Overview.Status, m.CardOf(Section.Disk)!.Level));
        Check.Sequence(["C: Normal", "D: Warning"], m.CardOf(Section.Disk)!.Drives.Select(d => $"{d.Name} {d.Level}"));
        Check.Equal(("D: nearly full", "D: has 5.00 GB free of 500 GB."), (m.Home.Headline, m.Home.Sentence));
        Check.Equal(("5.00 GB", "Free on D:, of 500 GB"), (m.TileOf(Section.Disk)!.Value, m.TileOf(Section.Disk)!.Note));
        Check.Equal("Heron · D: 5.00 GB free", m.Tray.Tooltip);
        w.Read(With(Volume("C:", 6), Volume("D:", 5)));
        Check.Equal(("2 drives nearly full", "C: has 6.00 GB free of 500 GB. D: has 5.00 GB free."), (m.Overview.Status, m.Home.Sentence));
        w.Read(With(Volume("C:", 6)));
        Check.Equal("Disk nearly full", m.Overview.Status, "a PC with one drive");
    }

    public static async Task Drives_TheOverviewHasTheChosenOnesAndEachFullOne()
    {
        using var w = new World();
        var drives = With(Volume("C:", 300), Volume("D:", 200), Volume("E:", 100, external: true), Volume("F:", 90), Volume("G:", 80));
        w.Read(drives);
        string Card() { var c = w.Model.CardOf(Section.Disk)!; return $"{string.Join(' ', c.Drives.Select(d => d.Name))} | {c.Note}"; }
        Check.Equal("C: D: F: | 3 of 5 drives", Card(), "drives in this PC, three at most");
        w.Model.ShowDrive("E:", true);
        w.Model.ShowDrive("D:", false);
        Check.Equal("C: E: F: | 3 of 4 drives", Card());
        Check.Sequence(["C: True", "D: False", "E: True", "F: True", "G: True"], w.Model.Drives.Select(d => $"{d.Name} {d.InOverview}"));
        w.Read(With(Volume("C:", 300), Volume("D:", 2), Volume("E:", 100, external: true), Volume("F:", 90), Volume("G:", 3)));
        Check.Equal("C: E: G: | 3 of 4 drives", Card(), "a full drive takes the place of another, but not one that is off");
        await w.Restart();
        w.Read(drives);
        Check.Equal("C: E: F: | 3 of 4 drives", Card(), "after a restart");
        foreach (var name in new[] { "C:", "E:", "F:", "G:" }) w.Model.ShowDrive(name, false);
        Check.Equal((" | C:", "300 GB free of 500 GB"), (Card(), Whole(w.Model.CardOf(Section.Disk)!.Figure)), "with none it is the drive of Windows");
        w.Model.ResetSettings();
        Check.Equal(0, w.Model.Settings.Drives.Count);
    }

    public static void Drives_OneThatIsOffShowsNowhereAlsoWhenItIsFull()
    {
        using var w = new World();
        var m = w.Model;
        w.Read(With(Volume("C:", 300), Volume("D:", 5)));
        m.ShowDrive("D:", false);
        Check.Equal((" free of 500 GB", 0, Level.Normal), (m.CardOf(Section.Disk)!.Figure!.Unit, m.CardOf(Section.Disk)!.Drives.Count, m.CardOf(Section.Disk)!.Level), "card");
        Check.Equal("C:", m.CardOf(Section.Disk)!.Note);
        var page = m.Detail(Section.Disk, TenMinutes)!;
        Check.Sequence(["C:"], page.Drives.Select(d => d.Name), "panel");
        Check.Equal(("1 drive", "300 GB free of 500 GB"), (page.Subtitle, page.About));
        Check.Sequence(["C:"], page.Groups[0].Rows.Select(r => r.Key), "page");
        Check.Equal(("300 GB", "Free of 500 GB"), (m.TileOf(Section.Disk)!.Value, m.TileOf(Section.Disk)!.Note));
        Check.Equal((false, false), (m.Overview.Status.Contains("full"), m.Home.Headline.Contains("full")), "no warning");
        Check.Sequence(["C: True", "D: False"], m.Drives.Select(d => $"{d.Name} {d.InOverview}"), "the menu still has it");
        m.ShowDrive("C:", false);
        m.ShowDrive("D:", true);
        Check.Equal(("5.00 GB", "D:"), (m.TileOf(Section.Disk)!.Value, m.CardOf(Section.Disk)!.Note), "without the drive of Windows");
        w.Read(With(Volume("C:", 300), Volume("D:", 200)));
        Check.Equal("200 GB", m.TileOf(Section.Disk)!.Value);
    }

    public static void Drives_TwoOnOneDiskHaveTheirOwnNames()
    {
        using var w = new World();
        w.Read(With(Volume("C:", 300, model: "ACME SSD 1TB", label: "Windows"), Volume("D:", 200, model: "ACME SSD 1TB", label: "Games"), Volume("E:", 100, model: "WDC WD10EZEX", label: "Films"), Volume("F:", 90)));
        Check.Sequence(["C: Windows", "D: Games", "E: WDC WD10EZEX", "F: "], w.Model.Detail(Section.Disk, TenMinutes)!.Drives.Select(d => $"{d.Name} {d.About}"));
    }

    public static void Names_AreShortOnACard()
    {
        foreach (var (name, wanted) in new[]
        {
            ("AMD Ryzen 5 3600 6-Core Processor", "Ryzen 5 3600"), ("AMD Ryzen 7 5700U with Radeon Graphics", "Ryzen 7 5700U"),
            ("13th Gen Intel(R) Core(TM) i7-1360P", "Core i7-1360P"), ("Intel(R) Core(TM) i7-9700K CPU @ 3.60GHz", "Core i7-9700K"),
            ("Intel(R) Core(TM) Ultra 7 155H", "Core Ultra 7 155H"), ("Snapdragon(R) X Elite - X1E78100", "Snapdragon X Elite - X1E78100"), ("Processor", "Processor"),
        }) Check.Equal(wanted, PartNames.Cpu(name));
        foreach (var (name, wanted) in new[] { ("NVIDIA GeForce RTX 2070", "GeForce RTX 2070"), ("AMD Radeon(TM) Graphics", "Radeon Graphics"), ("Intel(R) UHD Graphics 630", "Intel UHD Graphics 630") })
            Check.Equal(wanted, PartNames.Gpu(name));
        foreach (var (name, wanted) in new[] { ("Realtek PCIe GBE Family Controller", "Realtek PCIe GBE"), ("Intel(R) Ethernet Controller (3) I226-V #2", "Intel Ethernet I226-V"), ("Intel(R) Wi-Fi 6 AX200 160MHz", "Intel Wi-Fi 6 AX200 160MHz") })
            Check.Equal(wanted, PartNames.Adapter(name));
        foreach (var (name, wanted) in new[] { ("Samsung SSD 990 PRO 1TB", "Samsung 990 PRO"), ("KINGSTON SA400M8120G", "Kingston SA400M8120G"), ("WDC WD10EZEX-08WN4A0", "WDC WD10EZEX-08WN4A0"), ("NVMe SSD 512GB", "NVMe SSD 512GB"), ("CT1000P3PSSD8", "CT1000P3PSSD8") })
            Check.Equal(wanted, PartNames.Drive(name));
    }

    public static void Names_TheMemoryLineLeavesOutWhatIsNotKnown()
    {
        using var w = new World();
        string Note(params ModuleReading[] modules) { w.Read(World.Full with { Memory = World.Full.Memory! with { Modules = modules } }); return w.Model.CardOf(Section.Memory)!.Note!; }
        Check.Equal("32.0 GB installed", Note());
        Check.Equal("2 × 16 GB", Note(new(null, 16 * World.GB, null, null, null, null), new(null, 16 * World.GB, null, null, null, null)));
        Check.Equal("DDR4 · 2666 MHz · 1 × 16 GB + 2 × 8 GB", Note(new("A", 16 * World.GB, "DDR4", 3200, null, null), new("B", 8 * World.GB, "DDR4", 2666, null, null), new("C", 8 * World.GB, "DDR4", null, null, null)));
        Check.Equal("Kind DDR4, 2666 MHz; Module 1 16 GB; B 8 GB · Kingston · K8", string.Join("; ", ((Func<PageGroup>)(() =>
        {
            Note(new(null, 16 * World.GB, "DDR4", 3200, null, null), new("B", 8 * World.GB, "DDR4", 2666, "KINGSTON", "K8"));
            return w.Model.Detail(Section.Memory, TenMinutes)!.Made!;
        }))().Rows.Select(r => $"{r.Key} {r.Value}")));
    }

    // MARK: Sampling

    public static async Task SamplingIsSlowInTheTrayAndFastWhenOpen()
    {
        using var w = new World();
        var m = w.Model;
        void Step(double seconds)
        {
            // The thread waits on the clock of the test: go on when it sleeps.
            UiLoop.Until(() => w.Time.HasTimer(TimeSpan.FromSeconds(seconds)), $"wait of {seconds} s");
            var before = w.Hardware.Reads.Count;
            w.Time.Advance(TimeSpan.FromSeconds(seconds));
            UiLoop.Until(() => w.Hardware.Reads.Count == before + 1, "next reading");
            UiLoop.Settle();
        }
        m.Start();
        UiLoop.Until(() => w.Hardware.Reads.Count == 1, "first reading");
        UiLoop.Settle();
        Check.Equal(false, m.HasReadings, "the first reading has no rate");
        Step(0.5);
        Check.Equal(true, m.HasReadings);
        UiLoop.Until(() => w.Time.HasTimer(TimeSpan.FromSeconds(5)), "wait of 5 s");
        Check.Equal(false, w.Time.HasTimer(TimeSpan.FromSeconds(4.9)), "a shorter wait in the tray");
        Check.Equal(true, w.Hardware.Reads.All(p => !p), "no process list in the tray");
        // Opened: a new reading after half a second, then at the chosen time.
        m.Show(true, Section.Cpu, false);
        Step(0.5);
        Check.Equal(true, w.Hardware.Reads.Last(), "the process list of the panel");
        Step(2);
        w.Hardware.Fails = true;
        Step(2);
        w.Hardware.Fails = false;
        Step(2);
        Check.Equal(true, m.HasReadings, "after a reading that failed");
        m.Show(false, null, false);
        UiLoop.Until(() => !w.Time.HasTimer(TimeSpan.FromSeconds(2)), "slow wait");
        Step(5);
        Check.Equal(false, w.Hardware.Reads.Last(), "closed again");
        await m.DisposeAsync();
        Check.Equal((true, 1), (w.Hardware.Disposed, w.Hardware.Threads.Count), "one thread, and the hardware is closed");
    }

    // MARK: 6i, alerts for this PC

    static Snapshot Load(double percent) => World.Full with { Cpu = World.Full.Cpu! with { Percent = percent } };

    public static void R6i_ARuleNeedsItsFullMinute()
    {
        using var w = new World();
        w.Read(Load(95), 55);
        Check.Equal(0, w.System.Notices.Count, "55 s");
        w.Pass(5);
        w.Read(Load(95));
        Check.Equal(("CPU load high · 95%", "Above 90% for 1 minute. Using the most: Chrome at 9% of CPU.", "Cpu"), w.System.Notices.Single());
        // One reading below the limit starts the minute again. Exactly at the limit is not above it.
        using var again = new World();
        again.Read(Load(95), 50);
        again.Pass(5);
        again.Read(Load(90));
        again.Pass(5);
        again.Read(Load(95), 55);
        Check.Equal(0, again.System.Notices.Count, "after a pause in the load");
        using var slept = new World();
        slept.Read(Load(95), 50);
        slept.Pass(3600);
        slept.Read(Load(95), 50);
        Check.Equal(0, slept.System.Notices.Count, "a sleep is not part of the minute");
        // Heron can read once each minute: this is no sleep.
        using var slow = new World();
        slow.Model.Settings = slow.Model.Settings with { UpdateSeconds = 60 };
        slow.Read(Load(95));
        slow.Pass(60);
        slow.Read(Load(95));
        Check.Equal(1, slow.System.Notices.Count, "with a reading each minute");
    }

    public static void R6i_ARuleFiresOnceUntilTheValueIsGoodAgain()
    {
        using var w = new World();
        w.Read(Load(95), 3600);
        Check.Equal(1, w.System.Notices.Count, "an hour of load");
        w.Pass(5);
        w.Read(Load(20));
        w.Pass(5);
        w.Read(Load(95), 60);
        Check.Equal(2, w.System.Notices.Count, "after recovery");
        w.Pass(5);
        w.Read(Load(20));
        w.Pass(5);
        w.Read(Load(95), 60);
        Check.Equal(2, w.System.Notices.Count, "again in less than ten minutes");
    }

    public static void R6i_EachRuleHasItsText()
    {
        using var w = new World();
        w.Model.Settings = w.Model.Settings with
        {
            Rules = [.. w.Model.Settings.Rules.Select(r => r with { Seconds = 0 }), new("gpu", RuleMetric.GpuLoad, 90, 0, null, true), new("off", RuleMetric.CpuLoad, 1, 0, null, false)],
        };
        w.Read(World.Full with
        {
            Gpu = new(99, null, null, null), Memory = new(31 * World.GB, 32 * World.GB, null, null, null),
            Disk = new([new("C:", null, 500 * World.GB, 82 * World.GB / 10)], null, null), Battery = new(9, false, false, TimeSpan.FromMinutes(25), null, null),
        });
        Check.Sequence(
        [
            "Memory used high · 97%: 31.0 of 32.0 GB in use. Using the most: Chrome at 4.7 GB.",
            "Drive C: almost full · 8.19 GB free: 8.19 GB left on C:. Empty the Recycle Bin or move large files to another drive.",
            "Battery low · 9%: About 25m left. Connect the charger.", "GPU load high · 99%: Above 90%.",
        ], w.System.Notices.Select(n => $"{n.Title}: {n.Body}"));
    }

    public static async Task R6i_ASentAlertIsInTheListWithItsTimeAndInNoFile()
    {
        using var w = new World();
        w.Model.Settings = w.Model.Settings with { Rules = [new("gpu", RuleMetric.GpuLoad, 90, 0, null, true)] };
        void Peak() { w.Read(World.Full with { Gpu = World.Full.Gpu! with { Percent = 99 } }); w.Read(); }
        Peak();
        Check.Equal("GPU load high · 99%, Today at 14:26", string.Join("; ", w.Model.Sent.Select(s => $"{s.Title}, {s.When}")));
        w.Pass(60);
        Peak();
        Check.Equal(1, w.Model.Sent.Count, "at most one in 10 minutes");
        w.Model.Settings = w.Model.Settings with { LimitRepeats = false };
        Peak();
        Check.Equal((2, 2), (w.Model.Sent.Count, w.System.Notices.Count), "each time, when the user wants that");
        foreach (var (days, when) in new[] { (1, "Yesterday at 14:27"), (1, "Tuesday at 14:27"), (4, "Tuesday at 14:27"), (1, "December 22 at 14:27") })
        {
            w.Time.SetClock(TimeSpan.FromDays(days));
            Check.Equal(when, w.Model.Sent[0].When, $"{days} days later");
        }
        await w.Model.DisposeAsync();
        Check.Equal(false, w.AllFiles().Contains("GPU load high"), "an alert in a file");
        w.Model.ClearSent();
        Check.Equal(0, w.Model.Sent.Count);
    }

    public static void R6i_ARuleSaysItsReadingNow()
    {
        using var w = new World();
        w.Read();
        Check.Equal("45%, 54%, 341 GB free, 72%", string.Join(", ", w.Model.Rules.Select(r => r.Now)));
    }

    // MARK: 6a, the pages of the Mac

    public static void R6a_APageHasItsReadingsAndItsLists()
    {
        using var w = new World();
        w.Read(World.Full, 5);
        static string Page(Detail d) => $"{d.About} | {string.Join(", ", d.Readings.Select(r => $"{r.Key} {r.Value}"))} | "
            + string.Join("; ", d.Groups.Select(g => $"{g.Title}: {string.Join(", ", g.Rows.Select(r => $"{r.Key} {r.Value}"))}"));
        string Of(Section s) => Page(w.Model.Detail(s, TenMinutes)!);
        Check.True(Of(Section.Cpu).StartsWith("Fast CPU, 16 threads | All Cores 45%, User 30%, System 15% | Top Processes: "), Of(Section.Cpu));
        Check.True(Of(Section.Memory).StartsWith("32.0 GB installed · DDR5 · 6000 MHz · 2 × 16 GB | Used 17.4 GB, Cached 9.8 GB, Committed 22.1 GB | What Fills It: In use 17.4 GB, Cached 9.8 GB, Free 4.8 GB; Largest Apps: "), Of(Section.Memory));
        Check.True(Of(Section.Disk).StartsWith("C: 341 GB free of 953 GB | Read 8.5 MB/s, Write 2.0 MB/s | Drives: "), Of(Section.Disk));
        Check.Equal("On battery | Charge 72% | Battery: Health 91%, Charge cycles 212; Power: Power On battery, Time left 4h 10m", Of(Section.Battery));
        // The chart of a reading ends at the value beside it.
        foreach (var section in w.Model.Parts)
            foreach (var r in w.Model.Detail(section, TenMinutes)!.Readings)
                Check.Equal(r.Value, r.Chart!.Text(r.Chart.Series[0].Points[^1].Value!.Value), $"{section} {r.Key}");
        w.Model.Settings = w.Model.Settings with { ShowCpuProcesses = false, ShowMemoryProcesses = false };
        string Titles(Section s) => string.Join(", ", w.Model.Detail(s, TenMinutes)!.Groups.Select(g => g.Title));
        Check.Equal(("", "What Fills It, Modules"), (Titles(Section.Cpu), Titles(Section.Memory)), "lists that the user turned off");
    }

    public static void R6a_AReadingThatWindowsDoesNotGiveIsNotOnThePage()
    {
        using var w = new World();
        w.Read(World.Full with { Cpu = World.Full.Cpu! with { User = null, System = null }, Memory = World.Full.Memory! with { Cached = null, CommitUsed = null } });
        Check.Equal("All Cores", string.Join(", ", w.Model.Detail(Section.Cpu, TenMinutes)!.Readings.Select(r => r.Key)));
        Check.Equal("Used", string.Join(", ", w.Model.Detail(Section.Memory, TenMinutes)!.Readings.Select(r => r.Key)));
        Check.Equal(0, w.Model.CardOf(Section.Cpu)!.Parts.Count, "no parts of the CPU");
    }

    public static void R6b_TheOverviewPageSaysWhatNeedsALookFirst()
    {
        using var w = new World();
        var bad = World.Full with
        {
            Cpu = World.Full.Cpu! with { Percent = 97 }, Battery = World.Full.Battery! with { Percent = 12, PluggedIn = false, Charging = false },
            Disk = World.Full.Disk! with { Volumes = [new("C:", "Windows", World.Full.Disk!.Volumes[0].Total, 6 * World.GB)] },
        };
        for (var i = 0; i < 16; i++) { w.Read(bad); w.Pass(5); }
        var home = w.Model.Home;
        Check.Equal(("CPU busy", (Section?)Section.Cpu, "CPU 97% now|Busy from 90% for a minute|Last 10 min"), (home.Headline, home.About, string.Join('|', home.Chips)));
        Check.Equal("Disk nearly full: Windows (C:) has 6.00 GB free of 953 GB.; Low battery: 12% left. The PC is not plugged in.", string.Join("; ", home.Also.Select(a => $"{a.Title}: {a.Text}")));
        Check.Equal(("CPU busy for a minute", 2), (w.Model.Overview.Status, w.Model.Overview.More));
        // A tile that the user hid says nothing, and its part keeps its page.
        w.Model.Settings = w.Model.Settings with { HiddenTiles = [Section.Cpu, Section.Battery] };
        home = w.Model.Home;
        Check.Equal(("Disk nearly full", 0, "Used 99% now|Nearly full under 47.6 GB free"), (home.Headline, home.Also.Count, string.Join('|', home.Chips)));
        Check.Equal((4, 6, 6), (home.Tiles.Count, w.Model.Tiles.Count, w.Model.Parts.Count), "tiles shown, all tiles, parts");
        w.Model.Settings = w.Model.Settings with { HiddenTiles = [Section.Cpu, Section.Disk] };
        Check.Equal(("Low battery", "Charge 12% now|Low under 20%|Last 3 hours"), (w.Model.Home.Headline, string.Join('|', w.Model.Home.Chips)));
    }

    public static void R6a_ADiskWithNoRatesKeepsItsListsAndAFullOneHasNoRedRate()
    {
        using var w = new World();
        var full = World.Full.Disk! with { Volumes = [new("C:", "Windows", World.Full.Disk!.Volumes[0].Total, 6 * World.GB)] };
        w.Read(World.Full with { Disk = full with { ReadPerSecond = null, WritePerSecond = null } });
        var d = w.Model.Detail(Section.Disk, TenMinutes)!;
        Check.Equal((0, "Drives"), (d.Readings.Count, d.Groups[0].Title));
        w.Read(World.Full with { Disk = full });
        d = w.Model.Detail(Section.Disk, TenMinutes)!;
        Check.Equal((Level.Normal, Level.Warning), (d.Readings[0].Level, d.Groups[0].Rows[0].Level));
    }

    public static void R6a_AChartOfAMinuteDrawsWithAReadingEachMinute()
    {
        using var w = new World();
        w.Model.Settings = w.Model.Settings with { UpdateSeconds = 60, GraphSeconds = 60 };
        for (var i = 0; i < 4; i++) { w.Read(); w.Pass(61); }
        w.Read();
        Check.Sequence([0.45, 0.45], w.Model.Detail(Section.Cpu, w.Model.Settings.GraphTime)!.Chart!.Series[0].Points.Select(p => Math.Round(p.Value ?? -1, 2)));
    }

    public static void R6b_AWaveHasNoZeroForATimeWithNoReading()
    {
        using var w = new World();
        w.Read();
        IReadOnlyList<double> Cpu() => w.Model.Tiles.Single(t => t.Section == Section.Cpu).Wave;
        Check.Sequence([0.45, 0.45], Cpu().Select(v => Math.Round(v, 2)), "the first reading is a level");
        w.Pass(300);
        w.Read();
        Check.True(Cpu().Count > 1 && Cpu().Concat(w.Model.Home.Crest).All(v => Math.Round(v, 2) == 0.45), $"a pause: {string.Join(' ', Cpu())}");
    }

    // MARK: 6j, settings

    public static async Task R6j_SettingsComeBackAfterARestart()
    {
        using var w = new World();
        // No shortcut and no rule are choices, not missing values.
        var chosen = new Settings { Appearance = Appearance.Dark, UpdateSeconds = 5, TrayIcon = TrayIcon.Ai, Shortcut = null, PrivacyMode = true, Hidden = [Section.Gpu], Rules = [] };
        w.Model.Settings = chosen;
        var s = (await w.Restart()).Settings;
        Check.Equal((Appearance.Dark, 5, TrayIcon.Ai, (string?)null, true, 0), (s.Appearance, s.UpdateSeconds, s.TrayIcon, s.Shortcut, s.PrivacyMode, s.Rules.Count));
        Check.Sequence([Section.Gpu], s.Hidden);
        Check.Sequence(["data/settings.json", "data/history.bin"], Directory.EnumerateFiles(w.Folder, "*", SearchOption.AllDirectories)
            .Select(f => Path.GetRelativePath(w.Folder, f).Replace('\\', '/')).OrderDescending(), "no second file stays");
    }

    public static async Task R6j_TheNewSettingsComeBackAndABadOneIsRepaired()
    {
        using var w = new World();
        w.Model.Settings = w.Model.Settings with
        {
            GraphSeconds = 3600, HiddenTiles = [Section.Gpu, Section.Gpu], SidebarHidden = true, ShowCores = false, LimitRepeats = false, AiShowUsed = true, AiLowAt = 40,
        };
        var s = (await w.Restart()).Settings;
        Check.Equal((3600, 1, true, false, false, true, 40), (s.GraphSeconds, s.HiddenTiles.Count, s.SidebarHidden, s.ShowCores, s.LimitRepeats, s.AiShowUsed, s.AiLowAt));
        w.Model.Settings = s with { GraphSeconds = 17 };
        Check.Equal(600, w.Model.Settings.GraphSeconds, "a time that no graph has");
        w.Model.ResetSettings();
        Check.Equal((600, 0, false, true, 4), (w.Model.Settings.GraphSeconds, w.Model.Settings.HiddenTiles.Count, w.Model.Settings.SidebarHidden, w.Model.Settings.ShowCores, w.Model.Settings.Rules.Count));
    }

    public static async Task R6j_ABadValueLosesOnlyItself()
    {
        async Task<Settings> With(string text)
        {
            using var w = new World();
            File.WriteAllText(w.Data("settings.json"), text);
            await Task.CompletedTask;
            return w.Model.Settings;
        }
        var s = await With("""
            {"future":{"a":1},"updateSeconds":9000,"trayIcon":"clock","appearance":7,"privacyMode":"yes","order":["battery","cpu"],"hidden":null,
             "aiCritical":false,"rules":[{"id":"x","metric":"cpuLoad"}],"tooltip":["cpu","cpu","weather"]}
            """);
        Check.Equal((60, TrayIcon.Heron, Appearance.System, false, false), (s.UpdateSeconds, s.TrayIcon, s.Appearance, s.PrivacyMode, s.AiCritical));
        Check.Sequence([Section.Battery, Section.Cpu, Section.Gpu, Section.Memory, Section.Network, Section.Disk, Section.Ai], s.Order, "sections that the file does not know");
        Check.Equal((4, 0, 3), (s.Rules.Count, s.Hidden.Count, s.Tooltip.Count));
        foreach (var bad in new[] { "", "{", "null", "[1]", "{\"updateSeconds\":1,\"updateSeconds\":5}", "\0\0\0", "{\"rules\":[null]}" })
            Check.Equal(("Ctrl+Alt+H", 2), ((await With(bad)).Shortcut, (await With(bad)).UpdateSeconds), bad);
    }

    public static void R6j_AFileThatCannotBeWrittenIsNoCrash()
    {
        using var w = new World();
        w.Model.Settings = w.Model.Settings with { UpdateSeconds = 1 };
        var good = File.ReadAllText(w.Data("settings.json"));
        // The write of the second file fails: the first one stays whole.
        Directory.CreateDirectory(w.Data("settings.json.tmp"));
        w.Model.Settings = w.Model.Settings with { UpdateSeconds = 5 };
        Check.Equal((5, good), (w.Model.Settings.UpdateSeconds, File.ReadAllText(w.Data("settings.json"))));
    }
}
