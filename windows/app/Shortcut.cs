namespace Heron.App;

/// <summary>A global shortcut: "Ctrl+Alt+H" in the settings, "Ctrl + Alt + H" on a button.</summary>
/// <param name="Key">The Windows virtual key code.</param>
public readonly record struct Shortcut(bool Ctrl, bool Alt, bool Shift, bool Win, int Key)
{
    /// <summary>MOD_ALT, MOD_CONTROL, MOD_SHIFT and MOD_WIN of RegisterHotKey.</summary>
    public uint Modifiers => (Alt ? 1u : 0) | (Ctrl ? 2u : 0) | (Shift ? 4u : 0) | (Win ? 8u : 0);

    /// <summary>A letter or a digit alone, or with Shift only, would take that key from every app.</summary>
    public bool IsUsable => KeyName(Key) is not null && (Ctrl || Alt || Win);

    static string? KeyName(int key) => key switch
    {
        >= 'A' and <= 'Z' or >= '0' and <= '9' => ((char)key).ToString(),
        >= 0x70 and <= 0x7B => $"F{key - 0x6F}",
        0x20 => "Space",
        _ => null,
    };

    static int? KeyCode(string name) =>
        Enumerable.Range(0x20, 0x5C).Cast<int?>().FirstOrDefault(k => string.Equals(KeyName(k!.Value), name, StringComparison.OrdinalIgnoreCase));

    public override string ToString() => string.Join("+", Names());
    public string Label => string.Join(" + ", Names());

    IEnumerable<string> Names()
    {
        if (Ctrl) yield return "Ctrl";
        if (Alt) yield return "Alt";
        if (Shift) yield return "Shift";
        if (Win) yield return "Win";
        yield return KeyName(Key) ?? "?";
    }

    /// <summary>Null when the text is no usable shortcut.</summary>
    public static Shortcut? Parse(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var names = text.Split('+', StringSplitOptions.TrimEntries);
        bool ctrl = false, alt = false, shift = false, win = false;
        foreach (var name in names[..^1])
            switch (name.ToUpperInvariant())
            {
                case "CTRL": ctrl = true; break;
                case "ALT": alt = true; break;
                case "SHIFT": shift = true; break;
                case "WIN": win = true; break;
                default: return null;
            }
        return KeyCode(names[^1]) is { } key && new Shortcut(ctrl, alt, shift, win, key) is { IsUsable: true } shortcut ? shortcut : null;
    }
}
