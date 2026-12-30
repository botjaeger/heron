using System.Security.Cryptography;
using System.Text;

namespace Heron.Core;

/// <summary>The graphs: each reading of the last 10 minutes, and one average for each minute of the last 24 hours.
/// A time with no reading (Heron did not run, or the PC slept) stays a gap.</summary>
internal sealed class History
{
    public static readonly TimeSpan Fine = TimeSpan.FromMinutes(10), Coarse = TimeSpan.FromHours(24);
    private static readonly byte[] Magic = "HRNW1"u8.ToArray();

    private sealed class Track
    {
        // NaN is a gap.
        public readonly List<(long At, double Value)> Fine = [];
        public readonly List<(long Minute, double Sum, int Count)> Coarse = [];
    }

    private readonly Dictionary<string, Track> _tracks = [];

    /// <param name="gap">Two readings further apart than this have a gap between them.</param>
    public void Add(string name, DateTimeOffset at, double value, TimeSpan gap)
    {
        var now = at.ToUnixTimeMilliseconds();
        if (!_tracks.TryGetValue(name, out var t)) _tracks[name] = t = new();
        if (t.Fine.Count > 0 && now - t.Fine[^1].At > gap.TotalMilliseconds) t.Fine.Add((t.Fine[^1].At + 1, double.NaN));
        t.Fine.Add((now, value));
        var minute = now / 60_000;
        if (t.Coarse.Count > 0 && t.Coarse[^1].Minute == minute) t.Coarse[^1] = (minute, t.Coarse[^1].Sum + value, t.Coarse[^1].Count + 1);
        else t.Coarse.Add((minute, value, 1));
    }

    /// <summary>Before each reading: forgets what is too old, and what is not before now (the clock was set back).</summary>
    public void Trim(DateTimeOffset at)
    {
        var now = at.ToUnixTimeMilliseconds();
        foreach (var (name, t) in _tracks.ToList())
        {
            t.Fine.RemoveAll(p => p.At >= now || now - p.At > Fine.TotalMilliseconds);
            t.Coarse.RemoveAll(p => p.Minute > now / 60_000 || now / 60_000 - p.Minute > Coarse.TotalMinutes);
            if (t.Coarse.Count == 0) _tracks.Remove(name);
        }
    }

    public void Clear() => _tracks.Clear();

    /// <summary>The points of a span, the start of the span first. Empty with less than two readings.</summary>
    public IReadOnlyList<ChartPoint> Points(string name, TimeSpan span, DateTimeOffset now)
    {
        if (!_tracks.TryGetValue(name, out var t)) return [];
        var start = now - span;
        List<ChartPoint> points = [];
        if (span <= Fine)
        {
            points.AddRange(t.Fine.Where(p => p.At >= start.ToUnixTimeMilliseconds())
                .Select(p => new ChartPoint(DateTimeOffset.FromUnixTimeMilliseconds(p.At), double.IsNaN(p.Value) ? null : p.Value)));
            // A reading stands until the next one: with one each minute, a chart of a minute would have a single point.
            var before = t.Fine.LastOrDefault(p => p.At < start.ToUnixTimeMilliseconds(), (0, double.NaN));
            if (points.Count > 0 && points[0].Value is not null && points[0].At > start && !double.IsNaN(before.Item2)) points.Insert(0, new(start, before.Item2));
        }
        else
        {
            var last = long.MaxValue;
            foreach (var p in t.Coarse.Where(p => p.Minute * 60_000 >= start.ToUnixTimeMilliseconds()))
            {
                // One minute can stay empty when Heron reads once each minute.
                if (last != long.MaxValue && p.Minute - last > 2) points.Add(new(DateTimeOffset.FromUnixTimeSeconds((last + 1) * 60), null));
                points.Add(new(DateTimeOffset.FromUnixTimeSeconds(p.Minute * 60), p.Sum / p.Count));
                last = p.Minute;
            }
        }
        if (points.Count(p => p.Value is not null) < 2) return [];
        // The axis starts at the label ("10 min ago"), also when the readings start later.
        return points[0].At > start ? [new(start, null), .. points] : points;
    }

