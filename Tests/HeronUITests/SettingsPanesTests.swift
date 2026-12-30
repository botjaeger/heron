import Foundation
import Testing
import UserNotifications

@testable import HeronCore
@testable import HeronUI

/// Edit Overview, Alerts and Updates: the pure rules behind what the panes show.
@Suite struct SettingsPanesTests {
    /// Edit overview moves a tile among the tiles listed with it: a hidden tile, or Battery on a Mac
    /// without one, between two shown ones is stepped over, and the ends stop.
    @MainActor @Test func aTileMovesAmongTheOnesListedWithIt() {
        let order: [OverviewTile] = [.part(.cpu), .part(.battery), .fans, .part(.memory), .part(.disk)]
        let drawn: [OverviewTile] = [.part(.cpu), .fans, .part(.disk)]
        #expect(OverviewEdit.step(order, .part(.cpu), by: 1, among: drawn) == [.part(.battery), .fans, .part(.cpu), .part(.memory), .part(.disk)])
        #expect(OverviewEdit.step(order, .part(.disk), by: -1, among: drawn) == [.part(.cpu), .part(.battery), .part(.disk), .fans, .part(.memory)])
        #expect(OverviewEdit.step(order, .part(.cpu), by: -1, among: drawn) == order)
        #expect(OverviewEdit.step(order, .part(.disk), by: 1, among: drawn) == order)
        #expect(OverviewEdit.step(order, .part(.battery), by: 1, among: drawn) == order)  // not listed
    }

    /// Edit › Restore Defaults puts back which tiles show and their order, and only those: the
    /// dropdown's hidden cards and every other setting stay.
    @Test func restoreDefaultsResetsTheTilesOnly() {
        let d = scratchDefaults("overview-restore")
        let s = AppSettings(defaults: d)
        let fresh = AppSettings(defaults: scratchDefaults("overview-restore-fresh"))
        s.setTileOrder([.fans] + [.battery, .sensors, .disk, .network, .memory, .gpu, .cpu, .ai].map(OverviewTile.part))
        s.setTileHidden(.disk, true); s.fansTileHidden = true
        s.setHidden(.gpu, true); s.showCores = false; s.networkInBits = true; s.sensorCard = [.ssd]
        s.interval = 5; s.alertCooldown = false; s.setShown(.cpu, true); s.aiUsage.cardChosen = ["a/weekly"]
        #expect(s.tileOrder.first == .fans && s.tileOrder != fresh.tileOrder)
        s.restoreOverviewDefaults()
        for settings in [s, AppSettings(defaults: d)] {  // and it is saved
            #expect(settings.tileOrder == fresh.tileOrder && settings.hiddenTiles == fresh.hiddenTiles && !settings.fansTileHidden)
            #expect(settings.isHidden(.gpu) && !settings.showCores && settings.networkInBits && settings.sensorCard == [.ssd])
            #expect(settings.interval == 5 && !settings.alertCooldown && settings.isShown(.cpu) && settings.aiUsage.cardChosen == ["a/weekly"])
        }
    }

