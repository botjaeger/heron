import Foundation
import Testing

@testable import HeronCore
@testable import HeronUI

/// Heron Paper B10–B13 (the Heron Paper redesign): one drag pattern for every
/// reorderable list, "Update every" on the Overview page only, Alerts › Recent, and the AI
/// accounts' order.
@Suite struct PaperSettingsTests {
    /// Class: two looks for one action. Every list reordered by dragging uses `dragReorder`
    /// (`DragReorder`: grip, navy insert line, faded row, one move on drop); no view starts a drag
    /// or takes a drop of its own.
    @Test func everyReorderableListUsesTheOneDragPattern() {
        let raw = [".onDrag", ".onDrop(", ".draggable(", ".dropDestination("]
        for file in sourceFiles("HeronUI") where file.name != "Components.swift" {
            for call in raw {
                #expect(!file.text.contains(call), "\(file.name) uses \(call): use dragReorder")
            }
        }
        for name in ["SettingsMenuBar.swift", "SettingsOverview.swift", "SettingsAIUsage.swift", "SettingsOverviewAI.swift"] {
            let text = sourceFiles("HeronUI").first { $0.name == name }?.text ?? ""
            #expect(text.contains(".dragReorder("), "\(name) has a reorderable list without dragReorder")
        }
    }

    /// Defect: "Update every" was on the Overview page and in Settings › General. It lives on the
    /// Overview page only, and searching for it finds that page.
    @Test func updateEveryIsOnTheOverviewPageOnly() throws {
        let view = try #require(sourceFiles("HeronUI").first { $0.name == "SettingsView.swift" }?.text)
        let general = String(view[view.range(of: "private struct GeneralPane")!.lowerBound...])
        #expect(!general.contains("\"Update every\""))
        #expect(!general.contains("$settings.interval"))
        #expect(SettingsPane.matching("update every").isEmpty)
        #expect(HeronPage.pagesMatching("update every") == [.overview])
        #expect(HeronPage.pagesMatching("  INTERVAL ") == [.overview])
        #expect(HeronPage.pagesMatching("").isEmpty && HeronPage.pagesMatching("spacing").isEmpty)
    }

    /// Alerts › Recent keeps the last 20 notifications, newest first; it is saved, and Reset clears it.
    @Test func recentAlertsKeepTheLastTwentyNewestFirst() {
        let d = scratchDefaults("recent-alerts")
        let s = AppSettings(defaults: d)
        #expect(s.recentAlerts.isEmpty)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<25 { s.recordAlert(title: "Alert \(i)", body: "Body \(i)", at: start.addingTimeInterval(Double(i) * 60)) }
        #expect(s.recentAlerts.count == RecentAlert.limit && RecentAlert.limit == 20)
        #expect(s.recentAlerts.first?.title == "Alert 24" && s.recentAlerts.last?.title == "Alert 5")
        #expect(AppSettings(defaults: d).recentAlerts == s.recentAlerts)
        s.reset()
        #expect(s.recentAlerts.isEmpty && AppSettings(defaults: d).recentAlerts.isEmpty)
    }

    /// When a notification went out, in the user's own time zone: today, yesterday, or the day.
    @Test func recentAlertTimesAreLocal() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        calendar.locale = Locale(identifier: "en_GB")
        // 2026-12-16 10:00 in Tokyo; 01:00 UTC.
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 10)))
        let morning = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 8, minute: 5)))
        let lateYesterday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 23, minute: 40)))
        let monday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 15, minute: 12)))
        #expect(AlertsPane.when(morning, now: now, calendar: calendar).hasPrefix("Today "))
        #expect(AlertsPane.when(morning, now: now, calendar: calendar).hasSuffix("08:05"))
        // 23:40 yesterday in Tokyo is the same UTC day as now: local days decide.
        #expect(AlertsPane.when(lateYesterday, now: now, calendar: calendar).hasPrefix("Yesterday "))
        let day = AlertsPane.when(monday, now: now, calendar: calendar)
        #expect(day.contains("Mon") && day.contains("14") && day.hasSuffix("15:12") && !day.contains("UTC"))
    }

    /// Dropped on another account's row, an account takes its place, up or down.
    @Test func anAccountDroppedOnAnotherTakesItsPlace() {
        func moved(_ from: String, onto to: String) -> [String] {
            var ids = ["a", "b", "c", "d"]
            guard let m = AIUsagePane.moveTarget(ids, from: from, onto: to) else { return ids }
            let moving = m.from.map { ids[$0] }
            let before = m.from.filter { $0 < m.to }.count
            ids = ids.enumerated().filter { !m.from.contains($0.offset) }.map(\.element)
            ids.insert(contentsOf: moving, at: m.to - before)
            return ids
        }
        #expect(moved("a", onto: "c") == ["b", "c", "a", "d"])
        #expect(moved("d", onto: "b") == ["a", "d", "b", "c"])
        #expect(moved("b", onto: "b") == ["a", "b", "c", "d"])
        #expect(AIUsagePane.moveTarget(["a"], from: "a", onto: "x") == nil)
        // An account's limits: dragged down onto a row, it lands after it.
        #expect(AIAccountSheet.before(["s", "w", "o"], moving: "s", onto: "w") == "o")
        #expect(AIAccountSheet.before(["s", "w", "o"], moving: "s", onto: "o") == nil)
        #expect(AIAccountSheet.before(["s", "w", "o"], moving: "o", onto: "s") == "s")
    }

    /// The AI usage page says which AI limit alerts are on; the switches are on the Alerts page.
    @Test func theAIPageSummarisesItsAlerts() {
        #expect(AIUsagePane.alertSummary([]) == "All AI limit alerts are off.")
        #expect(AIUsagePane.alertSummary([.critical, .warning]) == "On: warning, critical.")
        #expect(SettingsPane.alerts.keys.contains("recentAlerts") && SettingsPane.alerts.keys.contains("aiUsage"))
    }
}
