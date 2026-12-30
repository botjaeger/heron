using System.Text.Json.Nodes;

namespace Heron.Core;

/// <summary>How the user writes a time: every AI text needs it.</summary>
internal sealed record Style(string Zone, string Clock, string Dates)
{
    public static Style Of(ISystem system, TimeProvider time) =>
        new(ZoneName(time.LocalTimeZone, time.GetUtcNow()), system.TwelveHour ? "12h" : "24h", system.DayFirst ? "dayMonth" : "monthDay");

    private static (TimeZoneInfo Zone, string? Name) _known;

    /// <summary>The core knows IANA names; Windows has its own.</summary>
    private static string ZoneName(TimeZoneInfo zone, DateTimeOffset now)
    {
        if (!ReferenceEquals(_known.Zone, zone))
        {
            var name = zone.HasIanaId ? zone.Id : TimeZoneInfo.TryConvertWindowsIdToIanaId(zone.Id, out var iana) ? iana : null;
            _known = (zone, name is not null && Knows(name) ? name : null);
        }
        if (_known.Name is { } known) return known;
        // No name for it: the hours it is from UTC now, so the times shown are still local. The sign is reversed in these names.
        var hours = (int)Math.Round(zone.GetUtcOffset(now).TotalHours);
        return hours == 0 ? "Etc/GMT" : $"Etc/GMT{(hours > 0 ? "-" : "+")}{Math.Abs(hours)}";
    }

    private static bool Knows(string zone)
    {
        try { HeronCoreLibrary.Call("ai.duration", new { from = 0, to = 60, zone }); return true; }
        catch (HeronCoreException) { return false; }
    }
}

/// <summary>The core's formats and warnings, typed.</summary>
internal static class Text
{
    public static double Seconds(DateTimeOffset at) => at.ToUnixTimeMilliseconds() / 1000.0;

    /// <param name="percent">0 to 100.</param>
    public static string Percent(double percent) => Say("format.percent", new { fraction = percent / 100 });
    public static string Bytes(ulong value) => Say("format.bytes", new { value });

    /// <summary>1 GB of a drive, as File Explorer counts it. The Mac counts 1,000,000,000, so the core does not do this.</summary>
    public const ulong DiskGigabyte = 1UL << 30;

    /// <summary>"597 GB", "7.63 GB", "1.81 TB": the text of File Explorer (StrFormatByteSize). It cuts to three digits and
    /// never rounds up, and from 1000 on it takes the next unit.</summary>
    public static string DiskBytes(ulong value)
    {
        string[] units = ["B", "KB", "MB", "GB", "TB", "PB", "EB"];
        var (size, unit) = ((double)value, 0);
        while (unit == 0 ? size >= 1024 : size >= 1000) { size /= 1024; unit++; }
        var digits = unit == 0 || size >= 100 ? 0 : size >= 10 ? 1 : 2;
        var step = Math.Pow(10, digits);
        return (Math.Floor(size * step) / step).ToString($"F{digits}", System.Globalization.CultureInfo.InvariantCulture) + " " + units[unit];
    }
    public static string Rate(double bytesPerSecond, bool bits = false) => Say("format.rate", new { bytesPerSecond, bits });
    public static string Minutes(TimeSpan time) => Say("format.minutes", new { value = (long)time.TotalMinutes });
    public static string Gigahertz(double ghz) => Say("format.gigahertz", new { mhz = ghz * 1000 });
    public static string Uptime(TimeSpan time) => Say("format.uptime", new { since = 0, now = time.TotalSeconds });

    private static string Say(string op, object input) => HeronCoreLibrary.Call<string>(op, input)!;

    /// <summary>"17.4 of 32.0 GB": the unit once when both have the same.</summary>
    public static string Of(string part, string whole, string between = " of ")
    {
        var unit = whole[whole.LastIndexOf(' ')..];
        return (part.EndsWith(unit, StringComparison.Ordinal) ? part[..^unit.Length] : part) + between + whole;
    }

    /// <summary>"45%" as "45" and "%", "4.2 MB/s" as "4.2" and " MB/s".</summary>
    public static Figure Figure(string text)
    {
        var end = 0;
        while (end < text.Length && (char.IsAsciiDigit(text[end]) || text[end] is '.' or ',')) end++;
        return new(text[..end], text[end..]);
    }

    public static bool IsBusy(double? lowestLastMinute) => Is("warnings.isBusy", new { lowestLastMinute = lowestLastMinute / 100 });
    /// <summary>The rule of the core, with the GB of Windows: its "10 GB" is the one that the user reads.</summary>
    public static bool IsNearlyFull(VolumeReading v)
    {
        static ulong Scaled(ulong bytes) => (ulong)((UInt128)bytes * 1_000_000_000 / DiskGigabyte);
        return Is("warnings.isNearlyFull", new { total = Scaled(v.Total), available = Scaled(v.Free) });
    }
    public static bool IsLow(BatteryReading b) => Is("warnings.isLow", new { present = true, onAC = b.PluggedIn, percent = b.Percent / 100 });
    public static bool IsResetExpiringSoon(double? date, double now) => Is("warnings.isResetExpiringSoon", new { date, now });
    public static double ResetSoon { get; } = HeronCoreLibrary.Call("warnings.thresholds", new { })!["resetSoon"]!.GetValue<double>();

    /// <summary>From this share on, for a whole minute, a processor is busy.</summary>
    public static double BusyLoad { get; } = HeronCoreLibrary.Call("warnings.thresholds", new { })!["busyLoad"]!.GetValue<double>();

    /// <summary>Below this share of its charge, with no charger, a battery is low.</summary>
    public static double LowBattery { get; } = HeronCoreLibrary.Call("warnings.thresholds", new { })!["lowBattery"]!.GetValue<double>();

    /// <summary>The free space under which this drive is nearly full: see <see cref="IsNearlyFull"/>.</summary>
    public static ulong NearlyFullUnder(VolumeReading v)
    {
        var total = (ulong)((UInt128)v.Total * 1_000_000_000 / DiskGigabyte);
        return (ulong)Math.Round((1 - HeronCoreLibrary.Call<double>("warnings.nearlyFullFraction", new { total })) * v.Total);
    }

    private static bool Is(string op, object input) => HeronCoreLibrary.Call<bool>(op, input);

    /// <summary>"2d 3h"; null when the time is past.</summary>
    public static string? Duration(double from, double to, Style style) =>
        HeronCoreLibrary.Call<string>("ai.duration", new { from, to, zone = style.Zone });

    /// <summary>"16:40", "Thu 17:38", "Jan 6" or "soon".</summary>
    public static string? Clock(double? at, double now, Style style) => at is null ? null :
        HeronCoreLibrary.Call<string>("ai.resetTime", new { at, absolute = true, now, zone = style.Zone, clock = style.Clock, dates = style.Dates });

    /// <summary>"in 2d 3h", or "soon".</summary>
    public static string? Countdown(double? at, double now, Style style) => at is null ? null
        : HeronCoreLibrary.Call<string>("ai.resetTime", new { at, absolute = false, now, zone = style.Zone, clock = style.Clock, dates = style.Dates });

    /// <summary>"Thu 17:38 · 2d 3h".</summary>
    public static string When(double at, double now, Style style)
    {
        var clock = Clock(at, now, style) ?? "";
        return clock != "soon" && Duration(now, at, style) is { } left ? $"{clock} · {left}" : clock;
    }
}