    /// <summary>The newest readings, 0 to 1, the last one at the end.</summary>
    public IReadOnlyList<double> Last(string name, int count) =>
        _tracks.TryGetValue(name, out var t) ? [.. t.Fine.TakeLast(count).Select(p => double.IsNaN(p.Value) ? 0 : p.Value / 100)] : [];

    /// <summary>The lowest value of the whole last minute; null when Heron did not see all of it.</summary>
    public double? LowestLastMinute(string name)
    {
        if (!_tracks.TryGetValue(name, out var t) || t.Fine.Count == 0) return null;
        var (lowest, start) = (double.MaxValue, t.Fine[^1].At - 60_000);
        for (var i = t.Fine.Count - 1; i >= 0 && !double.IsNaN(t.Fine[i].Value); i--)
        {
            lowest = Math.Min(lowest, t.Fine[i].Value);
            if (t.Fine[i].At <= start) return lowest;
        }
        return null;
    }

    /// <summary>A span as parts of the same length, each the average of its readings, the newest at the end. Null where there
    /// was no reading.</summary>
    public IReadOnlyList<double?> Parts(string name, TimeSpan span, int count, DateTimeOffset now)
    {
        var parts = new double?[count];
        if (!_tracks.TryGetValue(name, out var t)) return parts;
        IEnumerable<(long At, double Value)> readings = span <= Fine ? t.Fine : t.Coarse.Select(p => (p.Minute * 60_000, p.Sum / p.Count));
        var width = (long)span.TotalMilliseconds / count;
        // The places are fixed in time, so a part moves to the left and does not change.
        var first = now.ToUnixTimeMilliseconds() / width - count + 1;
        var values = readings.Where(p => p.At / width >= first).ToLookup(p => p.At / width);
        var last = readings.LastOrDefault(p => p.At / width < first, (0, double.NaN));
        for (var i = 0; i < count; i++)
        {
            // Readings can be further apart than a part is long: the last one stays until the next, but not over a pause.
            if (values.Contains(first + i)) last = values[first + i].Any(p => double.IsNaN(p.Value)) ? (0, double.NaN) : (values[first + i].Last().At, values[first + i].Average(p => p.Value));
            else if ((first + i) * width - last.Item1 > 150_000) last = (0, double.NaN);
            parts[i] = double.IsNaN(last.Item2) ? null : last.Item2;
        }
        return parts;
    }

    public byte[] Encode()
    {
        using var stream = new MemoryStream();
        using (var w = new BinaryWriter(stream, Encoding.UTF8, leaveOpen: true))
        {
            w.Write(Magic);
            w.Write(_tracks.Count);
            foreach (var (name, t) in _tracks)
            {
                w.Write(name);
                w.Write(t.Fine.Count);
                foreach (var p in t.Fine) { w.Write(p.At); w.Write(p.Value); }
                w.Write(t.Coarse.Count);
                foreach (var p in t.Coarse) { w.Write(p.Minute); w.Write(p.Sum); w.Write(p.Count); }
            }
        }
        var body = stream.ToArray();
        return [.. body, .. SHA256.HashData(body)];
    }

    /// <summary>An empty history when the file is damaged, cut or of another version.</summary>
    public static History Decode(byte[]? data)
    {
        const int sum = SHA256.HashSizeInBytes;
        if (data is null || data.Length < Magic.Length + sum || !data.AsSpan().StartsWith(Magic)
            || !SHA256.HashData(data.AsSpan(..^sum)).AsSpan().SequenceEqual(data.AsSpan(^sum..))) return new();
        // The checksum is right, so Heron wrote these bytes and they are whole.
        var history = new History();
        using var r = new BinaryReader(new MemoryStream(data, Magic.Length, data.Length - Magic.Length - sum));
        for (var n = r.ReadInt32(); n > 0; n--)
        {
            var t = history._tracks[r.ReadString()] = new();
            for (var i = r.ReadInt32(); i > 0; i--) t.Fine.Add((r.ReadInt64(), r.ReadDouble()));
            for (var i = r.ReadInt32(); i > 0; i--) t.Coarse.Add((r.ReadInt64(), r.ReadDouble(), r.ReadInt32()));
        }
        return history;
    }
}
