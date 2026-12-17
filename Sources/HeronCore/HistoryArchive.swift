import Foundation

/// The history kept across restarts, updates and reinstalls: every graph's values in one file
/// (`~/Library/Application Support/Heron/history.bin`, under 8 MB), written every 5 minutes and
/// on quit, read once at launch. One flat binary block, not a database: the graphs are fixed-size
/// rings read whole, so a write is one sequential block and nothing touches the disk in between.
///
/// Layout: "HRNH", version, the time it was written, then the rings (every-second metrics,
/// tiered metrics, list items, cores), and an FNV-1a checksum of everything before it. A file
/// that is damaged, from another version, or older than the longest graph (24 h) is ignored:
/// history starts empty, as it always did. The time Heron was not running is not filled in: like
/// sleep, the graphs join what was before to what comes after.
public enum HistoryArchive {
    static let magic: [UInt8] = Array("HRNH".utf8)
    static let version: UInt32 = 1
    /// Older than this, the file's values would sit inside "24 h" as if they were recent.
    public static let maxAge: TimeInterval = TimeInterval(MetricHistory.capacity)

    /// `~/Library/Application Support/Heron/history.bin`.
    public static var defaultURL: URL {
        let base =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Heron", isDirectory: true).appendingPathComponent("history.bin")
    }

    // MARK: Writing

    public static func encode(_ history: MetricHistory, at date: Date) -> Data {
        var w = Writer()
        w.bytes(magic)
        w.u32(version)
        w.f64(date.timeIntervalSince1970)
        let buffers = history.buffers.sorted { $0.key.rawValue < $1.key.rawValue }
        w.u32(UInt32(buffers.count))
        for (metric, ring) in buffers { w.string(metric.rawValue); w.ring(ring) }
        let tiered = history.tiered.sorted { $0.key.rawValue < $1.key.rawValue }
        w.u32(UInt32(tiered.count))
        for (metric, t) in tiered { w.string(metric.rawValue); w.tiered(t) }
        let items = history.items.sorted { ($0.key.kind.rawValue, $0.key.id) < ($1.key.kind.rawValue, $1.key.id) }
        w.u32(UInt32(items.count))
        for (key, t) in items { w.string(key.kind.rawValue); w.i64(Int64(key.id)); w.tiered(t) }
        w.u32(UInt32(history.cores.count))
        for t in history.cores { w.tiered(t) }
        w.u64(fnv(w.data))
        return w.data
    }

    /// Writes the file whole, to a temporary one first, so a crash never leaves half a history.
    public static func save(_ history: MetricHistory, to url: URL, at date: Date = Date()) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encode(history, at: date).write(to: url, options: .atomic)
        // Readable by this user only, like the rest of what Heron keeps.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // MARK: Reading

    /// The history in `data`, or nil when it is damaged, another version, or too old.
    public static func decode(_ data: Data, now: Date = Date()) -> MetricHistory? {
        guard data.count > 8 else { return nil }
        let body = data.prefix(data.count - 8)
        var tail = Reader(data.suffix(8))
        guard let sum = tail.u64(), sum == fnv(body) else { return nil }
        var r = Reader(body)
        guard r.bytes(magic.count) == magic, r.u32() == version, let written = r.f64() else { return nil }
        let age = now.timeIntervalSince1970 - written
        guard age >= 0, age < maxAge else { return nil }
        var history = MetricHistory()
        guard let nBuffers = r.u32() else { return nil }
        for _ in 0..<nBuffers {
            guard let name = r.string(), let ring = r.ring() else { return nil }
            // A metric this version no longer keeps, or keeps at another size: left empty.
            if let m = Metric(rawValue: name), history.buffers[m]?.capacity == ring.capacity { history.buffers[m] = ring }
        }
        guard let nTiered = r.u32() else { return nil }
        for _ in 0..<nTiered {
            guard let name = r.string(), let t = r.tiered() else { return nil }
            if let m = Metric(rawValue: name), history.tiered[m]?.matchesLayout(t) == true { history.tiered[m] = t }
        }
        guard let nItems = r.u32() else { return nil }
        for _ in 0..<nItems {
            guard let kind = r.string(), let id = r.i64(), let t = r.tiered() else { return nil }
            if let k = ItemKey.Kind(rawValue: kind), TieredHistory().matchesLayout(t), history.items.count < MetricHistory.maxItems {
                history.items[ItemKey(k, id: Int(id))] = t
            }
        }
        guard let nCores = r.u32() else { return nil }
        var cores: [TieredHistory] = []
        for _ in 0..<nCores {
            guard let t = r.tiered() else { return nil }
            cores.append(t)
        }
        if cores.allSatisfy({ TieredHistory().matchesLayout($0) }) { history.cores = cores }
        guard r.atEnd else { return nil }
        return history
    }

