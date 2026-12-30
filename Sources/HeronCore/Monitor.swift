import Foundation
import Observation

/// Owns every sampler, samples on a timer, and publishes the newest `Snapshot`.
///
/// `@Observable` (Swift's Observation framework) lets SwiftUI views redraw automatically
/// when `snapshot` or `history` change. Sampling runs on a background queue so the menu bar
/// never stutters; results are applied on the main thread, where SwiftUI reads them.
@MainActor
@Observable
public final class Monitor {
    public private(set) var snapshot: Snapshot = {
        var s = Snapshot()
        s.awaitingReadings = true
        return s
    }()
    public private(set) var history = MetricHistory()
    public private(set) var hasSMC = false
    /// Sensors without a known name, counted once at start (they are only read while shown).
    public private(set) var unnamedSensorCount = 0
    /// Read the unnamed SMC sensors too (Sensors & fans › Settings › "Hide unnamed" off).
    public var includeUnnamedSensors = false
    public private(set) var hasPowerReadings = false

    /// Seconds between samples (1, 2, 5 or 60).
    public var interval: TimeInterval = 1 { didSet { if timer != nil { restart() } } }
    /// Sample every 5 s while on battery below 20%, if enabled in settings.
    public var slowOnLowBattery = true
    public var hideDiskImages = true {
        // The disk sampler lives on the sampler queue: hand the setting over there.
        didSet { let hide = hideDiskImages; queue.async { [samplers] in samplers.disk.hideDiskImages = hide } }
    }
    public var topProcessCount = 5

    /// Called on the main thread after every sample (the menu bar item and alerts hook in here).
    @ObservationIgnored public var onSample: ((Snapshot) -> Void)?

    // .userInitiated, not .utility: under full CPU load .utility work was starved and the
    // monitor skipped half its samples (4 in 8 s), exactly when readings matter most.
    @ObservationIgnored private let queue = DispatchQueue(label: "app.heron.sampler", qos: .userInitiated)
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var tickCount = 0
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var appliedCount = 0
    @ObservationIgnored private var loads = LoadWindow()
    @ObservationIgnored private let samplers = Samplers()

    public init() {}

    // MARK: History kept across restarts (`HistoryArchive`)

    /// Where the history is kept; nil (tests, heron-snap) keeps it in memory only.
    @ObservationIgnored public private(set) var historyURL: URL?
    /// The live monitor a still copy was made from (`frozenCopy`).
    @ObservationIgnored private weak var source: Monitor?
    @ObservationIgnored private var lastHistorySave = Date()
    /// Seconds between writes of the history file: 5 minutes, one sequential block each.
    public static let historySaveInterval: TimeInterval = 300
    @ObservationIgnored let historyQueue = DispatchQueue(label: "app.heron.history", qos: .utility)

    /// Keeps the history in the file at `url`: reads what is there now (before the first sample),
    /// then writes it every `historySaveInterval` and on `saveHistory()`.
    public func keepHistory(at url: URL) {
        historyURL = url
        if let saved = HistoryArchive.load(from: url) { history = saved }
        lastHistorySave = Date()
    }

    /// Writes the history now, on this thread (quitting: the process may end right after).
    public func saveHistory() {
        guard let historyURL else { return }
        let copy = history
        // On the history queue, after any timed write still running: an older copy never lands
        // on top of this one.
        historyQueue.sync { try? HistoryArchive.save(copy, to: historyURL) }
        lastHistorySave = Date()
    }

    /// Empties every graph and deletes the file (Settings › General › Clear history).
    public func clearHistory() {
        // A still copy (the Heron window while inactive) clears the live monitor it came from too.
        source?.clearHistory()
        history = MetricHistory()
        // After any timed write still running, or it would bring the cleared file back.
        if let historyURL { historyQueue.sync { try? FileManager.default.removeItem(at: historyURL) } }
        lastHistorySave = Date()
    }

