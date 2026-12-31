using System.Text.Json;
using System.Text.Json.Serialization;

namespace Heron.Core;

/// <summary>How an item of the strip shows its value.</summary>
public enum Look { Bar, Percent, Graph, Gauge, Used, Free, Both, Down, Up, Icon, Limits }

public enum StripSpacing { Compact, Regular, Wide }

/// <summary>A word over the bar, or a tag at the value.</summary>
public enum LabelPlace { OverBar, Tag }

/// <summary>One item of the strip on the taskbar, in its order.</summary>
public sealed record StripItem(Section Section, bool On, Look Look, bool Label = true);

/// <summary>What the strip has in common for its items, and which AI limits it shows. The defaults are those of the Mac,
/// but the Heron icon is off: the tray icon is beside it.</summary>
public sealed record StripSettings
{
    public IReadOnlyList<StripItem> Items { get; init; } = [];
    public bool Icon { get; init; }
    public bool MetricColours { get; init; }
    public StripSpacing Spacing { get; init; } = StripSpacing.Regular;
    public bool LabelsAbove { get; init; }
    /// <summary>False: the limits that run out first. True: the ones in Chosen, in their order.</summary>
    public bool OnlyChosen { get; init; }
    public int Limits { get; init; } = 3;
    public bool AlwaysShow { get; init; }
    public IReadOnlyList<string> Chosen { get; init; } = [];
    public bool ProviderNames { get; init; }
    public bool LimitNames { get; init; } = true;
    /// <summary>The drives that the Disk item shows, each as its own item. Empty: the drive of Windows.</summary>
    public IReadOnlyList<string> Drives { get; init; } = [];

    public StripItem Of(Section section) => Items.First(i => i.Section == section);

    internal StripSettings Clean() => this with
    {
        Items = [.. Items.Where(i => i is not null).Concat(Looks.Order.Select(s => new StripItem(s, false, Looks.Of(s)[0])))
            .DistinctBy(i => i.Section).Select(i => Looks.Of(i.Section).Contains(i.Look) ? i : i with { Look = Looks.Of(i.Section)[0] })],
        Limits = Math.Clamp(Limits, 0, 5),
        Chosen = [.. Chosen.Where(c => c is not null).Distinct()],
        Drives = [.. Drives.Where(d => d is not null).Distinct()],
    };

    /// <summary>Puts an item in the place of another one; those between them move by one.</summary>
    public StripSettings Move(Section section, int to)
    {
        var items = Items.ToList();
        var from = items.FindIndex(i => i.Section == section);
        if (from < 0 || to < 0 || to >= items.Count) return this;
        var item = items[from];
        items.RemoveAt(from);
        items.Insert(to, item);
        return this with { Items = items };
    }

    public StripSettings Change(Section section, Func<StripItem, StripItem> change) =>
        this with { Items = [.. Items.Select(i => i.Section == section ? change(i) : i)] };
}

/// <summary>The looks of each item and their names. The first look is the default.</summary>
public static class Looks
{
    internal static readonly Section[] Order = [Section.Cpu, Section.Gpu, Section.Memory, Section.Network, Section.Disk, Section.Battery, Section.Ai];

    public static IReadOnlyList<Look> Of(Section section) => section switch
    {
        Section.Cpu or Section.Gpu => [Look.Bar, Look.Percent, Look.Graph, Look.Gauge],
        Section.Memory => [Look.Bar, Look.Percent, Look.Used, Look.Free, Look.Graph, Look.Gauge],
        Section.Network => [Look.Both, Look.Down, Look.Up, Look.Graph],
        Section.Disk => [Look.Free, Look.Used, Look.Percent, Look.Bar],
        Section.Battery => [Look.Both, Look.Icon, Look.Percent],
        _ => [Look.Limits],
    };

    public static string Name(Section section, Look look) => (section, look) switch
    {
        (Section.Memory, Look.Free) => "Available",
        (Section.Disk, Look.Free) => "Free space",
        (Section.Disk, Look.Used) => "Used space",
        (Section.Battery, Look.Both) => "Icon and %",
        (_, Look.Down) => "Download",
        (_, Look.Up) => "Upload",
        _ => look.ToString(),
    };

    public static LabelPlace? Label(Section section, Look look) => (section, look) switch
    {
        (Section.Cpu or Section.Gpu or Section.Memory or Section.Disk, Look.Bar) => LabelPlace.OverBar,
        (Section.Cpu or Section.Gpu or Section.Memory or Section.Disk, Look.Percent) or (Section.Disk, Look.Free or Look.Used) => LabelPlace.Tag,
        _ => null,
    };

