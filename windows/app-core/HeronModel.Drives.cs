namespace Heron.Core;

/// <summary>One drive as each surface shows it. About is the model, or the name that the user gave it.</summary>
public sealed record DriveRow(string Name, string? About, double Used, string Free, string Total, Level Level)
{
    public string? Label { get; init; }
    /// <summary>"Samsung 990 PRO 1TB · NVMe SSD".</summary>
    public string? Hardware { get; init; }
    public string? Rates { get; init; }
}

/// <summary>A drive in a list of the settings. InOverview and OnStrip are the choices of the user.</summary>
public sealed record DriveChoice(string Name, string? About, bool InOverview, bool OnStrip);

// The drives. The card, the panel, the pages, the strip and the warnings all take them from here.
public sealed partial class HeronModel
{
    /// <summary>How many drives a card has room for.</summary>
    private const int CardDrives = 3;

    private IReadOnlyList<VolumeReading> AllDrives => _snapshot?.Disk?.Volumes ?? [];

    /// <summary>A drive in this PC is on at first, one on a cable is off.</summary>
    private bool Chosen(VolumeReading v) => _settings.Drives.TryGetValue(v.Name, out var on) ? on : !v.External;

    /// <summary>The drives of every surface but the strip, which has a list of its own: all but the ones that the user turned
    /// off, also when those are nearly full. With all of them off it is the drive of Windows.</summary>
    private IReadOnlyList<VolumeReading> Listed
    {
        get
        {
            List<VolumeReading> all = [.. AllDrives.Where(v => _settings.Drives.GetValueOrDefault(v.Name, true))];
            return all.Count > 0 ? all : _snapshot?.Disk?.System() is { } system ? [system] : [];
        }
    }

    /// <summary>The drives that the overview is about: the ones that are on, and one on a cable that is nearly full.
    /// With none of them it is the first of the list.</summary>
    private IReadOnlyList<VolumeReading> Watched
    {
        get
        {
            List<VolumeReading> all = [.. Listed.Where(v => Chosen(v) || Text.IsNearlyFull(v))];
            return all.Count > 0 ? all : [.. Listed.Take(1)];
        }
    }

    /// <summary>The ones with room on the card, in the order of their letters. A drive that is nearly full goes first for a place.</summary>
    private IReadOnlyList<VolumeReading> OnCard
    {
        get
        {
            var places = Watched.OrderBy(v => Text.IsNearlyFull(v) ? 0 : 1).Take(CardDrives).ToList();
            return [.. Watched.Where(places.Contains)];
        }
    }

    private IReadOnlyList<VolumeReading> FullDrives => [.. Listed.Where(Text.IsNearlyFull)];

    /// <summary>The one drive of a place that shows one number: the first that is nearly full, else the drive of Windows, else the first.</summary>
    private VolumeReading? MainDrive => FullDrives.FirstOrDefault() ?? Listed.FirstOrDefault(v => v == _snapshot?.Disk?.System()) ?? Listed.FirstOrDefault();

    /// <summary>"Disk nearly full" with one drive, else "D: nearly full" or "2 drives nearly full".</summary>
    private string FullText => FullDrives.Count > 1 ? $"{FullDrives.Count} drives nearly full"
        : Listed.Count > 1 && FullDrives.Count == 1 ? $"{FullDrives[0].Name} nearly full" : "Disk nearly full";

    /// <summary>Its model. Two drives on one disk have the same one: then the name of the drive tells them apart.</summary>
    private string? AboutDrive(VolumeReading v) =>
        v.Model is { } model && (v.Label is null || AllDrives.Count(o => o.Model == model) == 1) ? PartNames.Drive(model) : v.Label;

    private DriveRow Drive(VolumeReading v) => new(v.Name, AboutDrive(v), Share(v) / 100, Text.DiskBytes(v.Free), Text.DiskBytes(v.Total),
        Text.IsNearlyFull(v) ? Level.Warning : Level.Normal)
    {
        Label = v.Label, Hardware = Join(v.Model is { } model ? v.Kind is null ? PartNames.Maker(model) : PartNames.Model(model) : null, v.Kind), Rates = Rates(v.ReadPerSecond, v.WritePerSecond),
    };

    private static string? Rates(double? read, double? write) =>
        Join(read is { } r ? $"Read {Text.Rate(r)}" : null, write is { } w ? $"Write {Text.Rate(w)}" : null);

    /// <summary>The drives of the strip: the ones that the user chose, or the drive of Windows.</summary>
    private IReadOnlyList<VolumeReading> OnStrip => _settings.Strip.Drives.Count > 0 ? [.. AllDrives.Where(v => _settings.Strip.Drives.Contains(v.Name))]
        : _snapshot?.Disk?.System() is { } system ? [system] : [];

    public IReadOnlyList<DriveChoice> Drives => [.. AllDrives.Select(v => new DriveChoice(v.Name, AboutDrive(v), Chosen(v), OnStrip.Contains(v)))];

    public void ShowDrive(string name, bool on) => Settings = _settings with { Drives = new Dictionary<string, bool>(_settings.Drives) { [name] = on } };

    /// <summary>Puts a drive on the strip or takes it away. With none left the strip has the drive of Windows again.</summary>
    public void ShowDriveOnStrip(string name, bool on) => Settings = _settings with
    {
        Strip = _settings.Strip with { Drives = [.. AllDrives.Where(v => v.Name == name ? on : OnStrip.Contains(v)).Select(v => v.Name)] },
    };
}
