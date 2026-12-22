using System.Runtime.InteropServices;
using System.Text;

namespace Heron.CoreTests;

/// <summary>The three functions of core/heron-core-ffi/include/heron_core.h.</summary>
internal sealed unsafe class Core
{
    private readonly delegate* unmanaged[Cdecl]<byte*, byte*> _call;
    private readonly delegate* unmanaged[Cdecl]<byte*, void> _free;
    private readonly delegate* unmanaged[Cdecl]<byte*> _version;

    public Core(string library)
    {
        nint handle = NativeLibrary.Load(library);
        _call = (delegate* unmanaged[Cdecl]<byte*, byte*>)NativeLibrary.GetExport(handle, "heron_core_call");
        _free = (delegate* unmanaged[Cdecl]<byte*, void>)NativeLibrary.GetExport(handle, "heron_core_free");
        _version = (delegate* unmanaged[Cdecl]<byte*>)NativeLibrary.GetExport(handle, "heron_core_version");
    }

    public string Version => Text(_version());

    public string Call(string request) => Call(Encoding.UTF8.GetBytes(request));

    /// <summary>The request's bytes as they are; null gives the library a NULL.</summary>
    public string Call(byte[]? request)
    {
        // The C side reads up to a zero byte.
        byte[]? ended = request is null ? null : [.. request, 0];
        fixed (byte* pointer = ended)
        {
            byte* answer = _call(pointer);
            if (answer == null)
            {
                throw new InvalidOperationException("heron_core_call gave NULL");
            }
            try
            {
                return Text(answer);
            }
            finally
            {
                _free(answer);
            }
        }
    }

    public void FreeNull() => _free(null);

    private static string Text(byte* text) =>
        new UTF8Encoding(false, throwOnInvalidBytes: true).GetString(MemoryMarshal.CreateReadOnlySpanFromNullTerminated(text));
}
