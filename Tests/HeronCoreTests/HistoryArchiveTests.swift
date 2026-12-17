import Foundation
import Testing

@testable import HeronCore

/// The history file: what goes in comes back, and a damaged, foreign or stale file is ignored.
@Suite struct HistoryArchiveTests {
    func filled(seconds: Int = 700, start: Date = Date(timeIntervalSince1970: 2_000_000)) -> (MetricHistory, Date) {
        var history = MetricHistory()
        var s = Snapshot()
        s.fans = [Fan(id: 3, name: "Left", rpm: 0, minRPM: 0, maxRPM: 6_000)]
        for i in 0..<seconds {
            let x = Double(i)
            s.cpu = CPUReading(
                user: x.truncatingRemainder(dividingBy: 7) / 10, system: 0.05, idle: 0.5,
                cores: (0..<3).map { CoreLoad(id: $0, kind: .performance, load: Double($0) / 4 + 0.1) }, loadAverage: [1])
            s.fans[0].rpm = 1_000 + x
            s.battery = BatteryReading(present: true, percent: 1 - x / 10_000, isCharging: false, onAC: false)
            s.date = start.addingTimeInterval(x)
            history.record(s)
        }
        return (history, start.addingTimeInterval(Double(seconds)))
    }

    /// The same graphs, every source and range (the rings' layout in memory may differ).
    func sameGraphs(_ a: MetricHistory, _ b: MetricHistory) -> Bool {
        let sources = Metric.allCases.map(HistorySource.metric) + [.item(ItemKey(.fanRPM, id: 3))]
        for source in sources {
            for seconds in [60, 600, 3600, 86_400] where a.series(source, seconds: seconds, points: 100_000) != b.series(source, seconds: seconds, points: 100_000) {
                return false
            }
            if a.seconds(source) != b.seconds(source) { return false }
        }
        return (0..<4).allSatisfy { a.coreSeries($0, seconds: 3600, points: 1000) == b.coreSeries($0, seconds: 3600, points: 1000) }
    }

    @Test func everyGraphComesBackAsItWas() throws {
        let (history, end) = filled()
        let data = HistoryArchive.encode(history, at: end)
        let back = try #require(HistoryArchive.decode(data, now: end.addingTimeInterval(60)))
        #expect(back.series(.cpu, seconds: 600, points: 600) == history.series(.cpu, seconds: 600, points: 600))
        #expect(back.series(.battery, seconds: 3600, points: 400) == history.series(.battery, seconds: 3600, points: 400))
        let fan = HistorySource.item(ItemKey(.fanRPM, id: 3))
        #expect(back.series(fan, seconds: 600) == history.series(fan, seconds: 600) && !back.series(fan, seconds: 600).isEmpty)
        #expect(back.coreSeries(2, seconds: 600) == history.coreSeries(2, seconds: 600))
        #expect(back.seconds(.metric(.cpu)) == history.seconds(.metric(.cpu)))
        #expect(sameGraphs(back, history))
        #expect(!sameGraphs(back, MetricHistory()))
    }

    @Test func aDamagedFileIsIgnored() {
        let (history, end) = filled(seconds: 50)
        var data = HistoryArchive.encode(history, at: end)
        data[data.count / 2] ^= 0xFF
        #expect(HistoryArchive.decode(data, now: end) == nil)
        #expect(HistoryArchive.decode(Data("not a history".utf8), now: end) == nil)
        #expect(HistoryArchive.decode(Data(), now: end) == nil)
        // Cut short: the checksum no longer matches.
        #expect(HistoryArchive.decode(HistoryArchive.encode(history, at: end).prefix(200), now: end) == nil)
    }

    /// Older than the longest graph, or from the future (a clock set back): ignored.
    @Test func aStaleFileIsIgnored() {
        let (history, end) = filled(seconds: 50)
        let data = HistoryArchive.encode(history, at: end)
        #expect(HistoryArchive.decode(data, now: end.addingTimeInterval(HistoryArchive.maxAge - 1)) != nil)
        #expect(HistoryArchive.decode(data, now: end.addingTimeInterval(HistoryArchive.maxAge + 1)) == nil)
        #expect(HistoryArchive.decode(data, now: end.addingTimeInterval(-10)) == nil)
    }

    @MainActor @Test func savesLoadsAndClearsThroughTheMonitor() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("heron-history-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("history.bin")
        let (history, _) = filled(seconds: 30, start: Date().addingTimeInterval(-30))
        try HistoryArchive.save(history, to: url)
        #expect(HistoryArchive.load(from: url).map { sameGraphs($0, history) } == true)
        let monitor = Monitor()
        monitor.keepHistory(at: url)
        #expect(sameGraphs(monitor.history, history))
        // Cleared from the Heron window while it is inactive (a still copy): the live one clears.
        let still = monitor.frozenCopy()
        still.clearHistory()
        #expect(sameGraphs(monitor.history, MetricHistory()))
        #expect(sameGraphs(still.history, MetricHistory()))
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    /// A timed write still running when the history is cleared never brings the file back, and the
    /// file is readable by this user only.
    @MainActor @Test func clearingWinsOverATimedWrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("heron-history-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("history.bin")
        let monitor = Monitor()
        try HistoryArchive.save(filled(seconds: 2_000, start: Date().addingTimeInterval(-2_000)).0, to: url)
        monitor.keepHistory(at: url)
        for _ in 0..<20 {
            monitor.saveHistoryIfDue(Date().addingTimeInterval(Monitor.historySaveInterval * 2))
            monitor.clearHistory()
            monitor.historyQueue.sync {}
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
        monitor.saveHistory()
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
    }

    /// A tier whose filling bucket is already a whole value (or whose sum is not a number) is damage.
    @Test func aDamagedFillingBucketIsRefused() {
        var w = HistoryArchive.Writer()
        var t = TieredHistory()
        t.tiers[1] = TieredHistory.Tier(seconds: 10, ring: RingBuffer(capacity: 360), sum: 5, filled: 10)
        w.tiered(t)
        var r = HistoryArchive.Reader(w.data)
        #expect(r.tiered() == nil)
    }

    /// The whole history, every graph full: written and read back quickly, under 8 MB.
    @Test func aFullHistoryIsSmallAndQuick() throws {
        let (history, end) = filled(seconds: 2_000)
        var full = history
        for m in full.buffers.keys { full.buffers[m] = RingBuffer(capacity: MetricHistory.capacity, values: (0..<MetricHistory.capacity).map(Double.init)) }
        let clock = ContinuousClock()
        var data = Data()
        let write = clock.measure { data = HistoryArchive.encode(full, at: end) }
        var back: MetricHistory?
        let read = clock.measure { back = HistoryArchive.decode(data, now: end) }
        #expect(back.map { sameGraphs($0, full) } == true)
        #expect(data.count < 8_000_000)
        // Debug build; release is several times faster.
        #expect(write < .seconds(2) && read < .seconds(2), "write \(write), read \(read)")
    }
}
