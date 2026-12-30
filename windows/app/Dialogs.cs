using Heron.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel.DataTransfer;

namespace Heron.App;

/// <summary>The questions that Heron asks, in the window. WinUI allows one at a time: a second one is not asked.</summary>
static class Dialogs
{
    static bool open;

    static ContentDialog Make(XamlRoot root, string title, UIElement content, string close) => new()
    {
        XamlRoot = root,
        RequestedTheme = Theme.Element,
        Title = Ui.Heading(title, 20).Wrapped(),
        Content = content,
        CloseButtonText = close,
        CornerRadius = new(8),
    };

    static async Task<bool> Ask(ContentDialog dialog)
    {
        if (open) return false;
        open = true;
        try { return await dialog.ShowAsync() == ContentDialogResult.Primary; }
        finally { open = false; }
    }

    /// <summary>Asks before something that does not come back. Return cancels.</summary>
    public static Task<bool> Confirm(XamlRoot root, string title, string text, string action)
    {
        var dialog = Make(root, title, Ui.Text(text, 14).Wrapped(), "Cancel");
        dialog.PrimaryButtonText = action;
        dialog.DefaultButton = ContentDialogButton.Close;
        return Ask(dialog);
    }

    public static async Task<string?> Rename(XamlRoot root, string label)
    {
        var box = new TextBox { Text = label, MaxLength = 60, Header = "Name in Heron" };
        box.SelectAll();
        var dialog = Make(root, "Rename account", box, "Cancel");
        dialog.PrimaryButtonText = "Rename";
        dialog.DefaultButton = ContentDialogButton.Primary;
        void Check() => dialog.IsPrimaryButtonEnabled = box.Text.Trim().Length > 0;
        box.TextChanged += (_, _) => Check();
        Check();
        return await Ask(dialog) ? box.Text.Trim() : null;
    }

    /// <param name="parts">The parts that this PC has: there is no rule for another one.</param>
    /// <param name="old">The rule to change; null for a new one.</param>
    public static async Task<Rule?> EditRule(IShell shell, IReadOnlyCollection<Section> parts, Rule? old)
    {
        var metrics = new (RuleMetric Metric, Section Part, string Text)[]
        {
            (RuleMetric.CpuLoad, Section.Cpu, "CPU load is above"), (RuleMetric.GpuLoad, Section.Gpu, "GPU load is above"),
            (RuleMetric.MemoryUsed, Section.Memory, "Memory used is above"), (RuleMetric.DiskFree, Section.Disk, "Free space is below"),
            (RuleMetric.Battery, Section.Battery, "Battery is below"),
        }.Where(m => parts.Contains(m.Part)).ToList();
        if (metrics.Count == 0) return null;
        var times = new[] { (0, "At once"), (60, "After 1 minute"), (300, "After 5 minutes"), (600, "After 10 minutes") };

        static ComboBox Choice(string name, IEnumerable<string> texts)
        {
            var box = new ComboBox { Header = name, HorizontalAlignment = HorizontalAlignment.Stretch };
            foreach (var text in texts) box.Items.Add(text);
            box.SelectedIndex = 0;
            return box;
        }
        var drives = Drives();
        // The drive of the rule can be unplugged now. It stays the drive of the rule.
        if (old?.Volume is { } gone && !drives.Contains(gone)) drives.Add(gone);
        var what = Choice("Tell me when", metrics.Select(m => m.Text));
        var drive = Choice("Drive", drives);
        var limit = new NumberBox { Minimum = 1, SmallChange = 5, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline };
        var time = Choice("How soon", times.Select(t => t.Item2));
        var dialog = Make(shell.Root, old is null ? "Add rule" : "Edit rule", Ui.Column(14, what, drive, limit, time), "Cancel");
        dialog.PrimaryButtonText = old is null ? "Add rule" : "Save";
        dialog.DefaultButton = ContentDialogButton.Primary;

        void Check() => dialog.IsPrimaryButtonEnabled = double.IsFinite(limit.Value) && limit.Value > 0;
        void Chosen()
        {
            var metric = metrics[what.SelectedIndex].Metric;
            var space = metric == RuleMetric.DiskFree;
            drive.Visible(space && drives.Count > 0);
            limit.Header = space ? "Limit in GB" : "Limit in %";
            limit.Maximum = space ? 1_000_000 : 99;
            // Start from the limit that the user has now for the same reading.
            limit.Value = old?.Metric == metric ? old.Threshold : shell.Model.Settings.Rules.FirstOrDefault(r => r.Metric == metric)?.Threshold ?? double.NaN;
            Check();
        }
        if (old is not null)
        {
            what.SelectedIndex = Math.Max(0, metrics.FindIndex(m => m.Metric == old.Metric));
            drive.SelectedIndex = drives.Count == 0 ? -1 : Math.Max(0, drives.IndexOf(old.Volume ?? ""));
            time.SelectedIndex = Math.Max(0, Array.FindIndex(times, t => t.Item1 == old.Seconds));
        }
        what.SelectionChanged += (_, _) => Chosen();
        limit.ValueChanged += (_, _) => Check();
        Chosen();
        if (!await Ask(dialog) || !double.IsFinite(limit.Value)) return null;
        var chosen = metrics[what.SelectedIndex].Metric;
        return new Rule(Guid.NewGuid().ToString(), chosen, limit.Value, times[time.SelectedIndex].Item1,
            chosen == RuleMetric.DiskFree && drives.Count > 0 ? drives[drive.SelectedIndex] : null, true);
    }

    /// <summary>"C:", "D:": the drives in this PC, as the probe names them.</summary>
    static List<string> Drives()
    {
        try { return [.. DriveInfo.GetDrives().Where(d => d.DriveType == DriveType.Fixed).Select(d => d.Name.TrimEnd('\\'))]; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return []; }
    }

