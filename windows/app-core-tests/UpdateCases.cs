namespace Heron.Core.Tests;

static partial class Cases
{
    static readonly byte[] NewHeron = World.Zip(("Heron/Heron.exe", "new"), ("Heron/Assets/a.txt", "new a"));
    static bool Done(this HeronModel m) => m.Update.Step is not (UpdateStep.Checking or UpdateStep.Downloading or UpdateStep.Preparing);

    /// <summary>A Heron 1.0.0 that is a release, in a folder of its own.</summary>
    static World Installed()
    {
        var w = new World();
        w.App = Path.Combine(w.Folder, "app");
        Directory.CreateDirectory(w.App);
        File.WriteAllText(Path.Combine(w.App, "Heron.exe"), "old");
        return w;
    }

    static void CheckNow(this World w)
    {
        w.Model.CheckForUpdates();
        UiLoop.Until(w.Model.Done, "the end of the check");
    }

    static void Download(this World w)
    {
        w.CheckNow();
        w.Model.NextUpdateStep();
        // The download first waits for the end of the check.
        UiLoop.Until(() => w.Model.Update.Step is UpdateStep.Ready or UpdateStep.Failed, "the end of the download");
    }

    public static void Update_SaysWhereItStands()
    {
        using var w = Installed();
        Check.Equal("Not checked yet.", w.Model.Update.Line);
        var answer = new TaskCompletionSource<HttpResponseMessage>();
        w.Http.Answer = _ => answer.Task;
        w.Model.CheckForUpdates();
        Check.Equal(("Checking for updates…", "Checking…"), (w.Model.Update.Line, w.Model.Update.Button));
        answer.SetResult(FakeHttp.Json("[]"));
        UiLoop.Until(w.Model.Done, "the end of the check");
        Check.Equal(("Up to date. Checked just now.", "Check Now"), (w.Model.Update.Line, w.Model.Update.Button));
        w.Time.Advance(TimeSpan.FromMinutes(5));
        Check.Equal("Up to date. Checked today at 14:26.", w.Model.Update.Line);
        w.Time.Advance(TimeSpan.FromDays(1));
        Check.Equal("Up to date. Checked yesterday at 14:26.", w.Model.Update.Line);
        w.Time.Advance(TimeSpan.FromDays(2));
        Check.Equal("Up to date. Checked on Tuesday at 14:26.", w.Model.Update.Line);
        // The request names Heron, and nothing of the user or the PC.
        var sent = w.Http.Requests.Single();
        Check.Equal("User-Agent=Heron", string.Join(",", sent.Headers.Select(h => $"{h.Key}={h.Value}")));
    }

    public static void Update_TakesTheNewestReleaseForWindows()
    {
        using var w = Installed();
        w.GitHubHas([], World.Release("v9.0.0", NewHeron), World.Release("windows-v1.2.0", NewHeron), World.Release("windows-v1.10.0", NewHeron),
            World.Release("windows-v3.0.0", NewHeron, draft: true), World.Release("windows-v3.1.0", NewHeron, beta: true), World.Release("windows-vnext", NewHeron),
            World.Release("windows-v4.0.0", NewHeron, digest: ""), World.Release("windows-v5.0.0", NewHeron, address: "https://example.com/Heron-Windows.zip"));
        w.CheckNow();
        Check.Equal((UpdateStep.Available, "1.10.0", "Install Update", true), (w.Model.Update.Step, w.Model.Update.Version, w.Model.Update.Button, w.Model.Update.Waiting));
        Check.Equal("https://github.com/botjaeger/heron/releases/tag/windows-v1.10.0", w.Model.Update.Notes.ToString());
    }

    public static void Update_AnOldReleaseIsNone()
    {
        using var w = Installed();
        w.GitHubHas([], World.Release("windows-v1.0.0", NewHeron), World.Release("windows-v0.9.0", NewHeron));
        w.CheckNow();
        Check.Equal((UpdateStep.Idle, false), (w.Model.Update.Step, w.Model.Update.Waiting));
    }

    public static void Update_DownloadsAndUnpacks()
    {
        using var w = Installed();
        w.GitHubHas(NewHeron, World.Release("windows-v1.1.0", NewHeron));
        w.Download();
        Check.Equal("Heron 1.1.0 is ready · installs when you quit Heron", w.Model.Update.Line);
        Check.Equal("new", File.ReadAllText(Path.Combine(w.Model.ReadyUpdate!, "Heron.exe")));
        Check.Equal("old", File.ReadAllText(Path.Combine(w.App!, "Heron.exe")), "the Heron that runs");
        // The PC goes off with Heron open: the next start finds it, one time.
        Check.Equal(w.Model.ReadyUpdate, UpdateInstaller.Waiting(Path.Combine(w.Folder, "data"), "1.0.0"));
        Check.Equal(null, UpdateInstaller.Waiting(Path.Combine(w.Folder, "data"), "1.0.0"), "the second time");
    }

