namespace Heron.Core.Tests;

static partial class Cases
{
    static void Show(this HeronModel m, params (Section Section, Look Look)[] items) => m.Settings = m.Settings with
    {
        Strip = m.Settings.Strip with { Items = [.. items.Select(i => new StripItem(i.Section, true, i.Look))] },
    };
    static string Line(this Strip s) => string.Join(" | ", s.Parts.Select(p => string.Join(";", new[] { p.Label, p.Text, p.Second }.OfType<string>())));

    public static void Strip_EachLookHasTheTextOfTheOtherSurfaces()
    {
        using var w = new World();
        w.Read(World.Full, 60);
        var m = w.Model;
        foreach (var (section, wanted) in new[]
        {
            (Section.Cpu, "CPU;45% | CPU;45% | 45% | 45%"), (Section.Gpu, "GPU;29% | GPU;29% | 29% | 29%"),
            (Section.Memory, "MEM;54% | MEM;54% | 17.4 GB used | 14.6 GB available | 54% | 54%"),
            (Section.Network, "↓ 4.2 MB/s;↑ 310 KB/s | ↓ 4.2 MB/s | ↑ 310 KB/s | ↓ 4.2 MB/s"),
            (Section.Disk, "C:;341 GB free | C:;612 GB used | C:;64% | C:;64%"), (Section.Battery, "72% | 72% | 72%"),
        })
            Check.Equal(wanted, string.Join(" | ", Looks.Of(section).Select(look => { m.Show((section, look)); return m.Strip().Line(); })), $"{section}");
        m.Show((Section.Cpu, Look.Graph));
        Check.Equal((8, 0.452), (m.Strip().Parts[0].Values.Count, m.Strip().Parts[0].Values[^1]));
        m.Show((Section.Network, Look.Graph));
        Check.True(m.Strip().Parts[0].Values.Count >= 12, "the last minute of the network");
        Check.Equal("Network ↓ 4.2 MB/s", m.Strip().Spoken);
    }

    public static void Strip_IsEmptyAtFirstAndLeavesOutWhatThisPcDoesNotHave()
    {
        using var w = new World();
        var m = w.Model;
        Check.Equal("Cpu Gpu Memory Network Disk Battery Ai", string.Join(' ', m.Settings.Strip.Items.Select(i => i.Section)));
        m.Show((Section.Cpu, Look.Bar), (Section.Battery, Look.Both), (Section.Gpu, Look.Bar), (Section.Ai, Look.Limits));
        Check.Equal(0, m.Strip().Parts.Count, "before the first reading");
        w.Read(World.Full with { Battery = null, Gpu = null });
        Check.Equal("CPU;45%", m.Strip().Line());
        m.Settings = m.Settings with { Strip = new() };
        Check.Equal(0, m.Strip().Parts.Count, "every item is off until the user wants it");
    }

    public static async Task Strip_HasAnItemForEachChosenDrive()
    {
        using var w = new World();
        w.Read(With(Volume("C:", 300), Volume("D:", 5), Volume("E:", 100)));
        w.Model.Show((Section.Disk, Look.Free));
        Check.Equal("C:;300 GB free", w.Model.Strip().Line());
        Check.Equal(Level.Normal, w.Model.Strip().Parts[0].Level, "the red of another drive");
        w.Model.ShowDriveOnStrip("D:", true);
        Check.Equal(("C:;300 GB free | D:;5.00 GB free", "C: 300 GB free, D: 5.00 GB free"), (w.Model.Strip().Line(), w.Model.Strip().Spoken));
        Check.Sequence([Level.Normal, Level.Warning], w.Model.Strip().Parts.Select(p => p.Level));
        w.Model.ShowDriveOnStrip("C:", false);
        await w.Restart();
        w.Read(With(Volume("C:", 300), Volume("D:", 5)));
        Check.Equal("D:;5.00 GB free", w.Model.Strip().Line(), "after a restart");
        w.Model.ShowDriveOnStrip("D:", false);
        Check.Equal("C:;300 GB free", w.Model.Strip().Line(), "with none it is the drive of Windows");
        w.Model.ShowDriveOnStrip("D:", true);
        w.Read(With(Volume("C:", 300)));
        Check.Equal("C:;300 GB free", w.Model.Strip().Line(), "a drive that went away");
    }

