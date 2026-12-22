using System.Security.Cryptography;
using System.Text;

namespace Heron.App;

/// <summary>A place that keeps small secrets by name. One write is whole or does not happen.</summary>
public interface IVault
{
    byte[]? Read(string name);
    bool Write(string name, byte[] secret);
    void Delete(string name);
    /// <summary>The names that start with this text.</summary>
    IReadOnlyList<string> Names(string start);
}

/// <summary>Keeps a secret that is larger than one entry of the vault. The parts go in first, under names that nothing
/// reads yet. The head goes in last and names them, so a save that stops in the middle leaves the old secret.</summary>
public sealed class SecretParts(IVault vault, string prefix, int limit)
{
    // The first byte of the head: the secret follows, or the list of its parts follows.
    const byte Whole = 0, Split = 1;
    // After Split: the set of parts (8 bytes), their count (4 bytes), the SHA-256 of the secret.
    const int SplitSize = 1 + 8 + 4 + 32;

    /// <summary>No "/" and no "*" can stay in a name, so the parts of one id are never those of another.</summary>
    string Head(string id) => prefix + Uri.EscapeDataString(id);
    static string Part(string head, string set, int number) => $"{head}/{set}/{number}";

    public string? Load(string id)
    {
        var head = Head(id);
        if (vault.Read(head) is not { Length: > 0 } first) return null;
        if (first[0] == Whole) return Encoding.UTF8.GetString(first, 1, first.Length - 1);
        if (first[0] != Split || first.Length != SplitSize) return null;
        var set = Convert.ToHexString(first, 1, 8);
        var secret = new List<byte>();
        for (var i = 0; i < BitConverter.ToInt32(first, 9); i++)
        {
            if (vault.Read(Part(head, set, i)) is not { } part) return null;
            secret.AddRange(part);
        }
        var bytes = secret.ToArray();
        return SHA256.HashData(bytes).AsSpan().SequenceEqual(first.AsSpan(13)) ? Encoding.UTF8.GetString(bytes) : null;
    }

    public bool Save(string id, string secret)
    {
        var head = Head(id);
        var bytes = Encoding.UTF8.GetBytes(secret);
        var old = vault.Names(head + "/");
        byte[] first;
        if (bytes.Length < limit) first = [Whole, .. bytes];
        else
        {
            var name = RandomNumberGenerator.GetBytes(8);
            var set = Convert.ToHexString(name);
            var parts = bytes.Chunk(limit).ToArray();
            for (var i = 0; i < parts.Length; i++)
                if (!vault.Write(Part(head, set, i), parts[i]))
                {
                    for (var written = 0; written < i; written++) vault.Delete(Part(head, set, written));
                    return false;
                }
            first = [Split, .. name, .. BitConverter.GetBytes(parts.Length), .. SHA256.HashData(bytes)];
        }
        if (!vault.Write(head, first))
        {
            foreach (var part in vault.Names(head + "/").Except(old)) vault.Delete(part);
            return false;
        }
        foreach (var part in old) vault.Delete(part);
        return true;
    }

    /// <summary>The head goes first: without it nothing can read the parts.</summary>
    public void Delete(string id)
    {
        var head = Head(id);
        vault.Delete(head);
        foreach (var part in vault.Names(head + "/")) vault.Delete(part);
    }
}