    /// The history in the file at `url`, or nil (no file, or one `decode` refuses).
    public static func load(from url: URL, now: Date = Date()) -> MetricHistory? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return decode(data, now: now)
    }

    /// FNV-1a, 64-bit: enough to tell a damaged file from a whole one.
    static func fnv(_ data: Data) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in data { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return h
    }

    // MARK: Bytes

    struct Writer {
        var data = Data()
        mutating func bytes(_ b: [UInt8]) { data.append(contentsOf: b) }
        mutating func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        mutating func u64(_ v: UInt64) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        mutating func i64(_ v: Int64) { u64(UInt64(bitPattern: v)) }
        mutating func f64(_ v: Double) { u64(v.bitPattern) }
        mutating func string(_ s: String) {
            let b = Array(s.utf8)
            u32(UInt32(b.count)); bytes(b)
        }
        mutating func ring(_ r: RingBuffer) {
            let values = r.last(r.count)
            u32(UInt32(r.capacity)); u32(UInt32(values.count))
            // One append for the whole ring: a million values one by one took noticeably longer.
            let words = values.map { $0.bitPattern.littleEndian }
            words.withUnsafeBufferPointer { data.append(UnsafeBufferPointer(start: UnsafeRawPointer($0.baseAddress)?.assumingMemoryBound(to: UInt8.self), count: $0.count * 8)) }
        }
        mutating func tiered(_ t: TieredHistory) {
            u32(UInt32(t.tiers.count))
            for tier in t.tiers { u32(UInt32(tier.seconds)); f64(tier.sum); u32(UInt32(tier.filled)); ring(tier.ring) }
        }
    }

    struct Reader {
        let data: Data
        var at: Int
        init(_ data: Data) { self.data = data; at = data.startIndex }
        var atEnd: Bool { at == data.endIndex }
        mutating func bytes(_ n: Int) -> [UInt8]? {
            guard n >= 0, data.endIndex - at >= n else { return nil }
            defer { at += n }
            return Array(data[at..<at + n])
        }
        mutating func load<T: FixedWidthInteger>(_: T.Type) -> T? {
            let n = MemoryLayout<T>.size
            guard data.endIndex - at >= n else { return nil }
            let offset = at - data.startIndex
            defer { at += n }
            return T(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) })
        }
        mutating func u32() -> UInt32? { load(UInt32.self) }
        mutating func u64() -> UInt64? { load(UInt64.self) }
        mutating func i64() -> Int64? { u64().map { Int64(bitPattern: $0) } }
        mutating func f64() -> Double? { u64().map { Double(bitPattern: $0) } }
        mutating func string() -> String? {
            guard let n = u32(), n <= 256, let b = bytes(Int(n)) else { return nil }
            return String(bytes: b, encoding: .utf8)
        }
        mutating func ring() -> RingBuffer? {
            guard let capacity = u32(), let count = u32(), capacity > 0, capacity <= UInt32(MetricHistory.capacity), count <= capacity else { return nil }
            var values: [Double] = []
            values.reserveCapacity(Int(count))
            for _ in 0..<count {
                guard let v = f64() else { return nil }
                values.append(v)
            }
            return RingBuffer(capacity: Int(capacity), values: values)
        }
        mutating func tiered() -> TieredHistory? {
            guard let n = u32(), n <= 8 else { return nil }
            var tiers: [TieredHistory.Tier] = []
            for _ in 0..<n {
                // A filling bucket holds fewer seconds than one value spans, and a finite sum.
                guard let seconds = u32(), let sum = f64(), let filled = u32(), let ring = ring(), filled < max(1, seconds), sum.isFinite else { return nil }
                tiers.append(TieredHistory.Tier(seconds: Int(seconds), ring: ring, sum: sum, filled: Int(filled)))
            }
            var t = TieredHistory()
            t.tiers = tiers
            return t
        }
    }
}

extension TieredHistory {
    /// The same tiers (seconds per value and sizes) as `other`.
    func matchesLayout(_ other: TieredHistory) -> Bool {
        tiers.map { [$0.seconds, $0.ring.capacity] } == other.tiers.map { [$0.seconds, $0.ring.capacity] }
    }
}
