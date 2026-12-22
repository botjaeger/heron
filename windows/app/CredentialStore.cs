using System.Runtime.InteropServices;
using Heron.Core;

namespace Heron.App;

/// <summary>Heron's own sign-ins, in the Windows Credential Manager of this user on this PC. They do not roam.</summary>
public sealed class CredentialStore : ISecretStore
{
    readonly SecretParts parts = new(new CredentialVault(), "app.heron.ai.accounts/", Win32.MaxCredentialBlob);
    readonly Lock access = new();

    public string? Load(string id) { lock (access) return parts.Load(id); }
    public bool Save(string id, string secret) { lock (access) return parts.Save(id, secret); }
    public void Delete(string id) { lock (access) parts.Delete(id); }
}

/// <summary>One generic credential for each entry. CredWrite replaces a credential in one step.</summary>
sealed unsafe class CredentialVault : IVault
{
    public byte[]? Read(string name)
    {
        if (!Win32.CredRead(name, Win32.GenericCredential, 0, out var credential)) return null;
        try { return new ReadOnlySpan<byte>(credential->Blob, (int)credential->BlobSize).ToArray(); }
        finally { Win32.CredFree(credential); }
    }

    public bool Write(string name, byte[] secret)
    {
        fixed (char* target = name, user = "Heron")
        fixed (byte* blob = secret)
            return Win32.CredWrite(new Win32.Credential
            {
                Type = Win32.GenericCredential,
                TargetName = target,
                UserName = user,
                Blob = blob,
                BlobSize = (uint)secret.Length,
                Persist = Win32.PersistLocalMachine,
            }, 0);
    }

    public void Delete(string name) => Win32.CredDelete(name, Win32.GenericCredential, 0);

    public IReadOnlyList<string> Names(string start)
    {
        // A "*" at the end is the only wildcard. No match is an error, so an empty list.
        if (!Win32.CredEnumerate(start + "*", 0, out var count, out var credentials)) return [];
        try
        {
            var names = new List<string>();
            for (var i = 0; i < count; i++)
                if (Marshal.PtrToStringUni((nint)credentials[i]->TargetName) is { } name) names.Add(name);
            return names;
        }
        finally { Win32.CredFree(credentials); }
    }
}
