import Foundation
import Testing

@testable import HeronCore
@testable import HeronUI

/// Red warnings cover every menu bar item that can be in trouble: CPU and GPU busy for a whole
/// minute, fans near full speed, besides heat, memory, disk, battery and AI. The network never.
@MainActor
@Suite struct RedWarningsCoverageTests {
    func settings() -> AppSettings { AppSettings(defaults: scratchDefaults("redwarnings")) }

    func reading(_ load: Double) -> CPUReading {
        CPUReading(user: load, system: 0, idle: 1 - load, cores: [], loadAverage: [])
    }

    /// A minute of readings, one a second, each at `load`, the last at `end`.
    func window(_ loads: [Double], end: Date = Date(timeIntervalSince1970: 1_000_000)) -> LoadWindow {
        var w = LoadWindow()
        for (i, load) in loads.enumerated() {
            var s = Snapshot()
            s.date = end.addingTimeInterval(Double(i - loads.count + 1))
            s.cpu = reading(load)
            s.gpu = GPUReading(device: load)
            w.record(s)
        }
        return w
    }

    @Test func aMinuteWithoutALetUpIsBusyAMomentIsNot() {
        let end = Date(timeIntervalSince1970: 1_000_000)
        let busy = window(Array(repeating: 0.95, count: 61), end: end).lowest(at: end)
        #expect(Warnings.isBusy(lowestLastMinute: busy.cpu) && Warnings.isBusy(lowestLastMinute: busy.gpu))
        // One second at 40% in the minute: not busy.
        var dip = Array(repeating: 0.95, count: 61)
        dip[30] = 0.4
        #expect(!Warnings.isBusy(lowestLastMinute: window(dip, end: end).lowest(at: end).cpu))
        // Ten seconds at 100%: too short to say.
        #expect(window(Array(repeating: 1, count: 10), end: end).lowest(at: end).cpu == nil)
        // Readings older than a minute are let go.
        var old = Array(repeating: 0.95, count: 120)
        old[0] = 0.1
        #expect(Warnings.isBusy(lowestLastMinute: window(old, end: end).lowest(at: end).cpu))
    }

    @Test func theRulesAgreeAtTheirEdges() {
        #expect(!Warnings.isBusy(lowestLastMinute: 0.899) && Warnings.isBusy(lowestLastMinute: 0.9))
        #expect(!Warnings.isBusy(lowestLastMinute: nil))
        func fans(_ rpm: Double) -> [Fan] { [Fan(id: 0, name: "Left", rpm: rpm, minRPM: 0, maxRPM: 6_000)] }
        #expect(!Warnings.fansAtMax(fans(5_000)) && Warnings.fansAtMax(fans(5_400)))
        #expect(!Warnings.fansAtMax([]))
    }

    func busy() -> Snapshot {
        var s = Snapshot()
        s.cpu = reading(0.95)
        s.gpu = GPUReading(device: 0.95)
        s.cpuLowestLastMinute = 0.92; s.gpuLowestLastMinute = 0.92
        s.fans = [Fan(id: 0, name: "Left", rpm: 5_800, minRPM: 0, maxRPM: 6_000)]
        s.network = NetworkReading(
            interface: "en0", interfaceKind: "Ethernet", localIP: nil, downBytesPerSecond: 900_000_000, upBytesPerSecond: 900_000_000, sessionDown: 0, sessionUp: 0)
        return s
    }

    @Test func theMenuBarTheCardAndThePillAgree() {
        let set = settings()
        func red(_ kind: MenuItemKind, _ s: Snapshot) -> Bool {
            MenuBarSegment(kind: kind, style: kind.styles[0], snapshot: s, history: MetricHistory(), settings: set).isWarning
        }
        let s = busy()
        #expect(red(.cpu, s) && red(.gpu, s) && red(.fans, s))
        #expect(!red(.network, s))
        #expect(OverviewSection.isHot(.cpu, in: s) && OverviewSection.isHot(.gpu, in: s) && OverviewSection.isHot(.sensors, in: s))
        let pill = StatusPill.issues(s).map(\.text)
        #expect(pill.contains("CPU busy for a minute") && pill.contains("GPU busy for a minute") && pill.contains("Fans near full speed"))

        var calm = s
        calm.cpuLowestLastMinute = 0.5; calm.gpuLowestLastMinute = nil
        calm.fans[0].rpm = 2_000
        #expect(!red(.cpu, calm) && !red(.gpu, calm) && !red(.fans, calm))
        #expect(!OverviewSection.isHot(.cpu, in: calm) && !OverviewSection.isHot(.gpu, in: calm) && !OverviewSection.isHot(.sensors, in: calm))
        #expect(StatusPill.issues(calm).isEmpty)

        set.warnRed = false
        #expect(!red(.cpu, s) && !red(.gpu, s) && !red(.fans, s))
    }
}