    public static void Strip_ItsKeyChangesWithThePictureOnly()
    {
        using var w = new World();
        var m = w.Model;
        m.Show((Section.Cpu, Look.Bar), (Section.Network, Look.Both));
        w.Read(World.Full);
        var key = m.Strip().Key;
        Check.Equal(key, m.Strip().Key);
        w.Read(World.Full with { Memory = null });
        Check.Equal(key, m.Strip().Key, "memory is not in the strip");
        m.Settings = m.Settings with { Strip = m.Settings.Strip with { MetricColours = true } };
        Check.True(key != m.Strip().Key, "other colours are another picture");
    }

    public static void Strip_WarnsWithTheRulesOfTheOverview()
    {
        using var w = new World();
        var m = w.Model;
        m.Show((Section.Cpu, Look.Bar), (Section.Gpu, Look.Bar), (Section.Network, Look.Both));
        w.Read(World.Full, 60);
        Check.Sequence([Level.Normal, Level.Normal, Level.Normal], m.Strip().Parts.Select(p => p.Level));
        Check.Equal((Level.Warning, "96%"), (m.Strip(busy: true).Parts[0].Level, m.Strip(busy: true).Parts[0].Text), "the preview of a busy PC");
        w.Read(World.Full with { Gpu = new(97, "Fast GPU", null, null) }, 65);
        Check.Sequence([Level.Normal, Level.Warning, Level.Normal], m.Strip().Parts.Select(p => p.Level));
        Check.Equal(("GPU busy for a minute", Level.Warning), (m.Overview.Status, m.CardOf(Section.Gpu)!.Level));
        m.Settings = m.Settings with { RedWarnings = false };
        Check.True(m.Strip().Parts.Concat(m.Strip(busy: true).Parts).All(p => p.Level == Level.Normal), "red warnings are off");
    }

    public static void Strip_ShowsTheUrgentOrTheChosenLimits()
    {
        using var w = new World();
        w.SaveAccounts(("a", Provider.Claude, "Personal", false), ("b", Provider.Claude, "Work", false));
        w.ClaudeWorks();
        w.Read();
        w.Refresh();
        var m = w.Model;
        m.Show((Section.Ai, Look.Limits));
        void Set(Func<StripSettings, StripSettings> change) => m.Settings = m.Settings with { Strip = change(m.Settings.Strip) };
        string Limits() => m.Strip().Parts is [var p] ? string.Join(" ", p.Limits.Select(l => $"{l.Initials}:{l.Title}:{l.Text}:{l.Level}")) + $" +{p.More}" : "none";
        Check.Equal("P:WEEKLY:24%:Warning W:WEEKLY:24%:Warning +0", Limits());
        Set(s => s with { Limits = 1, LimitNames = false });
        Check.Equal("P::24%:Warning +1", Limits());
        Check.Equal("Claude P Weekly 24% left, 1 more", m.Strip().Spoken);
        Set(s => s with { Limits = 0 });
        Check.Equal("none", Limits(), "icon only");
        Set(s => s with { OnlyChosen = true, Chosen = ["b/session", "gone/weekly", "a/weekly"] });
        Check.Equal("W::62%:Normal P::24%:Warning +0", Limits(), "the order of the user, without a limit that is gone");
        Check.Sequence(["a/session Claude P 62% left", "a/weekly Claude P 24% left", "b/session Claude W 62% left", "b/weekly Claude W 24% left"],
            m.StripChoices.Select(c => $"{c.Id} {c.Provider} {c.Value}"));
        m.RemoveAccount("b");
        Check.Sequence(["gone/weekly", "a/weekly"], m.Settings.Strip.Chosen, "a removed account takes its limits with it");
    }

