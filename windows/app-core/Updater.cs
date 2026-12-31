using System.Diagnostics;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Heron.Core;

/// <summary>Off is a build that is not a release: it never makes itself a release.</summary>
public enum UpdateStep { Off, Idle, Checking, Available, Downloading, Preparing, Ready, Failed }

/// <summary>Where an update stands. Every surface reads this one.</summary>
/// <param name="Line">"Up to date. Checked today at 14:26."</param>
/// <param name="Version">The newer version, when there is one.</param>
/// <param name="Button">The main button; it does what <see cref="IHeronModel.NextUpdateStep"/> does, or is off while Heron works.</param>
/// <param name="Waiting">It waits for the user: false for one that installs by itself.</param>
/// <param name="Notes">The page with what is new in Version, or in this Heron.</param>
public sealed record UpdateState(UpdateStep Step, string Line, string Button, Uri Notes, string? Version = null, double? Progress = null, bool Waiting = false);

/// <summary>A release of Heron for Windows that is newer than this one.</summary>
internal sealed record UpdateOffer(Version Version, Uri Download, long Size, string Sha256);

/// <summary>
/// Finds, downloads and unpacks a newer Heron. The releases of the Mac are in the same list: a Windows one has the tag
/// "windows-v1.8.0". Heron sends nothing but the request. GitHub gives the SHA-256 of each file with the list, and a
/// download that does not match is thrown away. The zip has no signature of its own, so an update is as safe as
/// GitHub and the account that publishes there, the same as a download by hand.
/// </summary>
internal sealed class Updater : IDisposable
{
    public static readonly Uri Releases = new("https://api.github.com/repos/botjaeger/heron/releases?per_page=30");
    public const string Page = "https://github.com/botjaeger/heron/releases/tag/windows-v";
    private const string Tag = "windows-v", File = "Heron-Windows.zip";
    private static readonly TimeSpan Day = TimeSpan.FromHours(24), Hour = TimeSpan.FromHours(1), Stall = TimeSpan.FromSeconds(60);

    private readonly HttpClient _client;
    private readonly TimeProvider _time;
    private readonly string _state, _folder;
    private readonly string? _app;
    private readonly Version _version;
    private readonly Action _changed;
    private readonly CancellationTokenSource _end = new();
    private readonly Task _cleaned;
    private UpdateOffer? _offer;
    private DateTimeOffset? _checked, _tried;
    private bool _foundNothing, _busy, _known, _asked;
    private Task _check = Task.CompletedTask;

    public UpdateStep Step { get; private set; }
    public string? Problem { get; private set; }
    public double? Progress { get; private set; }
    public string? Newer => _offer?.Version.ToString();
    public long Size => _offer?.Size ?? 0;
    /// <summary>The last install failed. The same thing by itself, again and again, helps nobody: the user has to ask.</summary>
    public bool InstallFailed { get; }
    public DateTimeOffset? Checked => _checked;
    public bool FoundNothing => _foundNothing;
    /// <summary>The folder with the new Heron, when it can take the place of this one.</summary>
    public string? Staged { get; private set; }

    /// <param name="app">The folder of this Heron; null when this build does not update itself.</param>
    public Updater(HttpMessageHandler http, TimeProvider time, string dataFolder, string? app, string version, Action changed)
    {
        _client = new(http, disposeHandler: false) { Timeout = Timeout.InfiniteTimeSpan };
        (_time, _app, _version, _changed) = (time, app, Parse(version) ?? new(0, 0, 0), changed);
        (_state, _folder) = (Path.Combine(dataFolder, "updates.json"), Path.Combine(dataFolder, "Update"));
        Step = app is null ? UpdateStep.Off : UpdateStep.Idle;
        if (app is null) { _cleaned = Task.CompletedTask; return; }
        if (AtomicFile.Read(_state) is { } bytes)
        {
            try
            {
                var kept = JsonNode.Parse(bytes) as JsonObject;
                // A time that is still to come: the clock of the PC was wrong then.
                if (kept?["checked"]?.GetValue<long>() is { } at && at <= time.GetUtcNow().ToUnixTimeSeconds() && at > 0) _checked = DateTimeOffset.FromUnixTimeSeconds(at);
                _known = kept?["newest"]?.GetValue<string>() is { } newest && Parse(newest) is { } v && v > _version;
                _foundNothing = _checked is not null && !_known;
            }
            catch (Exception e) when (e is JsonException or InvalidOperationException or FormatException) { }
        }
        InstallFailed = System.IO.File.Exists(UpdateInstaller.FailedMark(_folder));
        if (InstallFailed) Fail("The update could not be installed. Heron is as it was before.");
        _cleaned = Task.Run(() => Clean(_folder));
    }

