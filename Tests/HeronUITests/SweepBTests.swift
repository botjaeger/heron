import Foundation
import Testing

@testable import HeronCore
@testable import HeronUI

/// Sweep B (Heron Paper): data lifecycle and long-run bounds of the redesign's new state.
@MainActor
@Suite struct SweepBTests {
    /// A volume smaller than the 10 GB margin is nearly full at once: its threshold is 0, never a
    /// negative share that draws the threshold line off the chart.
    @Test func nearlyFullFractionStaysAShare() {
        for total: UInt64 in [1, 1_000_000_000, 5_000_000_000, 10_000_000_000, 20_000_000_000, 1_000_000_000_000] {
            let f = Warnings.nearlyFullFraction(total: total)
            #expect((0...1).contains(f), "total \(total) gave \(f)")
        }
    }

    /// Alerts › Recent keeps the newest 20, newest first, and survives a relaunch.
    @Test func recentAlertsRing() {
        let defaults = scratchDefaults("sweepB.recent")
        let settings = AppSettings(defaults: defaults)
        for i in 0..<25 { settings.recordAlert(title: "t\(i)", body: "b", at: Date(timeIntervalSince1970: Double(i))) }
        #expect(settings.recentAlerts.count == RecentAlert.limit)
        #expect(settings.recentAlerts.first?.title == "t24")
        #expect(settings.recentAlerts.last?.title == "t5")
        #expect(AppSettings(defaults: defaults).recentAlerts == settings.recentAlerts)
        settings.reset()
        #expect(settings.recentAlerts.isEmpty)
    }

    /// 1.3.0's 0.5 s becomes 1 s; its retired keys are gone after the first launch.
    @Test func migrationFrom130() {
        let defaults = scratchDefaults("sweepB.migrate")
        defaults.set(0.5, forKey: "interval")
        defaults.set(false, forKey: "copyPicture")
        defaults.set(Data("{}".utf8), forKey: "cardStyles")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.interval == 1)
        #expect(defaults.object(forKey: "copyPicture") == nil)
        #expect(defaults.object(forKey: "cardStyles") == nil)
        #expect(AppSettings.intervals.allSatisfy { !AppSettings.intervalLabel($0).isEmpty })
        #expect(AppSettings.intervalLabel(60) == "1 minute")
    }

    /// Each core's history stays bounded, whatever the gap between samples.
    @Test func coreHistoryBounded() {
        var history = MetricHistory()
        var s = Snapshot()
        s.cpu = CPUReading(user: 0.1, system: 0.1, idle: 0.8, cores: (0..<4).map { CoreLoad(id: $0, kind: .performance, load: 0.5) }, loadAverage: [1])
        let start = Date(timeIntervalSince1970: 1_000_000)
        for i in 0..<200 {
            s.date = start.addingTimeInterval(Double(i) * 60)
            history.record(s)
        }
        // Bounded by the tiers, whatever the gap: never more than the coarsest tier holds.
        #expect(history.coreSeries(0, seconds: 86_400, points: 10_000).count <= 720)
        #expect(history.coreSeries(9, seconds: 60).isEmpty)
    }

    /// The frozen copy holds the readings and does not follow the live monitor.
    @Test func frozenCopyIsStill() {
        let live = Monitor()
        let still = live.frozenCopy()
        #expect(still.snapshot == live.snapshot)
        #expect(still.history == live.history)
        #expect(still !== live)
    }
}