    public static void Strip_ACalmLimitShowsOnlyWhenChosen()
    {
        using var w = ClaudeWorld();
        w.ClaudeWorks(() => w.ClaudeUsage(session: 5, weekly: 10));
        w.Read();
        w.Refresh();
        w.Model.Show((Section.Ai, Look.Limits));
        Check.Equal(0, w.Model.Strip().Parts.Count);
        w.Model.Settings = w.Model.Settings with { Strip = w.Model.Settings.Strip with { OnlyChosen = true, Chosen = ["a/weekly"] } };
        Check.Equal("90%", w.Model.Strip().Parts[0].Limits[0].Text);
    }

    public static void Strip_BitsAreOnEverySurface()
    {
        using var w = new World();
        w.Read(World.Full, 5);
        var m = w.Model;
        m.Show((Section.Network, Look.Both));
        m.Settings = m.Settings with { NetworkInBits = true, Tooltip = [Section.Network] };
        var chart = m.Detail(Section.Network, TenMinutes)!.Chart!;
        foreach (var text in new[] { m.Strip().Line(), m.Tray.Tooltip, Whole(m.CardOf(Section.Network)!.Figure), m.TileOf(Section.Network)!.Value, m.Detail(Section.Network, TenMinutes).RowOf("Download")!, chart.Text(4_200_000) })
            Check.True(text.Contains("34 Mb/s"), text);
        Check.True(m.Detail(Section.Disk, TenMinutes).RowOf("Read")!.EndsWith("MB/s"), "a drive stays in bytes");
    }

    public static async Task Strip_SettingsComeBackAndABadItemIsRepaired()
    {
        using var w = new World();
        w.Model.Settings = w.Model.Settings with { Strip = new StripSettings().Clean().Move(Section.Ai, 0).Change(Section.Cpu, i => i with { On = true, Look = Look.Gauge }) with { Limits = 9, LabelsAbove = true } };
        var s = (await w.Restart()).Settings.Strip;
        Check.Equal("Ai Cpu Gpu Memory Network Disk Battery", string.Join(' ', s.Items.Select(i => i.Section)));
        Check.Equal((new StripItem(Section.Cpu, true, Look.Gauge), 5, true), (s.Of(Section.Cpu), s.Limits, s.LabelsAbove));
        var bad = new StripSettings { Items = [new(Section.Cpu, true, default(Look).Upside()), null!, new(Section.Cpu, false, Look.Bar)] }.Clean();
        Check.Equal((7, new StripItem(Section.Cpu, true, Look.Bar)), (bad.Items.Count, bad.Items[0]));
        Check.Equal("Hidden · Bar · no label", Looks.About(new(Section.Cpu, false, Look.Bar, false), s));
        Check.Equal("Most urgent · up to 5", Looks.About(new(Section.Ai, true, Look.Limits), s));
    }

    static Look Upside(this Look _) => (Look)99;

    public static void Strip_StandsBesideTheTrayOrNotAtAll()
    {
        // The real taskbar of a PC with Windows 11.
        Box screen = new(0, 0, 2560, 1440), bar = new(0, 1392, 2560, 48);
        Check.Equal(new Box(1936, 1392, 300, 48), Placement.Strip(bar, screen, 1325, 2242, 300, 1));
        Check.Equal(new Box(1930, 1392, 300, 48), Placement.Strip(bar, screen, 1325, 2242, 300, 2), "at 200% the space is wider");
        Check.Equal(null, Placement.Strip(bar, screen, 1930, 2242, 300, 1), "the app buttons need the room");
        Check.Equal(null, Placement.Strip(bar with { Y = 1438 }, screen, 1325, 2242, 300, 1), "a taskbar that hides");
        Check.Equal(null, Placement.Strip(new(0, 0, 62, 1440), screen, 0, 1300, 300, 1), "an upright taskbar");
        Check.Equal(null, Placement.Strip(bar, screen, 1325, 2242, 0, 1), "nothing to show");
    }
}