    private static Version? Parse(string text) => Version.TryParse(text, out var v) && v.Build >= 0 ? v : null;

    /// <summary>The program that put this Heron in place can still be on its way out, with its files in use.</summary>
    private static void Clean(string folder)
    {
        for (var i = 0; i < 20 && Directory.Exists(folder); i++)
        {
            try { Directory.Delete(folder, recursive: true); return; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Thread.Sleep(500); }
        }
    }

    private void Set(UpdateStep step) { Step = step; _changed(); }
    private void Fail(string problem) { Problem = problem; Progress = null; Step = UpdateStep.Failed; }

    // MARK: Check

    /// <summary>Once a day. With no answer it tries again after an hour.</summary>
    public Task CheckIfDue()
    {
        var now = _time.GetUtcNow();
        var due = _checked is not { } at || now - at >= Day || now < at || _known && _offer is null;
        var again = _tried is not { } tried || now - tried >= Hour || now < tried;
        return due && again && Step is (UpdateStep.Idle or UpdateStep.Failed or UpdateStep.Available) ? Check(asked: false) : Task.CompletedTask;
    }

    /// <param name="asked">The user asked: then a check that fails is told.</param>
    public Task Check(bool asked)
    {
        if (_app is null || Step is UpdateStep.Downloading or UpdateStep.Preparing or UpdateStep.Ready) return Task.CompletedTask;
        if (asked && !_asked) { _asked = true; _before = (Step, Problem); Set(UpdateStep.Checking); }
        return _check.IsCompleted ? _check = CheckNow() : _check;
    }

    private (UpdateStep Step, string? Problem) _before;

    private async Task CheckNow()
    {
        _tried = _time.GetUtcNow();
        try
        {
            var offer = await Newest();
            (_offer, _checked, _known, _foundNothing) = (offer, _time.GetUtcNow(), offer is not null, offer is null);
            Problem = null;
            AtomicFile.Write(_state, JsonSerializer.SerializeToUtf8Bytes(new { @checked = _checked.Value.ToUnixTimeSeconds(), newest = (offer?.Version ?? _version).ToString() }));
            Step = offer is null ? UpdateStep.Idle : UpdateStep.Available;
        }
        catch (Exception e) when (Expected(e))
        {
            if (_end.IsCancellationRequested) return;
            if (_asked)
            {
                (Step, Problem) = _before;
                // A version that was found before is still there.
                if (_offer is null) Fail("Couldn’t check for updates: GitHub gave no answer.");
            }
        }
        finally { _asked = false; }
        if (!_end.IsCancellationRequested) _changed();
    }

    private static bool Expected(Exception e) => e is HttpRequestException or IOException or UnauthorizedAccessException or OperationCanceledException or JsonException
        or InvalidDataException or InvalidOperationException or FormatException;

    private async Task<UpdateOffer?> Newest()
    {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(_end.Token);
        using var late = new CancellationTokenSource(TimeSpan.FromSeconds(20), _time);
        using var both = CancellationTokenSource.CreateLinkedTokenSource(limit.Token, late.Token);
        using var answer = await _client.SendAsync(Request(Releases), both.Token);
        answer.EnsureSuccessStatusCode();
        return Find(JsonNode.Parse(await answer.Content.ReadAsByteArrayAsync(both.Token)) as JsonArray ?? throw new JsonException(), _version);
    }

