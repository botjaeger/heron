using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using Heron.App;
using Heron.Core;

// A small console test with no test framework: every public static method of `Cases` is one case.
// Run: dotnet run --project windows/app/tests [part of a name]. The exit code is 1 when a case fails.

var failed = 0;
var cases = typeof(Cases).GetMethods(BindingFlags.Public | BindingFlags.Static | BindingFlags.DeclaredOnly)
    .Where(m => args.Length == 0 || args.Any(m.Name.Contains)).OrderBy(m => m.Name, StringComparer.Ordinal).ToList();
foreach (var test in cases)
{
    try
    {
        test.Invoke(null, null);
        Console.WriteLine($"PASS {test.Name}");
    }
    catch (TargetInvocationException e)
    {
        failed++;
        Console.WriteLine($"FAIL {test.Name}: {(e.InnerException is CheckException c ? c.Message : e.InnerException)}");
    }
}
Console.WriteLine($"{cases.Count} cases, {failed} failed");
return failed == 0 && cases.Count > 0 ? 0 : 1;

sealed class CheckException(string message) : Exception(message);

static class Cases
{
    static void Check(bool good, string what) { if (!good) throw new CheckException(what); }
    static void Same<T>(T wanted, T got, string what) => Check(EqualityComparer<T>.Default.Equals(wanted, got), $"{what}: wanted {wanted}, got {got}");

    // MARK: 6o, contrast

    static readonly (string Name, Tone Tone)[] sections =
        [("Cpu", Palette.Cpu), ("Gpu", Palette.Gpu), ("Memory", Palette.Memory), ("Network", Palette.Network), ("Disk", Palette.Disk), ("Ai", Palette.Ai)];
    /// <summary>Colours that are never the colour of a text.</summary>
    static readonly (string, Tone)[] marks = [("Battery", Palette.Battery)];

    static void Reaches(double least, string name, uint over, uint under, bool dark)
    {
        var got = Palette.Contrast(over, under);
        Check(got >= least, $"{name}, {(dark ? "dark" : "light")}: {got:0.00} is below {least}");
    }

    static void Each(Action<bool> check) { check(false); check(true); }

    public static void ContrastIsThatOfWcag()
    {
        Same(21.0, Math.Round(Palette.Contrast(0x000000, 0xFFFFFF), 2), "black on white");
        Same(4.48, Math.Round(Palette.Contrast(0xFFFFFF, 0x777777), 2), "white on 777777");
        Same(0x804020u, Palette.Mix(0xFF8040, 0x000000, 0.5), "half black");
    }

    public static void TextReaches4Point5OnEverySurface() => Each(dark =>
    {
        (string, Tone)[] texts = [("Ink", Palette.Ink), ("Muted", Palette.Muted), ("NavyText", Palette.NavyText), ("Warning", Palette.Warning), ("Caution", Palette.Caution), .. sections];
        (string, Tone)[] surfaces = [("Stock", Palette.Stock), ("Sheet", Palette.Sheet), ("Selected", Palette.Selected)];
        foreach (var (text, tone) in texts)
            foreach (var (surface, ground) in surfaces) Reaches(4.5, $"{text} on {surface}", tone.In(dark), ground.In(dark), dark);
        foreach (var (surface, ground) in new[] { ("Track", Palette.Track), ("Segment", Palette.Segment), ("calm sheet", Palette.CalmGround), ("alarm sheet", Palette.AlarmGround), ("Taskbar", Palette.Taskbar) })
            Reaches(4.5, $"Ink on {surface}", Palette.Ink.In(dark), ground.In(dark), dark);
        foreach (var (name, tone) in sections.Append(("Warning", Palette.Warning)).Append(("Caution", Palette.Caution)).Append(("ClaudeText", Palette.ClaudeText)))
            Reaches(4.5, $"{name} on Taskbar", tone.In(dark), Palette.Taskbar.In(dark), dark);
        Reaches(4.5, "NavyText on Track", Palette.NavyText.In(dark), Palette.Track.In(dark), dark);
        Reaches(4.5, "calm label", Palette.CalmLabel.In(dark), Palette.CalmGround.In(dark), dark);
        Reaches(4.5, "alarm label", Palette.AlarmLabel.In(dark), Palette.AlarmGround.In(dark), dark);
        Reaches(4.5, "OnNavy on Navy", Palette.OnNavy.In(dark), Palette.Navy.In(dark), dark);
    });