    public static string Word(Section section) => section switch { Section.Memory => "MEM", _ => section.ToString().ToUpperInvariant() };

    /// <summary>The second line of an item in the list of the Taskbar page.</summary>
    public static string About(StripItem item, StripSettings strip)
    {
        var text = item.Section != Section.Ai ? Name(item.Section, item.Look)
            : strip.OnlyChosen ? $"{strip.Chosen.Count} chosen limit{(strip.Chosen.Count == 1 ? "" : "s")}"
            : strip.Limits == 0 ? "Icon only" : $"Most urgent · up to {strip.Limits}";
        if (!item.Label && Label(item.Section, item.Look) is not null) text += " · no label";
        return item.On ? text : $"Hidden · {text}";
    }
}

/// <summary>One item as it is drawn. Widest is the longest text it can have: its room stays, so the strip does not move.</summary>
public sealed record StripPart(Section Section, Look Look, string? Label, string Text, string Widest, string Spoken, Level Level)
{
    /// <summary>The line below the first one: the upload.</summary>
    public string? Second { get; init; }
    public double Fraction { get; init; }
    /// <summary>The bars or the line of a graph, 0 to 1.</summary>
    public IReadOnlyList<double> Values { get; init; } = [];
    public IReadOnlyList<StripLimit> Limits { get; init; } = [];
    /// <summary>Limits that have no room: "+2".</summary>
    public int More { get; init; }
}

public sealed record StripLimit(Provider Provider, string? Initials, string? Title, string Text, Level Level);

/// <summary>The live items on the taskbar.</summary>
public sealed record Strip(IReadOnlyList<StripPart> Parts, bool Icon, bool MetricColours, StripSpacing Spacing, bool LabelsAbove, bool ProviderNames)
{
    public string Spoken => string.Join(", ", Parts.Select(p => p.Spoken));
    /// <summary>The same text means the same picture.</summary>
    [JsonIgnore]
    public string Key => JsonSerializer.Serialize(this);
}

/// <summary>A limit that the strip can show, for the list on the Taskbar page.</summary>
public sealed record StripChoice(string Id, string AccountId, string Provider, string Account, string Title, string Value);

public sealed partial class HeronModel
{
    /// <param name="busy">For the preview: this PC with a processor that is busy for a minute.</param>
    public Strip Strip(bool busy = false)
    {
        var s = _settings.Strip;
        return new(HasReadings ? [.. s.Items.Where(i => i.On).SelectMany(i => i.Section == Section.Disk ? DriveParts(i) : Part(i, busy) is { } part ? [part] : [])] : [],
            s.Icon, s.MetricColours, s.Spacing, s.LabelsAbove, s.ProviderNames);
    }

    /// <summary>Null for a part that this PC does not have, and for AI usage with no limit to show.</summary>
    private StripPart? Part(StripItem item, bool busy)
    {
        var (section, look) = (item.Section, item.Look);
        if (section == Section.Ai) return AiPart();
        if (Numbers(section) is not { } n) return null;
        var level = _settings.RedWarnings ? LevelOf(section) : Level.Normal;
        var label = item.Label && Looks.Label(section, look) is not null ? Looks.Word(section) : null;
        StripPart Make(string text, string widest, string spoken) => new(section, look, label, text, widest, spoken, level) { Fraction = n.Fraction ?? 0 };
        StripPart Share(string percent, string graph) => Make(percent, "100%", $"{Title(section)} {percent}") with { Values = look == Look.Graph ? _history.Last(graph, 8) : [] };
        switch (section)
        {
            case Section.Cpu when busy:
                var load = Math.Max(_snapshot!.Cpu!.Percent, Math.Min(100, Text.BusyLoad * 100 + 6));
                var part = Share(Text.Percent(load), Graph.Cpu);
                return part with { Fraction = load / 100, Values = [.. part.Values.Select(_ => load / 100)], Level = _settings.RedWarnings ? Level.Warning : Level.Normal };
            case Section.Cpu: return Share(n.Hero, Graph.Cpu);
            case Section.Gpu: return Share(n.Hero, Graph.Gpu);
            case Section.Memory when look is Look.Used or Look.Free:
                var m = _snapshot!.Memory!;
                var word = look == Look.Used ? "used" : "available";
                var amount = $"{Text.Bytes(look == Look.Used ? m.Used : m.Total - m.Used)} {word}";
                return Make(amount, $"99.9 GB {word}", $"Memory {amount}");
            case Section.Memory: return Share(n.Hero, Graph.Memory);
            case Section.Network:
                var net = _snapshot!.Network!;
                var (down, up) = ($"↓ {NetRate(net.DownPerSecond)}", $"↑ {NetRate(net.UpPerSecond)}");
                var widest = _settings.NetworkInBits ? "↓ 999 Mb/s" : "↓ 999 KB/s";
                return look switch
                {
                    Look.Both => Make(down, widest, $"Network {down} {up}") with { Second = up },
                    Look.Up => Make(up, widest, $"Network {up}"),
                    Look.Graph => Make(down, widest, $"Network {down}") with { Values = LastMinute(Graph.Download) },
                    _ => Make(down, widest, $"Network {down}"),
                };
            default: return Make(n.Hero, "100%", n.Short);
        }
    }