    /// <summary>GitHub wants a name in each request. It says nothing of this PC or its user.</summary>
    private static HttpRequestMessage Request(Uri address)
    {
        var request = new HttpRequestMessage(HttpMethod.Get, address);
        request.Headers.TryAddWithoutValidation("User-Agent", "Heron");
        return request;
    }

    /// <summary>The newest release for Windows after this version. One with no checksum, or with a file from another place, is none.</summary>
    internal static UpdateOffer? Find(JsonArray releases, Version now)
    {
        UpdateOffer? best = null;
        foreach (var release in releases)
        {
            if (release?["tag_name"]?.GetValue<string>() is not { } tag || !tag.StartsWith(Tag, StringComparison.Ordinal) || Parse(tag[Tag.Length..]) is not { } version) continue;
            if (release["draft"]?.GetValue<bool>() == true || release["prerelease"]?.GetValue<bool>() == true || version <= (best?.Version ?? now)) continue;
            foreach (var asset in release["assets"] as JsonArray ?? [])
            {
                if (asset?["name"]?.GetValue<string>() != File || asset["digest"]?.GetValue<string>() is not { } digest || !digest.StartsWith("sha256:", StringComparison.Ordinal)) continue;
                var address = $"https://github.com/botjaeger/heron/releases/download/{tag}/{File}";
                if (asset["browser_download_url"]?.GetValue<string>() == address && digest.Length == 71 && asset["size"]?.GetValue<long>() is > 0 and < 1L << 30 and var size)
                    best = new(version, new(address), size, digest[7..]);
            }
        }
        return best;
    }

    // MARK: Download

    /// <summary>Downloads the newer version and unpacks it beside the settings. The Heron that runs is not touched.</summary>
    public async Task Download()
    {
        if (_app is null || _busy) return;
        await _check;
        if (_busy || _end.IsCancellationRequested || _offer is not { } offer || Step is not (UpdateStep.Available or UpdateStep.Failed)) return;
        if (!UpdateInstaller.CanWrite(_app))
        {
            Fail("Heron cannot change its own folder. Download the new version from the website, or move the folder Heron to a place of your own.");
            _changed();
            return;
        }
        _busy = true;
        (Problem, Progress) = (null, 0);
        Set(UpdateStep.Downloading);
        try
        {
            await _cleaned;
            var zip = Path.Combine(_folder, File);
            Directory.CreateDirectory(_folder);
            await Fetch(offer, zip);
            Progress = null;
            Set(UpdateStep.Preparing);
            Staged = await Task.Run(() => Unpack(zip, Path.Combine(_folder, "new"), offer.Version), _end.Token);
            UpdateInstaller.MarkReady(_folder, offer.Version.ToString());
            Step = UpdateStep.Ready;
        }
        catch (Exception e) when (Expected(e))
        {
            if (_end.IsCancellationRequested) return;
            Fail(e switch
            {
                InvalidDataException => "The download is not the file that was released. Nothing was installed.",
                IOException or UnauthorizedAccessException => "Couldn’t save the update. Is there 400 MB of free space?",
                _ => "Couldn’t download the update: the connection stopped.",
            });
        }
        finally { _busy = false; }
        if (!_end.IsCancellationRequested) _changed();
    }