    public static void PillTextReaches4Point5OnItsTint() => Each(dark =>
    {
        foreach (var (name, tone) in new[] { ("Memory", Palette.Memory), ("Caution", Palette.Caution), ("Warning", Palette.Warning) })
        {
            var tint = Palette.Mix(Palette.Stock.In(dark), tone.In(dark), Palette.TintAlpha(dark));
            Reaches(4.5, $"{name} pill", Palette.OnTint(tone).In(dark), tint, dark);
        }
    });

    public static void MarksReach3() => Each(dark =>
    {
        foreach (var (name, tone) in sections.Concat(marks).Append(("Warning", Palette.Warning)).Append(("Caution", Palette.Caution)))
        {
            Reaches(3, $"{name} bar on Track", tone.In(dark), Palette.Track.In(dark), dark);
            Reaches(3, $"{name} icon on its tile", tone.In(dark), Palette.Mix(Palette.Sheet.In(dark), tone.In(dark), Palette.TintAlpha(dark)), dark);
        }
        Reaches(3, "knob on Navy", Palette.KnobOn.In(dark), Palette.Navy.In(dark), dark);
        Reaches(3, "knob on Track", Palette.Muted.In(dark), Palette.Track.In(dark), dark);
        Reaches(3, "edge of a switch that is off", Palette.OffEdge.In(dark), Palette.Sheet.In(dark), dark);
    });

    // MARK: 6n and the palette, read from the sources

    static IEnumerable<(string File, string Text)> Sources()
    {
        var folder = typeof(Cases).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>().First(a => a.Key == "AppFolder").Value!;
        var files = Directory.GetFiles(folder, "*.cs").Select(f => (Path.GetFileName(f), File.ReadAllText(f))).ToList();
        Check(files.Count > 15, $"only {files.Count} source files in {folder}");
        return files;
    }

    /// <summary>A control gets its name where it is made (Named, Header) or through its variable (SetName, .Header).
    /// Ui.Button and Ui.Link name theirs.</summary>
    public static void EveryControlHasAName()
    {
        var found = 0;
        foreach (var (file, text) in Sources())
            foreach (Match made in Regex.Matches(text, @"(?:(\w+) = |return )?(?:new (?:Button|ToggleButton|TextBox|ComboBox|NumberBox|Slider|CheckBox|HyperlinkButton)\b|Ui\.(?:Surface|Toggle)\()"))
            {
                found++;
                var end = text.IndexOf(";\n", made.Index, StringComparison.Ordinal);
                var statement = text[made.Index..end];
                var name = made.Groups[1].Value;
                var good = statement.Contains(".Named(") || statement.Contains("Header = ")
                    || name.Length > 0 && Regex.IsMatch(text, $@"SetName\({name},|\b{name}\.Header = |\b{name}\.Named\(");
                // The two makers in Ui.cs: their callers are checked here.
                if (!good && file == "Ui.cs" && Regex.IsMatch(text[..made.Index], @"static (Toggle)?Button (Surface|Toggle)\([^\n]*\n    \{\n        var $")) continue;
                Check(good, $"{file}, line {text[..made.Index].Count(c => c == '\n') + 1}: a control with no name");
            }
        Check(found > 12, $"found only {found} controls");
    }

    public static void ColoursAreOnlyInThePalette()
    {
        foreach (var (file, text) in Sources().Where(s => s.File is not ("Palette.cs" or "Win32.cs")))
            Check(!Regex.IsMatch(text, @"0x[0-9A-Fa-f]{6}\b|""#[0-9A-Fa-f]{6}|\bColors\."), $"{file} has a colour of its own");
    }