    /// Every `historySaveInterval`, the history written off the main thread.
    func saveHistoryIfDue(_ now: Date) {
        guard let historyURL, now.timeIntervalSince(lastHistorySave) >= Self.historySaveInterval else { return }
        lastHistorySave = now
        let copy = history
        historyQueue.async { try? HistoryArchive.save(copy, to: historyURL, at: now) }
    }

    /// A still copy of the readings and history, never started: the Heron window draws from it
    /// while it is not the active window, so its charts stop redrawing (sampling goes on here).
    public func frozenCopy() -> Monitor {
        let copy = Monitor()
        copy.source = self
        copy.snapshot = snapshot; copy.history = history; copy.hasSMC = hasSMC
        copy.unnamedSensorCount = unnamedSensorCount; copy.hasPowerReadings = hasPowerReadings
        return copy
    }

    /// A monitor that is never started, holding `readings` (oldest first) as its history and the
    /// last as the reading now: heron-snap's website frames, whose graphs move from one to the next.
    public static func preview(_ readings: [Snapshot]) -> Monitor {
        let m = Monitor()
        for r in readings { m.history.record(r) }
        if let last = readings.last { m.snapshot = last }
        return m
    }

    public func start() {
        guard timer == nil else { return }
        queue.async { [weak self, samplers] in
            // First touch of SMC and IOReport is slow (key scan); do it off the main thread.
            let smc = samplers.sensors.hasSMC, ioreport = samplers.power.isAvailable, unnamed = samplers.sensors.unnamedCount
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                hasSMC = smc; hasPowerReadings = ioreport; unnamedSensorCount = unnamed
            }
        }
        tick()
        scheduleTimer()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Reads now, between two ticks: the popover and the Heron window call it as they open, so a slow
    /// interval never shows them a reading up to a minute old. Nothing on a monitor that is not
    /// running, or within a second of the last reading (rates over less than that jump).
    public func refresh() {
        guard timer != nil, !snapshot.awaitingReadings, abs(Date().timeIntervalSince(snapshot.date)) >= 1 else { return }
        tick(readsProcesses: true)
    }

    private func restart() { stop(); scheduleTimer() }

    private var effectiveInterval: TimeInterval {
        if slowOnLowBattery, let b = snapshot.battery, b.present, !b.onAC, b.percent < 0.2 { return max(interval, 5) }
        return interval
    }

    private func scheduleTimer() {
        let t = Timer(timeInterval: effectiveInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }  // scheduled on the main run loop below
        }
        t.tolerance = effectiveInterval * 0.1  // lets macOS batch wake-ups, saves energy
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick(readsProcesses: Bool = false) {
        guard !busy else { return }  // never queue samples up if one is slow
        busy = true
        tickCount += 1
        // Every second tick while they come fast; every tick at 1 minute, or the top apps would be two minutes old.
        let processCount = readsProcesses || interval > 5 || tickCount % 2 == 1 ? topProcessCount : nil
        let unnamed = includeUnnamedSensors
        queue.async { [weak self, samplers] in
            let (sample, top) = samplers.sample(includeUnnamed: unnamed, processCount: processCount)
            DispatchQueue.main.async { [weak self] in self?.apply(sample, top: top) }
        }
    }