    private async Task Fetch(UpdateOffer offer, string path)
    {
        using var stall = new CancellationTokenSource(Stall, _time);
        using var both = CancellationTokenSource.CreateLinkedTokenSource(_end.Token, stall.Token);
        using var answer = await Follow(offer.Download, both.Token);
        await using var from = await answer.Content.ReadAsStreamAsync(both.Token);
        await using var to = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.None);
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        var buffer = new byte[128 * 1024];
        long got = 0;
        int count;
        while (true)
        {
            // An error of the network is not one of the disk.
            try { count = await from.ReadAsync(buffer, both.Token); }
            catch (IOException e) { throw new HttpRequestException(null, e); }
            if (count == 0) break;
            stall.CancelAfter(Stall);
            got += count;
            if (got > offer.Size) throw new InvalidDataException();
            hash.AppendData(buffer, 0, count);
            await to.WriteAsync(buffer.AsMemory(0, count), both.Token);
            var share = Math.Floor(100.0 * got / offer.Size) / 100;
            if (share > Progress) { Progress = share; _changed(); }
        }
        if (got != offer.Size || !Convert.ToHexString(hash.GetHashAndReset()).Equals(offer.Sha256, StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException();
    }

    /// <summary>GitHub sends a download on to its file servers. Any other place is refused.</summary>
    private async Task<HttpResponseMessage> Follow(Uri address, CancellationToken stop)
    {
        for (var i = 0; i < 4; i++)
        {
            var answer = await _client.SendAsync(Request(address), HttpCompletionOption.ResponseHeadersRead, stop);
            if ((int)answer.StatusCode is < 300 or > 399) { try { return answer.EnsureSuccessStatusCode(); } catch { answer.Dispose(); throw; } }
            var next = answer.Headers.Location;
            answer.Dispose();
            if (next is null) break;
            address = new(address, next);
            if (address.Scheme != "https" || address.Host != "github.com" && !address.Host.EndsWith(".githubusercontent.com", StringComparison.Ordinal)) break;
        }
        throw new HttpRequestException();
    }

    /// <summary>A path that leaves the folder makes ZipFile stop.</summary>
    private static string Unpack(string zip, string folder, Version version)
    {
        if (Directory.Exists(folder)) Directory.Delete(folder, recursive: true);
        ZipFile.ExtractToDirectory(zip, folder);
        System.IO.File.Delete(zip);
        var app = Path.Combine(folder, "Heron");
        var program = Path.Combine(app, UpdateInstaller.Program);
        if (!System.IO.File.Exists(program)) throw new InvalidDataException();
        // A release with the wrong tag would install itself again and again.
        if (FileVersionInfo.GetVersionInfo(program).ProductVersion is { Length: > 0 } inside && inside != version.ToString()) throw new InvalidDataException();
        return app;
    }

    public void Dispose()
    {
        _end.Cancel();
        _client.Dispose();
    }
}

/// <summary>Puts the files of a new Heron in the place of the old ones. The new Heron does it, from the folder it was unpacked to,
/// after the old one ended: a program cannot change its own files while it runs.</summary>
public static class UpdateInstaller
{
    public const string Argument = "--install-update", Program = "Heron.exe";

    /// <summary>Left when an install failed; the old Heron tells it.</summary>
    internal static string FailedMark(string updateFolder) => Path.Combine(updateFolder, "failed");

    // MARK: Ready

    private static string ReadyMark(string updateFolder) => Path.Combine(updateFolder, "ready");

    internal static void MarkReady(string updateFolder, string version) => File.WriteAllText(ReadyMark(updateFolder), version);

    /// <summary>The folder with a newer Heron that waits since the last run, or null: the PC was turned off with Heron open.
    /// It is told one time only, so an install that fails does not come back at each start.</summary>
    public static string? Waiting(string dataFolder, string version)
    {
        var folder = Path.Combine(dataFolder, "Update");
        try
        {
            var mark = ReadyMark(folder);
            if (!File.Exists(mark)) return null;
            var ready = File.ReadAllText(mark);
            File.Delete(mark);
            var app = Path.Combine(folder, "new", "Heron");
            return Version.TryParse(ready, out var next) && Version.TryParse(version, out var now) && next > now && File.Exists(Path.Combine(app, Program)) ? app : null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }

    // MARK: Install

    /// <summary>Starts the new Heron, which waits for the end of this one and then takes its place. False when it did not start.</summary>
    /// <param name="open">The arguments of the Heron to open after it; null opens none.</param>
    public static bool Begin(string from, string to, string[]? open)
    {
        // Not the folder of the new files: a folder that a program works in cannot be removed.
        var start = new ProcessStartInfo(Path.Combine(from, Program)) { UseShellExecute = false, WorkingDirectory = to };
        foreach (var argument in (string[])[Argument, Environment.ProcessId.ToString(), to, open is null ? "quit" : "open", .. open ?? []]) start.ArgumentList.Add(argument);
        try
        {
            // This start is the one that counts: the next one must not do it again.
            File.Delete(ReadyMark(Path.GetFullPath(Path.Combine(from, "..", ".."))));
            Process.Start(start)?.Dispose();
            return true;
        }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or IOException or UnauthorizedAccessException) { return false; }
    }