    /// <summary>WinUI takes a colour in the resources of a control once and refuses a second one: only the makers set them.</summary>
    public static void OnlyTheMakersSetResourcesOfAControl()
    {
        foreach (var (file, text) in Sources())
            foreach (Match set in Regex.Matches(text, @"\w\.Resources\["))
            {
                var maker = Regex.Matches(text[..set.Index], @"^    (?:public )?static [^\n]*?(\w+)\(", RegexOptions.Multiline)[^1].Groups[1].Value;
                Check(file == "Ui.cs" && maker is "Paint" or "Toggle", $"{file}, {maker}: sets a resource of a control");
            }
    }

    /// <summary>The app asks the model. A call to the core from here has no test that runs it.</summary>
    public static void OnlyTheModelCallsTheCore()
    {
        foreach (var (file, text) in Sources()) Check(!text.Contains("HeronCoreLibrary"), $"{file} calls the core");
    }

    /// <summary>An error in work that goes straight into the queue is not in crash.log.</summary>
    public static void WorkForTheQueueGoesThroughLater()
    {
        foreach (var (file, text) in Sources())
            Check(Regex.Count(text, @"\bTryEnqueue\(|new DispatcherQueueSynchronizationContext") == (file == "Program.cs" ? 1 : 0), $"{file} uses the queue itself");
    }

    /// <summary>A child of the taskbar stops the taskbar when Heron hangs.</summary>
    public static void NoWindowIsPutIntoAnotherProgram()
    {
        foreach (var (file, text) in Sources()) Check(!Regex.IsMatch(text, @"\b(SetParent|AttachThreadInput)\(\w"), $"{file} joins a window to another program");
    }

    /// <summary>Heron has one version for the Mac and for Windows. A number written here would stay behind.</summary>
    public static void TheVersionComesFromTheChangelog()
    {
        var folder = typeof(Cases).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>().First(a => a.Key == "AppFolder").Value!;
        var version = Regex.Match(File.ReadAllText(Path.Combine(folder, "Heron.csproj")), "<Version>(.*)</Version>").Groups[1].Value;
        Check(version.Contains("Sources/HeronUI/Dialogs.swift"), $"the version is {version}");
    }

    // MARK: Path data

    static string Steps(string data) => string.Join(' ', SvgPath.Parse(data).Select(s => FormattableString.Invariant($"{s.Kind}{s.X:0.##},{s.Y:0.##}")));

    public static void PathDataReadsAsSvgSays()
    {
        Same("M1,2 L4,6 L4,0 L9,0 Z1,2", Steps("m1 2 3 4V0H9z"), "more places after a move are lines");
        Same("M1.5,0.5 L1,0.25", Steps("M1.5.5l-.5-.25"), "numbers with no space");
        Same("M0,0 C10,10 C20,20", Steps("M0 0A10 10 0 0110 10a10 10 0 0010 10"), "the flags of an arc with no space");
        // A quarter of a circle: its middle is on the circle.
        var c = SvgPath.Parse("M10 0A10 10 0 0 1 0 10")[1];
        static double Middle(double a, double b, double d, double e) => Math.Round((a + 3 * b + 3 * d + e) / 8, 2);
        Same((7.07, 7.07), (Middle(10, c.X1, c.X2, 0), Middle(0, c.Y1, c.Y2, 10)), "the middle of the arc");
        Same(3, SvgPath.Parse("M10 0A10 10 0 1 1 0 -10").Count(s => s.Kind == 'C'), "three quarters");
    }

    public static void EachProviderMarkFillsItsSquare()
    {
        foreach (var provider in Enum.GetValues<Provider>())
        {
            var steps = SvgPath.Parse(ProviderMarks.Data(provider)).Where(s => s.Kind != 'Z').ToList();
            Check(steps.All(s => s.X is >= -0.1 and <= 24.1 && s.Y is >= -0.1 and <= 24.1), $"{provider}: outside of 24 x 24");
            Check(steps.Max(s => s.X) > 21 && steps.Min(s => s.X) < 3 && steps.Max(s => s.Y) > 22 && steps.Min(s => s.Y) < 2, $"{provider}: too small");
        }
    }