    public static void Update_AWaitingOneThatIsNotNewerIsLeft()
    {
        using var w = Installed();
        w.GitHubHas(NewHeron, World.Release("windows-v1.1.0", NewHeron));
        w.Download();
        Check.Equal(null, UpdateInstaller.Waiting(Path.Combine(w.Folder, "data"), "1.1.0"));
    }

    public static void Update_AnotherFileIsRefused()
    {
        // As long as the real one, and a good zip: only the checksum tells.
        var other = World.Zip(("Heron/Heron.exe", "bad"), ("Heron/Assets/a.txt", "bad a"));
        Check.Equal(NewHeron.Length, other.Length);
        foreach (var (file, what) in new[] { (other, "another zip"), (NewHeron[..^1], "a part"), ((byte[])[.. NewHeron, 0], "one byte more") })
        {
            using var w = Installed();
            w.GitHubHas(file, World.Release("windows-v1.1.0", NewHeron));
            w.Download();
            Check.Equal((UpdateStep.Failed, "The download is not the file that was released. Nothing was installed.", "Try Again"), (w.Model.Update.Step, w.Model.Update.Line, w.Model.Update.Button), what);
            Check.Equal(null, w.Model.ReadyUpdate, what);
        }
    }

    public static void Update_AZipThatLeavesItsFolderIsRefused()
    {
        var zip = World.Zip(("Heron/Heron.exe", "new"), ("../../../escaped.txt", "x"));
        using var w = Installed();
        w.GitHubHas(zip, World.Release("windows-v1.1.0", zip));
        w.Download();
        Check.Equal(UpdateStep.Failed, w.Model.Update.Step);
        Check.Equal(0, Directory.GetFiles(w.Folder, "escaped.txt", SearchOption.AllDirectories).Length);
    }

    public static void Update_AnotherServerIsNotAsked()
    {
        foreach (var place in new[] { "https://example.com/file", "http://github.com/file", "https://evilgithubusercontent.com/file" })
        {
            using var w = Installed();
            w.GitHubHas(NewHeron, World.Release("windows-v1.1.0", NewHeron));
            var before = w.Http.Answer;
            w.Http.Answer = r => r.Url.StartsWith("https://github.com/") ? Task.FromResult(FakeHttp.Json("", 302, ("Location", place))) : before(r);
            w.Download();
            Check.Equal(UpdateStep.Failed, w.Model.Update.Step, place);
            Check.True(w.Http.Requests.All(r => r.Url != place), $"asked {place}");
        }
    }

    public static void Update_ChecksOnceADay()
    {
        using var w = Installed();
        w.GitHubHas([]);
        int Count() => w.Http.Count("/releases");
        w.Model.Start();
        UiLoop.Until(() => w.Model.Update.Line.StartsWith("Up to date"), "the first check");
        void Pass(double hours) { w.Time.Advance(TimeSpan.FromHours(hours)); UiLoop.Settle(); }
        Pass(23);
        Check.Equal(1, Count(), "in a day");
        Pass(1.5);
        Check.Equal(2, Count(), "after a day");
        w.Model.Settings = w.Model.Settings with { UpdateChecks = false };
        Pass(25);
        Check.Equal(2, Count(), "with the checks off");
    }

    public static void Update_ACheckThatFailsIsToldOnlyWhenAsked()
    {
        using var w = Installed();
        w.Http.Answer = _ => Task.FromResult(FakeHttp.Json("{}", 503));
        w.Model.Start();
        UiLoop.Until(() => w.Http.Count("/releases") == 1, "the check");
        UiLoop.Settle();
        Check.Equal("Not checked yet.", w.Model.Update.Line);
        w.CheckNow();
        Check.Equal(("Couldn’t check for updates: GitHub gave no answer.", "Check Now"), (w.Model.Update.Line, w.Model.Update.Button));
    }

    public static void Update_InstallsByItselfOnlyWhenTheUserSaidSo()
    {
        using var w = Installed();
        w.GitHubHas(NewHeron, World.Release("windows-v1.1.0", NewHeron));
        w.Model.Start();
        UiLoop.Until(() => w.Model.Update.Step == UpdateStep.Available, "the check");
        UiLoop.Settle();
        Check.Equal((UpdateStep.Available, true), (w.Model.Update.Step, w.Model.Update.Waiting));
        w.Model.Settings = w.Model.Settings with { UpdateInstalls = true };
        UiLoop.Until(() => w.Model.Update.Step == UpdateStep.Ready, "the download");
        Check.Equal(false, w.Model.Update.Waiting, "it needs nothing from the user");
    }