    /// <summary>Signs an account in, or again. The dialog shows the step that the model has.</summary>
    public static async Task SignIn(IShell shell, AiAccount? renew)
    {
        if (open) return;
        var view = new SignInView(shell, renew);
        var dialog = Make(shell.Root, renew is null ? "Add account" : $"Sign in again: {renew.Label}", view.Element, "Cancel");
        view.Ended = () => dialog.CloseButtonText = "Done";
        if (renew is not null) shell.Model.BeginSignIn(renew.Provider, renew.Id);
        shell.Model.Changed += view.Update;
        view.Update();
        try { await Ask(dialog); }
        finally
        {
            shell.Model.Changed -= view.Update;
            // Ends a sign-in that still waits, and frees its port. After the end it only clears the step.
            shell.Model.CancelSignIn();
        }
    }
}

sealed class SignInView
{
    readonly IShell shell;
    readonly AiAccount? renew;
    SignIn? shown;
    bool drawn;

    public StackPanel Element { get; } = new() { Spacing = 12, MinWidth = 380 };
    public Action? Ended { get; set; }

    public SignInView(IShell shell, AiAccount? renew) => (this.shell, this.renew) = (shell, renew);

    public void Update()
    {
        var step = shell.Model.SignIn;
        // The same step stays: the user can be typing in it.
        if (drawn && step == shown) return;
        (shown, drawn) = (step, true);
        Element.Children.Clear();
        foreach (var part in Parts(step)) Element.Children.Add(part);
        if (step is Core.SignIn.Done) Ended?.Invoke();
    }

    static TextBlock Title(string text)
    {
        var title = Ui.Bold(text, 15).Wrapped();
        AutomationProperties.SetLiveSetting(title, AutomationLiveSetting.Polite);
        return title;
    }
    static TextBlock Say(string text) => Ui.Text(text, 13, Theme.Muted).Wrapped();

    IEnumerable<UIElement> Parts(SignIn? step)
    {
        var model = shell.Model;
        switch (step)
        {
            case null when renew is null:
                yield return Say("Heron reads how much of each limit is left. It never sends your prompts or files.");
                foreach (var provider in Enum.GetValues<Provider>())
                {
                    var (name, kind) = (provider.Name(), provider == Provider.OpenCode ? "Device code" : "Browser");
                    yield return Ui.Surface(Ui.Columns("*,Auto", 10, Ui.Semi(name, 14), Ui.Text(kind, 12.5, Theme.Muted)), new(14, 10, 14, 11),
                        () => model.BeginSignIn(provider), sheet: true).Named($"{name}, {kind}");
                }
                break;
            case null:
                yield return Say("Starting…");
                break;
            case Core.SignIn.Borrow borrow:
                yield return Title($"{borrow.Provider.Name()} is signed in on this PC");
                yield return Say($"Heron can read the sign-in of the command {borrow.Command}. It never renews or changes it, so when it expires you open {borrow.Command} once.");
                yield return Ui.Row(8, Ui.Button("Use this sign-in", () => model.UseBorrowed(borrow.Provider), primary: true),
                    Ui.Button("Sign in with the browser", () => model.BeginSignIn(borrow.Provider)));
                break;
            case Core.SignIn.Waiting waiting:
                yield return Title($"{waiting.Provider.Name()} · browser sign-in");
                yield return Say(waiting.CanPasteCode ? "Finish signing in in your browser. If it does not come back, paste the code here."
                    : "Finish signing in in your browser.");
                if (waiting.CanPasteCode)
                {
                    var box = new TextBox { PlaceholderText = "Code" }.Named("Code from the browser");
                    var paste = Ui.Button("Continue", () => model.PasteCode(box.Text.Trim()), primary: true);
                    paste.IsEnabled = false;
                    box.TextChanged += (_, _) => paste.IsEnabled = box.Text.Trim().Length > 0;
                    yield return Ui.Columns("*,Auto", 8, box, paste);
                }
                yield return Ui.Link("Open the browser again", () => shell.System.OpenBrowser(waiting.Address)).Left();
                break;
            case Core.SignIn.Code code:
                yield return Title($"{code.Provider.Name()} · device code");
                yield return Say("Enter this code in the OpenCode Console");
                var text = Ui.Display(code.UserCode, 28);
                text.IsTextSelectionEnabled = true;
                yield return text;
                yield return Ui.Row(8, Ui.Button("Copy code", () => Copy(code.UserCode)), Ui.Button("Open browser", () => shell.System.OpenBrowser(code.Address), primary: true));
                yield return Say("Waiting for OpenCode… then pick a workspace");
                break;
            case Core.SignIn.Failed failed:
                yield return Title("Couldn’t sign in");
                yield return Ui.Text(failed.Reason, 13, Theme.Warning).Wrapped();
                yield return Ui.Button("Try again", () => model.BeginSignIn(failed.Provider, renew?.Id), primary: true).Left();
                break;
            case Core.SignIn.Done done:
                var label = model.Ai.Accounts.FirstOrDefault(a => a.Id == done.AccountId)?.Label ?? "the account";
                yield return Title(renew is null ? $"Added {label}" : $"Signed in again: {label}");
                yield return Say(renew is null ? "Its limits show after the first reading, in a few seconds." : "Its limits update in a few seconds.");
                break;
        }
    }

    static void Copy(string text)
    {
        var data = new DataPackage();
        data.SetText(text);
        // Another app can hold the clipboard for a moment.
        try { Clipboard.SetContent(data); }
        catch (System.Runtime.InteropServices.COMException) { }
    }
}