    // MARK: The icon

    public static void GlyphFillsTheIconAtEachSize()
    {
        foreach (var size in new[] { 16, 20, 24, 32, 40, 48 })
        {
            var c = HeronShape.GlyphCoverage(size);
            Same(size * size, c.Length, "pixels");
            byte At(double x, double y) => c[(int)(y * size) * size + (int)(x * size)];
            Check(At(0.5, 0.53) == 255, $"{size}: the head is not solid");
            // The dial: full on the left, faint on the right, open at the bottom.
            Check(At(0.05, 0.5) > 150, $"{size}: no dial on the left: {At(0.05, 0.5)}");
            Check(At(0.95, 0.6) is > 40 and < 110, $"{size}: the empty part of the dial is not faint: {At(0.95, 0.6)}");
            Check(At(0.5, 0.97) == 0, $"{size}: the dial is closed at the bottom");
            Check(At(0.02, 0.02) == 0, $"{size}: the corner is not empty");
            // The first and the last row and column: nothing of the shape is cut, and no room is lost.
            Check(Enumerable.Range(0, size).Any(i => c[i * size] > 0) && Enumerable.Range(0, size).Any(i => c[i * size + size - 1] > 0), $"{size}: it does not fill the width");
        }
    }

    public static void PixelsAreBlueGreenRedAlphaNotPremultiplied()
    {
        var p = HeronShape.Pixels([0, 128, 255], 0x112233);
        Check(p.SequenceEqual(new byte[] { 0x33, 0x22, 0x11, 0, 0x33, 0x22, 0x11, 128, 0x33, 0x22, 0x11, 255 }), Convert.ToHexString(p));
    }

    // MARK: Secrets

    const int Limit = 2560;
    const string Prefix = "app.heron.ai.accounts/";

    /// <summary>As the Credential Manager: a value over the limit is refused. It can stop after some steps, like a PC that loses its power.</summary>
    sealed class Vault : IVault
    {
        public Dictionary<string, byte[]> Items { get; init; } = [];
        public int StepsLeft = int.MaxValue;
        public bool Refuses;
        public int Steps;
        void Step() { if (StepsLeft-- <= 0) throw new IOException("the power went off"); Steps++; }
        public byte[]? Read(string name) => Items.GetValueOrDefault(name);
        public bool Write(string name, byte[] secret)
        {
            if (Refuses && StepsLeft-- <= 0) return false;
            if (!Refuses) Step();
            if (secret.Length > Limit || name.Contains('*')) return false;
            Items[name] = secret;
            return true;
        }
        public void Delete(string name) { if (!Refuses) Step(); Items.Remove(name); }
        public IReadOnlyList<string> Names(string start) => [.. Items.Keys.Where(k => k.StartsWith(start, StringComparison.OrdinalIgnoreCase))];
    }

    static SecretParts Parts(Vault vault) => new(vault, Prefix, Limit);
    static string Text(int length, char c) => new(c, length);

    public static void SecretsOfEverySizeComeBack()
    {
        foreach (var size in new[] { 0, 1, Limit - 2, Limit - 1, Limit, Limit + 1, 2 * Limit, 2 * Limit + 1, 9000 })
        {
            var vault = new Vault();
            Check(Parts(vault).Save("a", Text(size, 'x')), $"{size}: not saved");
            Same(Text(size, 'x'), Parts(vault).Load("a"), $"{size}");
            Check(vault.Items.Keys.All(k => k.StartsWith(Prefix, StringComparison.Ordinal)), "a name without the prefix");
        }
        // A letter of three bytes on the border of two parts.
        var text = Text(Limit - 1, 'x') + "€€€";
        var other = new Vault();
        Parts(other).Save("a", text);
        Same(text, Parts(other).Load("a"), "a letter that is cut in two");
        Same(null, Parts(other).Load("b"), "an unknown account");
    }