    public static async Task Update_AFailedInstallIsToldAndDoesNotComeBackByItself()
    {
        using var w = Installed();
        w.GitHubHas(NewHeron, World.Release("windows-v1.1.0", NewHeron));
        w.Model.Settings = w.Model.Settings with { UpdateInstalls = true };
        Directory.CreateDirectory(w.Data("Update"));
        File.WriteAllText(w.Data("Update/failed"), "");
        await w.Restart();
        Check.Equal("The update could not be installed. Heron is as it was before.", w.Model.Update.Line);
        w.Model.Start();
        UiLoop.Until(() => w.Model.Update.Step == UpdateStep.Available, "the check");
        UiLoop.Settle();
        Check.Equal((UpdateStep.Available, true), (w.Model.Update.Step, w.Model.Update.Waiting));
    }

    public static void Update_ABuildThatIsNoReleaseAsksNobody()
    {
        using var w = new World();
        w.Model.Start();
        w.Model.CheckForUpdates();
        UiLoop.Settle();
        Check.Equal((UpdateStep.Off, 0), (w.Model.Update.Step, w.Http.Count("/releases")));
    }

    public static async Task Update_TheLastCheckIsKept()
    {
        using var w = Installed();
        w.GitHubHas([]);
        w.CheckNow();
        w.Time.Advance(TimeSpan.FromHours(1));
        await w.Restart();
        Check.Equal("Up to date. Checked today at 14:26.", w.Model.Update.Line);
    }

    /// <summary>A new Heron where Update puts it, and an old one with a file of the user in its folder.</summary>
    static (string From, string To) Folders(World w)
    {
        string from = w.Data("Update/new/Heron"), to = w.App!;
        Directory.CreateDirectory(Path.Combine(from, "Assets"));
        Directory.CreateDirectory(Path.Combine(to, "Assets"));
        foreach (var name in new[] { "Heron.exe", "a.dll", "b.txt", "Assets/new.txt", "z.dll" }) File.WriteAllText(Path.Combine(from, name), "new");
        foreach (var name in new[] { "Heron.exe", "a.dll", "z.dll", "mine.txt" }) File.WriteAllText(Path.Combine(to, name), "old");
        return (from, to);
    }

    static string Texts(string folder) => string.Join(" ", Directory.GetFiles(folder, "*", SearchOption.AllDirectories)
        .OrderBy(f => f, StringComparer.Ordinal).Select(f => $"{Path.GetFileName(f)}={File.ReadAllText(f)}"));

    public static void Install_ReplacesTheFilesAndLeavesTheOthers()
    {
        using var w = Installed();
        var (from, to) = Folders(w);
        Check.True(UpdateInstaller.Replace(from, to, TimeSpan.Zero), "installed");
        Check.Equal("new.txt=new Heron.exe=new a.dll=new b.txt=new mine.txt=old z.dll=new", Texts(to));
        Check.True(!File.Exists(w.Data("Update/failed")), "no mark");
    }

    public static void Install_PutsEveryFileBackWhenOneIsInUse()
    {
        using var w = Installed();
        var (from, to) = Folders(w);
        var last = Path.Combine(to, "z.dll");
        // Only Windows keeps an open file in its place. On a Mac a folder with the name of the file stops the copy.
        if (!OperatingSystem.IsWindows()) { File.Delete(last); Directory.CreateDirectory(last); }
        using (OperatingSystem.IsWindows() ? new FileStream(last, FileMode.Open, FileAccess.Read, FileShare.Read) : null)
            Check.True(!UpdateInstaller.Replace(from, to, TimeSpan.Zero), "not installed");
        Check.Equal("Heron.exe=old a.dll=old mine.txt=old" + (OperatingSystem.IsWindows() ? " z.dll=old" : ""), Texts(to));
        Check.True(File.Exists(w.Data("Update/failed")), "the mark for the next start");
    }

    public static void Install_WaitsForAFileThatIsInUseForAMoment()
    {
        using var w = Installed();
        var (from, to) = Folders(w);
        var held = new FileStream(Path.Combine(to, "a.dll"), FileMode.Open, FileAccess.Read, FileShare.Read);
        var free = Task.Run(async () => { await Task.Delay(300); held.Dispose(); });
        Check.True(UpdateInstaller.Replace(from, to, TimeSpan.FromSeconds(10)), "installed");
        Check.Equal("new.txt=new Heron.exe=new a.dll=new b.txt=new mine.txt=old z.dll=new", Texts(to));
        free.Wait();
    }

    public static void Install_RefusesAFolderWithNoHeron()
    {
        using var w = Installed();
        var (from, _) = Folders(w);
        var other = Path.Combine(w.Folder, "claude");
        Check.True(!UpdateInstaller.Install(from, [UpdateInstaller.Argument, "0", other, "quit"]), "refused");
        Check.Equal("", Texts(other));
    }
}