    /// <summary>The other side of <see cref="Begin"/>, in the new Heron.</summary>
    public static bool Install(string from, string[] args)
    {
        if (args.Length < 4 || args[0] != Argument || !int.TryParse(args[1], out var old) || !File.Exists(Path.Combine(args[2], Program))) return false;
        try
        {
            using var running = Process.GetProcessById(old);
            running.WaitForExit(TimeSpan.FromSeconds(30));
        }
        // It has ended already.
        catch (Exception e) when (e is ArgumentException or InvalidOperationException or System.ComponentModel.Win32Exception) { }
        var done = Replace(from, args[2], TimeSpan.FromSeconds(30));
        if (args[3] == "open")
        {
            var start = new ProcessStartInfo(Path.Combine(args[2], Program)) { UseShellExecute = false, WorkingDirectory = args[2] };
            foreach (var argument in args[4..]) start.ArgumentList.Add(argument);
            try { Process.Start(start)?.Dispose(); } catch (System.ComponentModel.Win32Exception) { }
        }
        return done;
    }

    public static bool CanWrite(string folder)
    {
        var probe = Path.Combine(folder, $".heron-{Guid.NewGuid():N}");
        try { using (new FileStream(probe, FileMode.CreateNew, FileAccess.Write, FileShare.None, 1, FileOptions.DeleteOnClose)) return true; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }

    /// <summary>
    /// Replaces the files that the new Heron has, and leaves each other file in the folder alone: the user can have put one there.
    /// When one file cannot be replaced, all of them go back, and the result is false.
    /// </summary>
    /// <param name="from">The folder of the new Heron, "…/Update/new/Heron".</param>
    internal static bool Replace(string from, string to, TimeSpan patience)
    {
        var update = Path.GetFullPath(Path.Combine(from, "..", ".."));
        var backup = Path.Combine(update, "old");
        List<string> moved = [], added = [];
        var end = Stopwatch.StartNew();
        // A virus scanner, or the last moments of the old Heron, can hold a file for a while.
        void Patiently(Action act)
        {
            while (true)
            {
                try { act(); return; }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException && end.Elapsed < patience) { Thread.Sleep(100); }
            }
        }
        try
        {
            foreach (var file in Directory.EnumerateFiles(from, "*", SearchOption.AllDirectories))
            {
                var name = Path.GetRelativePath(from, file);
                string old = Path.Combine(to, name), kept = Path.Combine(backup, name);
                Directory.CreateDirectory(Path.GetDirectoryName(old)!);
                if (File.Exists(old))
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(kept)!);
                    Patiently(() => File.Move(old, kept, overwrite: true));
                    moved.Add(name);
                }
                else added.Add(name);
                Patiently(() => File.Copy(file, old, overwrite: true));
            }
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            end.Restart();
            foreach (var name in added) try { File.Delete(Path.Combine(to, name)); } catch (Exception x) when (x is IOException or UnauthorizedAccessException) { }
            foreach (var name in moved) try { Patiently(() => File.Move(Path.Combine(backup, name), Path.Combine(to, name), overwrite: true)); } catch (Exception x) when (x is IOException or UnauthorizedAccessException) { }
            try { File.WriteAllText(FailedMark(update), ""); } catch (Exception x) when (x is IOException or UnauthorizedAccessException) { }
            return false;
        }
    }
}