    public static void AStopAtAnyStepLeavesOneWholeSecret()
    {
        foreach (var (before, after) in new[] { (9000, 8000), (9000, 10), (10, 9000), (10, 20) })
        {
            var stops = 0;
            for (var steps = 0; ; steps++)
            {
                var vault = new Vault();
                Parts(vault).Save("a", Text(before, 'o'));
                vault.StepsLeft = steps;
                var ended = true;
                try { Parts(vault).Save("a", Text(after, 'n')); } catch (IOException) { ended = false; stops++; }
                var got = Parts(vault).Load("a");
                Check(got == Text(before, 'o') || got == Text(after, 'n'), $"{before} to {after}, stopped after {steps}: {got?.Length.ToString() ?? "nothing"}");
                if (ended) { Same(Text(after, 'n'), got, "a full save"); break; }
                // The next save clears what the stop left.
                vault.StepsLeft = int.MaxValue;
                Parts(vault).Save("a", "z");
                Same(1, vault.Items.Count, $"{before} to {after}, stopped after {steps}: entries after the next save");
            }
            Check(stops > 0, "it never stopped");
        }
    }

    public static void ARefusedSaveKeepsTheOldSecret()
    {
        for (var writes = 0; writes < 4; writes++)
        {
            var vault = new Vault();
            Parts(vault).Save("a", Text(9000, 'o'));
            var items = vault.Items.Count;
            (vault.Refuses, vault.StepsLeft) = (true, writes);
            Check(!Parts(vault).Save("a", Text(8000, 'n')), "a refused save says it is saved");
            Same(Text(9000, 'o'), Parts(vault).Load("a"), $"after {writes} writes");
            Same(items, vault.Items.Count, $"entries after {writes} writes");
        }
    }

    public static void ABrokenSecretIsNoSecret()
    {
        var vault = new Vault();
        Parts(vault).Save("a", Text(9000, 'x'));
        var part = vault.Items.Keys.First(k => k.EndsWith("/1", StringComparison.Ordinal));
        vault.Items[part] = Encoding.UTF8.GetBytes(Text(Limit, 'y'));
        Same(null, Parts(vault).Load("a"), "a part of another secret");
        vault.Items.Remove(part);
        Same(null, Parts(vault).Load("a"), "a part that is gone");
    }

    public static void DeleteLeavesNothingAndTouchesNoOther()
    {
        var vault = new Vault();
        string[] ids = ["a", "a/b", "a*", "ab"];
        foreach (var id in ids) Check(Parts(vault).Save(id, id + Text(6000, 'x')), $"{id}: not saved");
        Parts(vault).Delete("a");
        Same(null, Parts(vault).Load("a"), "a");
        foreach (var id in ids[1..]) Same(id + Text(6000, 'x'), Parts(vault).Load(id), id);
        foreach (var id in ids) Parts(vault).Delete(id);
        Same(0, vault.Items.Count, "entries that stay");
    }

    // MARK: Shortcut, dates, chart

    public static void ShortcutsReadAndWrite()
    {
        foreach (var text in new[] { "Ctrl+Alt+H", "Win+Shift+F12", "Alt+Space", "Ctrl+0" })
        {
            var normal = text == "Win+Shift+F12" ? "Shift+Win+F12" : text;
            Same(normal, Shortcut.Parse(text)?.ToString(), text);
        }
        Same("Ctrl + Alt + H", Shortcut.Parse("ctrl+alt+h")?.Label, "label");
        Same((3u, 0x48), (Shortcut.Parse("Ctrl+Alt+H")!.Value.Modifiers, Shortcut.Parse("Ctrl+Alt+H")!.Value.Key), "the numbers of Windows");
        Same((12u, 0x7B), (Shortcut.Parse("Win+Shift+F12")!.Value.Modifiers, Shortcut.Parse("Win+Shift+F12")!.Value.Key), "the numbers of Windows");
        foreach (var bad in new[] { null, "", "H", "Shift+H", "Ctrl", "Ctrl+", "Ctrl+Alt", "Foo+H", "Ctrl+F13", "Ctrl+?" })
            Same(null, Shortcut.Parse(bad), $"\"{bad}\"");
    }

