using System.Globalization;
using System.Text.RegularExpressions;

namespace Heron.Core;

/// <summary>The names of the parts, short enough for a card. The panels and the pages have the whole name.</summary>
internal static partial class PartNames
{
    [GeneratedRegex(@"\((R|TM|C)\)|[®™©]", RegexOptions.IgnoreCase)] private static partial Regex Marks();
    [GeneratedRegex(@"^\d+th Gen |^(AMD|Intel) |\s@.*$| \d+-Core\b.*$| with .*$|\b(CPU|Processor)\b", RegexOptions.IgnoreCase)] private static partial Regex CpuWords();
    [GeneratedRegex(@"^(NVIDIA|AMD) ", RegexOptions.IgnoreCase)] private static partial Regex GpuMakers();
    [GeneratedRegex(@"\b(Family|Controller|Network Connection|Network Adapter|Adapter)\b|\s#\d+$|\(\d+\)", RegexOptions.IgnoreCase)] private static partial Regex AdapterWords();
    [GeneratedRegex(@"\b(SSD|NVMe|\d+(\.\d+)?\s?[GT]B)\b", RegexOptions.IgnoreCase)] private static partial Regex DriveWords();
    [GeneratedRegex(@"\b(SSD|NVMe)\b", RegexOptions.IgnoreCase)] private static partial Regex KindWords();
    [GeneratedRegex(@"^DIMM[ _]?(?=[A-Z]\d$)")] private static partial Regex SlotWords();
    [GeneratedRegex(@"\s+")] private static partial Regex Spaces();

    /// <summary>What is left when the words go; the whole name when nothing is.</summary>
    private static string Without(string name, Regex words)
    {
        var plain = Spaces().Replace(Marks().Replace(name, ""), " ").Trim();
        // Two rounds: "13th Gen Intel Core" has two of them at its start.
        var left = plain;
        for (var i = 0; i < 2; i++) left = Spaces().Replace(words.Replace(left, " "), " ").Trim();
        return left.Length > 0 ? left : plain;
    }

    /// <summary>"AMD Ryzen 5 3600 6-Core Processor" is "Ryzen 5 3600".</summary>
    public static string Cpu(string name) => Without(name, CpuWords());

    /// <summary>"NVIDIA GeForce RTX 2070" is "GeForce RTX 2070".</summary>
    public static string Gpu(string name) => Without(name, GpuMakers());

    /// <summary>"Realtek PCIe GBE Family Controller" is "Realtek PCIe GBE".</summary>
    public static string Adapter(string name) => Without(name, AdapterWords());

    /// <summary>"Samsung SSD 990 PRO 1TB" is "Samsung 990 PRO", "KINGSTON SA400M8120G" is "Kingston SA400M8120G".</summary>
    public static string Drive(string model) => Maker(Without(model, DriveWords()));

    /// <summary>The whole model, for a line that says the kind after it: "Samsung 990 PRO 1TB".</summary>
    public static string Model(string model) => Maker(Without(model, KindWords()));

    /// <summary>"DIMM_A2" is "Slot A2". A slot with another kind of name keeps it.</summary>
    public static string Slot(string slot) => SlotWords().Replace(slot, "Slot ");

    /// <summary>A maker in capitals, as a name. A short one (WDC, SK) is its own name.</summary>
    public static string Maker(string name)
    {
        var words = name.Split(' ');
        if (words[0].Length > 3 && words[0].All(char.IsAsciiLetterUpper)) words[0] = CultureInfo.InvariantCulture.TextInfo.ToTitleCase(words[0].ToLowerInvariant());
        return string.Join(' ', words);
    }
}
