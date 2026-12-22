namespace Heron.App;

/// <summary>Reads the clock and the date order out of the patterns in the user's Windows settings ("h:mm tt", "dd/MM/yyyy").</summary>
public static class DateOrder
{
    public static bool TwelveHour(string timePattern) => Plain(timePattern).Contains('h');

    public static bool DayFirst(string datePattern)
    {
        var pattern = Plain(datePattern);
        int day = pattern.IndexOf('d'), month = pattern.IndexOf('M');
        return day >= 0 && month >= 0 && day < month;
    }

    /// <summary>Text between quotes is not a part of the date ("d 'de' MMMM").</summary>
    static string Plain(string pattern) => string.Concat(pattern.Split('\'').Where((_, i) => i % 2 == 0));
}
