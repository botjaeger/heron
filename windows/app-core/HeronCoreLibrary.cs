using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace Heron.Core;

/// <summary>The shared Rust core (core/heron-core-ffi/include/heron_core.h): JSON in, JSON out.
/// Every rule, threshold and number format comes from it.</summary>
public static unsafe class HeronCoreLibrary
{
    [DllImport("heron_core", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte* heron_core_call(byte* request);

    [DllImport("heron_core", CallingConvention = CallingConvention.Cdecl)]
    private static extern void heron_core_free(byte* response);

    /// <summary>The names the core uses: camelCase, and no field for a missing value.</summary>
    internal static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    /// <summary>The result of one op; null when the core answers null.</summary>
    public static JsonNode? Call(string op, object input)
    {
        var request = JsonSerializer.SerializeToUtf8Bytes(new { op, input }, Json);
        // The C side reads up to a zero byte.
        Array.Resize(ref request, request.Length + 1);
        JsonNode answer;
        fixed (byte* pointer = request)
        {
            var response = heron_core_call(pointer);
            try { answer = JsonNode.Parse(MemoryMarshal.CreateReadOnlySpanFromNullTerminated(response))!; }
            finally { heron_core_free(response); }
        }
        // Only the op: the error text of the core can repeat a part of the input.
        if (answer["error"] is not null) throw new HeronCoreException(op);
        return answer["ok"];
    }

    public static T? Call<T>(string op, object input) => Call(op, input) is { } node ? node.Deserialize<T>(Json) : default;
}

public sealed class HeronCoreException(string op) : Exception($"The core refused {op}.");