    public static void DateOrderComesFromThePattern()
    {
        foreach (var (pattern, first) in new[] { ("M/d/yyyy", false), ("dd/MM/yyyy", true), ("dd.MM.yyyy", true), ("yyyy-MM-dd", false), ("d 'de Mayo' M", true), ("'d' M/d", false), ("", false) })
            Same(first, DateOrder.DayFirst(pattern), pattern);
        foreach (var (pattern, twelve) in new[] { ("h:mm tt", true), ("hh:mm tt", true), ("HH:mm", false), ("H 'h' mm", false), ("", false) })
            Same(twelve, DateOrder.TwelveHour(pattern), pattern);
    }

    static List<ChartPoint> Points(params double?[] values) =>
        [.. values.Select((v, i) => new ChartPoint(DateTimeOffset.UnixEpoch.AddSeconds(i), v))];

    public static void ChartLinesBreakAtAGapAndKeepAPeak()
    {
        var lines = ChartMath.Lines(Points(0, 1, null, 0.5, double.NaN, 2), 100, 50, 1, 5);
        Same(3, lines.Count, "lines");
        Same((0.0, 45.0), lines[0][0], "zero is at the bottom, inside the inset");
        Same((20.0, 5.0), lines[0][1], "the top");
        Same(2, lines[1].Count, "one point alone still shows");
        Same((100.0, 5.0), lines[2][^1], "a value over the top stays inside");
        var peak = ChartMath.Lines(Points([.. Enumerable.Range(0, 1001).Select(i => (double?)(i == 503 ? 1 : 0))]), 100, 50, 1, 0);
        Check(peak[0].Count <= 101, $"{peak[0].Count} points for 100 pixels");
        Check(peak[0].Any(p => p.Y == 0), "the peak is lost");
        Same(0, ChartMath.Lines([], 100, 50, 1, 0).Count, "no points");
        Same(45.0, ChartMath.Lines(Points(1, 1), 100, 50, 0, 5)[0][0].Y, "a top of zero");
    }

    public static void TheMarkStandsOnTheReading()
    {
        var points = Points(0, 1, null, 0.5);
        var lines = ChartMath.Lines(points, 90, 50, 1, 5);
        foreach (var (point, drawn) in new[] { (points[0], lines[0][0]), (points[1], lines[0][1]), (points[3], lines[1][0]) })
            Same(drawn, (ChartMath.X(points, point.At, 90), ChartMath.Y(point.Value!.Value, 50, 1, 5)), "a dot and the line");
    }

    public static void TheReadoutCoversNoDotAndStaysInside()
    {
        Same((40.0, 40.0), ChartMath.Tip([(100, 90), (100, 120)], 400, 190, 120, 40), "above the highest");
        Same((40.0, 130.0), ChartMath.Tip([(100, 20), (100, 120)], 400, 190, 120, 40), "below the lowest");
        Same((40.0, 55.0), ChartMath.Tip([(100, 45)], 400, 190, 120, 40), "it fits above only when it touches the dot");
        Same((0.0, 40.0), ChartMath.Tip([(5, 90)], 400, 190, 120, 40), "at the left edge");
        Same((280.0, 40.0), ChartMath.Tip([(399, 90)], 400, 190, 120, 40), "at the right edge");
        // The low chart of a panel has no room above or below.
        Same((60.0, 6.0), ChartMath.Tip([(50, 26)], 300, 52, 120, 40), "beside it, right");
        Same((120.0, 6.0), ChartMath.Tip([(250, 26)], 300, 52, 120, 40), "beside it, left");
        Same((60.0, 0.0), ChartMath.Tip([(50, 26)], 300, 52, 120, 60), "higher than the chart");
    }

    public static void TheStampTellsTheTimeAndTheAge()
    {
        var now = new DateTimeOffset(2026, 12, 22, 20, 2, 28, TimeSpan.FromHours(1));
        foreach (var (seconds, twelve, text) in new[]
        {
            (0.4, false, "20:02:27 · now"), (51, false, "20:01:37 · 51 s ago"), (51, true, "8:01:37 PM · 51 s ago"), (59.8, false, "20:01 · 1 min ago"),
            (480, false, "19:54 · 8 min ago"), (3599, true, "7:02 PM · 1 h ago"), (3 * 3600, false, "17:02 · 3 h ago"), (-5, false, "20:02:33 · now"),
        }) Same(text, ChartMath.Stamp(now.AddSeconds(-seconds), now, twelve), $"{seconds} s");
    }