    /// A rule read into the editor's sentence and saved back is the same rule, in °C and °F;
    /// memory pressure reads as a level.
    @Test func aRuleSurvivesTheSentenceRoundTrip() {
        let rules =
            AlertRule.defaults + [
                AlertRule(subject: .cpuLoad, comparison: .above, threshold: 85, seconds: 300, playSound: true),
                AlertRule(subject: .memoryPressure, comparison: .above, threshold: 0.5, seconds: 60),
            ]
        for unit in [Format.TemperatureUnit.celsius, .fahrenheit] {
            for rule in rules {
                let back = AlertSentence(rule, unit: unit).rule(from: rule, unit: unit)
                #expect(back.subject == rule.subject && back.comparison == rule.comparison && back.seconds == rule.seconds, "\(rule.summary()) \(unit)")
                #expect(abs(back.threshold - rule.threshold) < 1e-9, "\(rule.summary()) \(unit): \(back.threshold)")
                #expect(back.id == rule.id && back.enabled == rule.enabled && back.playSound == rule.playSound)
            }
        }
        let hot = AlertSentence(AlertRule.defaults[0], unit: .fahrenheit)
        #expect(hot.limit == 203)
        #expect(hot.text(unit: .fahrenheit) == "Notify me when CPU temperature is above 203 °F for 30 s")
        let pressure = AlertSentence(AlertRule.defaults[1], unit: .celsius)
        #expect(pressure.level == .critical)
        #expect(pressure.text(unit: .celsius) == "Notify me when Memory pressure reaches Critical for 10 s")
        var warning = pressure
        warning.level = .warning
        #expect(warning.rule(from: AlertRule.defaults[1], unit: .celsius).threshold == 0.5)
        // Picking another reading starts from its own limit, not the old number.
        var sentence = hot
        sentence.choose(.diskFreeGB, unit: .fahrenheit)
        #expect(sentence.comparison == .below && sentence.limit == 10 && sentence.seconds == 30)
        #expect(sentence.text(unit: .fahrenheit) == "Notify me when Free space on the startup disk is below 10 GB for 30 s")
        #expect(
            AlertSentence(AlertRule(subject: .batteryPercent, comparison: .below, threshold: 10, seconds: 0), unit: .celsius).text(unit: .celsius)
                == "Notify me when Battery charge is below 10%")
    }

    /// "Would send" only when the reading is past the limit; the wait is named.
    @Test func theRightNowLineSaysWhetherTheRuleWouldSend() {
        var s = Snapshot()
        s.battery = BatteryReading(present: true, percent: 0.79, isCharging: false, onAC: true)
        let low = AlertRule(subject: .batteryPercent, comparison: .below, threshold: 10, seconds: 0)
        #expect(AlertPreview.reading(.batteryPercent, in: s, unit: .celsius) == "79% · on power adapter")
        #expect(AlertPreview.nowLine(low, value: 79, unit: .celsius, snapshot: s) == "Battery charge 79% · on power adapter, above 10%. Would not send.")
        #expect(AlertPreview.nowLine(low, value: 5, unit: .celsius, snapshot: s).hasSuffix("Would send now."))
        let hot = AlertRule(subject: .cpuTemperature, comparison: .above, threshold: 95, seconds: 30)
        #expect(AlertPreview.nowLine(hot, value: 97, unit: .celsius, snapshot: Snapshot()) == "CPU temperature 97°, above 95°. Would send if it stays there for 30 s.")
        #expect(AlertPreview.nowLine(hot, value: nil, unit: .celsius, snapshot: Snapshot()) == "This Mac gives no reading for CPU temperature, so the rule never sends.")
    }

    /// The rule list: each rule as a sentence with its wait in words, and its reading before "now".
    @Test func theRuleListSaysTheRuleAndTheReading() {
        let hot = AlertRule(subject: .cpuTemperature, comparison: .above, threshold: 95, seconds: 30)
        #expect(AlertPreview.sentence(hot, unit: .celsius).hasSuffix(" for 30 seconds"))
        #expect(AlertPreview.sentence(AlertRule(subject: .batteryPercent, comparison: .below, threshold: 10, seconds: 0), unit: .celsius).contains(" for ") == false)
        var s = Snapshot()
        #expect(AlertPreview.now(.batteryPercent, in: s, unit: .celsius) == nil)  // no battery: no reading
        s.battery = BatteryReading(present: true, percent: 0.79, isCharging: false, onAC: true)
        #expect(AlertPreview.now(.batteryPercent, in: s, unit: .celsius) == "79%")
        s.memory = MemoryReading(total: 1, app: 0, wired: 0, compressed: 0, cached: 0, free: 1, swapUsed: 0, pressure: .warning, pressurePercent: 0.6)
        #expect(AlertPreview.now(.memoryPressure, in: s, unit: .celsius) == "Warning")
    }

    /// Installing needs checking: turning checks off turns installing off; turning them on leaves it.
    @Test func turningChecksOffTurnsInstallingOff() {
        #expect(UpdatesPane.switches(settingChecks: false, installs: true) == (false, false))
        #expect(UpdatesPane.switches(settingChecks: true, installs: true) == (true, true))
        #expect(UpdatesPane.switches(settingChecks: true, installs: false) == (true, false))
    }

    /// "Up to date" only after a check that found nothing; otherwise when Heron last looked.
    @Test func theStatusLineClaimsUpToDateOnlyWhenACheckFoundNothing() {
        let now = Date()
        #expect(UpdatesPane.status(checking: true, lastCheck: now, foundNothing: true, now: now) == "Checking for updates…")
        #expect(UpdatesPane.status(checking: false, lastCheck: nil, foundNothing: false, now: now) == "Not checked yet.")
        #expect(UpdatesPane.status(checking: false, lastCheck: now.addingTimeInterval(-5), foundNothing: true, now: now) == "Up to date. Checked just now.")
        #expect(UpdatesPane.status(checking: false, lastCheck: now.addingTimeInterval(-5), foundNothing: false, now: now) == "Last checked just now.")
        let morning = Calendar.current.startOfDay(for: now).addingTimeInterval(8 * 3600 + 45 * 60)
        let later = morning.addingTimeInterval(3600)
        #expect(
            UpdatesPane.status(checking: false, lastCheck: morning, foundNothing: true, now: later)
                == "Up to date. Checked today at \(morning.formatted(date: .omitted, time: .shortened)).")
        #expect(UpdatesPane.status(checking: false, lastCheck: morning.addingTimeInterval(-86_400), foundNothing: false, now: later).hasPrefix("Last checked yesterday at "))
    }

    /// The permission row follows macOS's authorization: allowed and denied open System Settings,
    /// not asked yet asks, and a copy without its app bundle offers nothing it cannot do.
    @Test func thePermissionRowFollowsTheAuthorization() {
        #expect(NotificationPermission(.authorized) == .allowed)
        #expect(NotificationPermission(.provisional) == .allowed)
        #expect(NotificationPermission(.denied) == .denied)
        #expect(NotificationPermission(.notDetermined) == .notAsked)
        #expect(NotificationPermission.allowed.title == "Notifications are allowed" && NotificationPermission.allowed.action == .openSettings)
        #expect(NotificationPermission.denied.action == .openSettings && !NotificationPermission.denied.delivers)
        #expect(NotificationPermission.notAsked.action == .ask && NotificationPermission.notAsked.actionTitle == "Allow Notifications…")
        #expect(NotificationPermission.unavailable.action == nil && NotificationPermission.unavailable.actionTitle == nil)
        #expect(NotificationPermission.allowed.delivers)
    }
}
