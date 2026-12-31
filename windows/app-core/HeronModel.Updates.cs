namespace Heron.Core;

public sealed partial class HeronModel
{
    private readonly Updater _updater;

    /// <summary>"4.5 MB": a million bytes, as on the Mac.</summary>
    private static string Megabytes(double bytes) => (bytes / 1e6).ToString("0.0", System.Globalization.CultureInfo.InvariantCulture);

    public UpdateState Update
    {
        get
        {
            var (step, newer) = (_updater.Step, _updater.Newer);
            var line = step switch
            {
                UpdateStep.Off => "Updates are off in this build. It is not a release.",
                UpdateStep.Checking => "Checking for updates…",
                UpdateStep.Available => $"Heron {newer} is available · {Megabytes(_updater.Size)} MB",
                UpdateStep.Downloading => $"Downloading Heron {newer} · {Megabytes(_updater.Size * _updater.Progress ?? 0)} of {Megabytes(_updater.Size)} MB",
                UpdateStep.Preparing => $"Preparing Heron {newer}…",
                UpdateStep.Ready => $"Heron {newer} is ready · installs when you quit Heron",
                UpdateStep.Failed => _updater.Problem!,
                _ when _updater.Checked is { } at => (_updater.FoundNothing ? "Up to date. Checked " : "Last checked ") + Since(at) + ".",
                _ => "Not checked yet.",
            };
            var button = step switch
            {
                UpdateStep.Available => "Install Update",
                UpdateStep.Failed when newer is not null => "Try Again",
                UpdateStep.Checking => "Checking…",
                UpdateStep.Downloading => "Downloading…",
                UpdateStep.Preparing => "Preparing…",
                UpdateStep.Ready => "Restart Heron Now",
                _ => "Check Now",
            };
            var waiting = newer is not null && step is not UpdateStep.Checking && (step == UpdateStep.Failed || !InstallsByItself);
            return new(step, line, button, new(Updater.Page + (newer ?? Version)), newer, step == UpdateStep.Downloading ? _updater.Progress : null, waiting);
        }
    }

    private bool InstallsByItself => _settings.UpdateChecks && _settings.UpdateInstalls && !_updater.InstallFailed;

    /// <summary>"just now", "today at 14:26", "on Saturday at 14:02".</summary>
    private string Since(DateTimeOffset at)
    {
        if ((_time.GetUtcNow() - at).TotalSeconds is >= 0 and < 60) return "just now";
        var when = When(at);
        return when.StartsWith("Today", StringComparison.Ordinal) || when.StartsWith("Yesterday", StringComparison.Ordinal) ? char.ToLowerInvariant(when[0]) + when[1..] : "on " + when;
    }

    public void CheckForUpdates() => _ = CheckForUpdates(asked: true);

    public void NextUpdateStep()
    {
        if (_updater.Step == UpdateStep.Available || _updater is { Step: UpdateStep.Failed, Newer: not null }) _ = _updater.Download();
        else CheckForUpdates();
    }

    public string? ReadyUpdate => _updater.Step == UpdateStep.Ready ? _updater.Staged : null;

    private async Task CheckForUpdates(bool asked)
    {
        await (asked ? _updater.Check(asked: true) : _updater.CheckIfDue());
        await InstallByItself();
    }

    private Task InstallByItself() => InstallsByItself && _updater.Step == UpdateStep.Available ? _updater.Download() : Task.CompletedTask;
}