    public static void ProcessorsStandInFullRows()
    {
        foreach (var (count, row) in new[] { (0, 1), (4, 4), (12, 12), (16, 16), (20, 10), (24, 12), (31, 16) })
            Same(row, ChartMath.PerRow(count), $"{count}");
    }

    public static void AWaveGoesThroughItsValuesAndTheFaintOneStaysAboveIt()
    {
        double[] values = [0, 1, 0.2, 0.2, 0.2, 0.2, 0.2, 0.2, 0.9, 0.1];
        var (start, pieces) = ChartMath.Wave(values, 90, 32);
        Same((0.0, 30.0), start, "the start");
        Same(9, pieces.Count, "one piece between two values");
        Same((10.0, 10.0), pieces[0].End, "the highest value has room above it");
        Same((90.0, 28.0), pieces[^1].End, "the end is the right edge");
        var faint = ChartMath.Envelope(values);
        Same(values.Length, faint.Length, "as many");
        for (var i = 0; i < values.Length; i++) Check(faint[i] >= values[i] && faint[i] <= 1, $"{i}: {faint[i]} under {values[i]}");
        Same(0.32, Math.Round(faint[4], 2), "a little above the highest value near it");
        Same(2, ChartMath.Wave([0.5, 0.5], 10, 32).Pieces.Count + 1, "a level is a line");
    }

    public static void TheSearchFindsAPageByItsNameAndByWhatIsOnIt()
    {
        Section[] all = [Section.Cpu, Section.Memory, Section.Disk];
        string Found(string text) => string.Join("; ", PageSearch.Find(text, all).Select(m => m.Term is null ? m.Page.Name : $"{m.Page.Name}: {m.Term}"));
        Same("Processor", Found("processor").Split("; ")[0], "its name says enough");
        Same("Memory: Cached", Found(" CACHED "), "an option, in any case");
        Same("AI Accounts: Remove account", Found("remove acc"), "a setting");
        Same("", Found("battery health"), "this PC has no battery");
        Same("", Found("  "), "no text");
        Same("", Found("zebra"), "nothing");
        foreach (var page in (PageId[])[PageId.Home, PageId.Ai, .. PageId.Settings]) Check(PageSearch.Find(page.Name, all).Any(m => m.Page == page && m.Term is null), page.Name);
    }

    public static void RingsStandInFullRowsAndFillWithTheClock()
    {
        foreach (var (count, row) in new[] { (1, 1), (4, 4), (8, 8), (12, 6), (14, 7), (16, 8), (24, 8), (0, 1) })
            Same(row, ChartMath.RingsPerRow(count), $"{count}");
        static (double, double, bool) At(double fraction) { var (x, y, large) = ChartMath.Arc(fraction, 13, 10); return (Math.Round(x, 1), Math.Round(y, 1), large); }
        Same((23.0, 13.0, false), At(0.25), "a quarter ends on the right");
        Same((13.0, 23.0, false), At(0.5), "half ends at the foot");
        Same((3.0, 13.0, true), At(0.75), "three quarters end on the left");
        Check(ChartMath.Arc(1, 13, 10) is { Large: true, X: < 12.999 }, "a full ring is empty");
    }

    public static void ThePointerReadsTheNearestPoint()
    {
        var points = Points(1, 2, null, 4);
        Same(1.0, ChartMath.Nearest(points, 0)?.Value, "left");
        Same(2.0, ChartMath.Nearest(points, 0.3)?.Value, "near the second");
        Same(null, ChartMath.Nearest(points, 0.66), "in a gap");
        Same(4.0, ChartMath.Nearest(points, 2)?.Value, "past the end");
        Same(null, ChartMath.Nearest([], 0.5), "no points");
    }
}