    /// <summary>One item for each drive. Its letter is its label.</summary>
    private IEnumerable<StripPart> DriveParts(StripItem item) => OnStrip.Select(v =>
    {
        var (text, widest) = item.Look switch
        {
            Look.Percent or Look.Bar => (Text.Percent(Share(v)), "100%"),
            Look.Used => ($"{Text.DiskBytes(v.Total - v.Free)} used", "99.9 GB used"),
            _ => ($"{Text.DiskBytes(v.Free)} free", "99.9 GB free"),
        };
        return new StripPart(Section.Disk, item.Look, item.Label ? v.Name : null, text, widest, $"{v.Name} {text}{(item.Look is Look.Percent or Look.Bar ? " used" : "")}",
            _settings.RedWarnings && Text.IsNearlyFull(v) ? Level.Warning : Level.Normal) { Fraction = Share(v) / 100 };
    });

    /// <summary>The download of the last minute as parts of its highest value.</summary>
    private IReadOnlyList<double> LastMinute(string graph)
    {
        var values = _history.Points(graph, TimeSpan.FromMinutes(1), _time.GetUtcNow()).Select(p => p.Value ?? 0).ToList();
        var top = values.DefaultIfEmpty(0).Max();
        return top <= 0 ? values : [.. values.Select(v => v / top)];
    }

    private StripPart? AiPart()
    {
        var s = _settings.Strip;
        var urgent = s.OnlyChosen ? [] : UrgentLimits(s.AlwaysShow);
        var ids = s.OnlyChosen ? s.Chosen : urgent.Take(s.Limits);
        List<AiLine> lines = [.. ids.Select(id => AiLines.FirstOrDefault(l => l.Id == id)).OfType<AiLine>()];
        if (lines.Count == 0) return null;
        var more = Math.Max(0, urgent.Count - lines.Count);
        var spoken = string.Join(", ", lines.Select(l => $"{l.Name} {l.Value}")) + (more > 0 ? $", {more} more" : "");
        return new(Section.Ai, Look.Limits, null, "", "100%", spoken, Level.Normal)
        {
            Limits = [.. lines.Select(l => new StripLimit(l.Account.Provider, l.Initials, s.LimitNames ? l.Metric.Title.ToUpperInvariant() : null,
                Text.Percent(l.Shown * 100), _settings.RedWarnings ? l.Level : Level.Normal))],
            More = more,
        };
    }

    /// <summary>The ranking of the core for the strip: what runs out, or with alwaysShow every limit that has a reason.</summary>
    private IReadOnlyList<string> UrgentLimits(bool alwaysShow)
    {
        var limits = Limits.ToList();
        if (limits.Count == 0) return [];
        var board = HeronCoreLibrary.Call<Board>("ai.board", new
        {
            lines = limits.Select(l => new { account = CoreAccount(l.Account), metric = l.Metric }), options = new { thresholds = AiLevels }, now = Now, zone = Style.Zone,
        })!;
        IEnumerable<Entry> shown = alwaysShow ? [.. board.Pinned, .. board.RunningOut, .. board.UseItOrLoseIt, .. board.UsedUp] : board.RunningOut;
        return [.. shown.Select(e => e.Id)];
    }

    public IReadOnlyList<StripChoice> StripChoices => [.. Limits.Select(l => AiLines.First(a => a.Id == $"{l.Account.Id}/{l.Metric.Key}"))
        .Select(l => new StripChoice(l.Id, l.Account.Id, l.Account.Provider.Name() + (l.Initials is { } i ? $" {i}" : ""), l.Account.Label, l.Metric.Title, l.Value))];
}