    private func apply(_ sample: Snapshot, top: Samplers.Top?) {
        var s = sample
        if let top {
            s.topCPU = top.cpu; s.topMemory = top.memory
        } else {
            s.topCPU = snapshot.topCPU; s.topMemory = snapshot.topMemory
        }
        // Power and GPU need two samples; keep the last good value instead of blinking.
        if s.power == nil { s.power = snapshot.power }
        // A cluster idle for a whole tick has no clock; keep its last one.
        if let old = snapshot.clocks {
            var c = s.clocks ?? old
            c.efficiencyMHz = c.efficiencyMHz ?? old.efficiencyMHz
            c.performanceMHz = c.performanceMHz ?? old.performanceMHz
            s.clocks = c
        }
        appliedCount += 1
        // The first sample has no CPU, GPU or rates yet (they are differences between two).
        s.awaitingReadings = appliedCount < 2
        if !s.awaitingReadings { loads.record(s, every: effectiveInterval) }
        (s.cpuLowestLastMinute, s.gpuLowestLastMinute) = loads.lowest(at: s.date)
        let wasSlow = effectiveInterval
        snapshot = s
        // A history point with no CPU reading would draw as 0%.
        if !s.awaitingReadings { history.record(s, every: effectiveInterval) }
        saveHistoryIfDue(s.date)
        busy = false
        onSample?(s)
        if effectiveInterval != wasSlow { restart() }
        // The second sample half a second after the first, not a whole (up to 5 s) interval later.
        if s.awaitingReadings, interval > 0.5 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.tick() }
        }
    }
}

/// The CPU and GPU loads of the last minute, so a warning can ask "busy the whole minute", not
/// "busy this second" (a build or an export spikes to 100% for a moment all the time).
public struct LoadWindow: Sendable {
    public static let span: TimeInterval = 60
    /// `start`: the reading before it, as a load is measured from there to `date`.
    private var points: [(start: Date, date: Date, cpu: Double?, gpu: Double?)] = []
    private var last: Date?

    public init() {}

    /// `interval`: the seconds between samples now. A longer gap (sleep) is not time the load covers.
    public mutating func record(_ s: Snapshot, every interval: TimeInterval = 1) {
        let gap = last.map { s.date.timeIntervalSince($0) } ?? 0
        let covered = gap > 0 && gap <= Double(MetricHistory.longestFill(every: interval))
        points.append((covered ? s.date.addingTimeInterval(-gap) : s.date, s.date, s.cpu?.total, s.gpu?.device))
        last = s.date
        points.removeAll { s.date.timeIntervalSince($0.date) > Self.span }
    }

    /// The lowest load of each over the last minute; nil until the readings cover the whole
    /// minute (the oldest kept starts at least `span` minus 5 s ago; at 1 minute one does), or for a part
    /// this Mac does not report.
    public func lowest(at now: Date) -> (cpu: Double?, gpu: Double?) {
        guard let first = points.first, now.timeIntervalSince(first.start) >= Self.span - 5 else { return (nil, nil) }
        func low(_ values: [Double?]) -> Double? { values.contains(nil) ? nil : values.compactMap { $0 }.min() }
        return (low(points.map(\.cpu)), low(points.map(\.gpu)))
    }
}

/// Every sampler. They keep state between samples and are not thread-safe, so they are only ever
/// touched on `Monitor`'s serial sampler queue (`@unchecked Sendable` hands them over there).
private final class Samplers: @unchecked Sendable {
    typealias Top = (cpu: [ProcessUsage], memory: [ProcessUsage])
    let cpu = CPUSampler()
    let memory = MemorySampler()
    let disk = DiskSampler()
    let network = NetworkSampler()
    let battery = BatterySampler()
    let gpu = GPUSampler()
    lazy var sensors = SensorSampler()
    lazy var power = PowerSampler()
    lazy var clocks = ClockSampler()
    let processes = ProcessSampler()

    func sample(includeUnnamed: Bool, processCount: Int?) -> (Snapshot, Top?) {
        var s = Snapshot()
        s.cpu = cpu.sample()
        s.memory = memory.sample()
        s.disk = disk.sample()
        s.network = network.sample()
        s.battery = battery.sample()
        s.gpu = gpu.sample()
        s.sensors = sensors.temperatures(includeUnnamed: includeUnnamed)
        s.sensorNames = sensors.knownNames
        s.fans = sensors.fans()
        s.power = power.sample()
        s.clocks = clocks.sample()
        // No battery temperature from the battery itself: `Snapshot.batteryCelsius` falls back
        // to the average of its sensors (a component is its average, never its hottest sensor).
        return (s, processCount.map { processes.sample(limit: $0) })
    }
}
