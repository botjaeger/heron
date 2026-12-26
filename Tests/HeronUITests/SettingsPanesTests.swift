import Foundation
import Testing
import UserNotifications

@testable import HeronCore
@testable import HeronUI

/// Edit overview, Alerts and Updates: the pure rules behind what the panes show.
@Suite struct SettingsPanesTests {
    /// Edit overview moves a tile among the tiles listed with it: a hidden tile, or Battery on a Mac
    /// without one, between two shown ones is stepped over, and the ends stop.
    @MainActor @Test func aTileMovesAmongTheOnesListedWithIt() {
        let order: [OverviewPart] = [.cpu, .battery, .gpu, .memory, .disk]
        let shown: [OverviewPart] = [.cpu, .gpu, .disk]
        #expect(OverviewEdit.step(order, .cpu, by: 1, among: shown) == [.battery, .gpu, .cpu, .memory, .disk])
        #expect(OverviewEdit.step(order, .disk, by: -1, among: shown) == [.cpu, .battery, .disk, .gpu, .memory])
        #expect(OverviewEdit.step(order, .cpu, by: -1, among: shown) == order)
        #expect(OverviewEdit.step(order, .disk, by: 1, among: shown) == order)
        #expect(OverviewEdit.step(order, .battery, by: 1, among: shown) == order)  // not listed
    }

    /// Dropped in the other group, a tile is shown or hidden and takes its place there; the last one stays shown.
    @Test func aTileDroppedInTheOtherGroupIsShownOrHiddenThere() {
        let s = AppSettings(defaults: scratchDefaults("overview-place"))
        s.placeSection(.gpu, before: nil, shown: false)
        #expect(s.isHidden(.gpu) && s.overviewOrder.first == .gpu)
        s.placeSection(.gpu, before: .disk, shown: true)
        #expect(!s.isHidden(.gpu) && s.overviewOrder == [.cpu, .memory, .network, .gpu, .disk, .ai, .sensors, .battery])
        for part in OverviewPart.allCases where part != .cpu { s.setHidden(part, true) }
        let order = s.overviewOrder
        s.placeSection(.cpu, before: nil, shown: false)
        #expect(!s.isHidden(.cpu) && s.overviewOrder == order)
    }

    /// Restore defaults puts back the tiles and every card and panel option, and only those: the
    /// limits chosen for the AI card stay.
    @Test func restoreDefaultsResetsTheOverviewOnly() {
        let d = scratchDefaults("overview-restore")
        let s = AppSettings(defaults: d)
        let fresh = AppSettings(defaults: scratchDefaults("overview-restore-fresh"))
        s.setOverviewOrder([.battery, .sensors, .disk, .network, .memory, .gpu, .cpu])
        s.setHidden(.gpu, true)
        s.showCores = false; s.showCPUProcesses = false; s.showMemoryProcesses = false; s.networkInBits = true; s.showPublicIP = true
        s.hideDiskImages = false; s.sensorCard = [.ssd]; s.sensorCardFans = false; s.nameHottest = true; s.hideUnknownSensors = false
        s.interval = 5; s.alertCooldown = false; s.setShown(.cpu, true)
        s.aiUsage.cardShows = .pinned; s.aiUsage.cardRows = 5; s.aiUsage.cardPill.toggle()
        s.aiUsage.cardChosen = ["a/weekly"]; s.aiUsage.display = .used
        s.restoreOverviewDefaults()
        let card = AIUsageSettings()
        #expect(s.aiUsage.cardShows == card.cardShows && s.aiUsage.cardRows == card.cardRows && s.aiUsage.cardPill == card.cardPill)
        #expect(s.aiUsage.cardChosen == ["a/weekly"] && s.aiUsage.display == .used)
        #expect(s.overviewOrder == fresh.overviewOrder && s.hiddenSections == fresh.hiddenSections)
        #expect(
            s.showCores == fresh.showCores && s.showCPUProcesses == fresh.showCPUProcesses && s.showMemoryProcesses == fresh.showMemoryProcesses
                && s.networkInBits == fresh.networkInBits)
        #expect(s.showPublicIP == fresh.showPublicIP && s.hideDiskImages == fresh.hideDiskImages && s.sensorCard == fresh.sensorCard)
        #expect(s.sensorCardFans == fresh.sensorCardFans && s.nameHottest == fresh.nameHottest && s.hideUnknownSensors == fresh.hideUnknownSensors)
        // Other panes' settings stay, and the restore is saved.
        #expect(s.interval == 5 && !s.alertCooldown && s.isShown(.cpu))
        #expect(AppSettings(defaults: d).overviewOrder == OverviewPart.allCases)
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

    /// Installing needs checking: turning checks off turns installing off; turning them on leaves it.
    @Test func turningChecksOffTurnsInstallingOff() {
        #expect(UpdatesPane.switches(settingChecks: false, installs: true) == (false, false))
        #expect(UpdatesPane.switches(settingChecks: true, installs: true) == (true, true))
        #expect(UpdatesPane.switches(settingChecks: true, installs: false) == (true, false))
        #expect(UpdatesPane.flowHint(checks: false, installs: false).hasPrefix("Heron will not look for updates"))
        #expect(UpdatesPane.flowHint(checks: true, installs: true).contains("installs it the next time you quit"))
        #expect(UpdatesPane.flowHint(checks: true, installs: false).contains("asks before installing"))
    }

    /// "Up to date" only after a check that found nothing; otherwise when Heron last looked.
    @Test func theStatusLineClaimsUpToDateOnlyWhenACheckFoundNothing() {
        let now = Date()
        #expect(UpdatesPane.status(checking: true, lastCheck: now, foundNothing: true, now: now) == "Checking for updates…")
        #expect(UpdatesPane.status(checking: false, lastCheck: nil, foundNothing: false, now: now) == "Not checked yet")
        #expect(UpdatesPane.status(checking: false, lastCheck: now.addingTimeInterval(-5), foundNothing: true, now: now) == "Heron is up to date · checked just now")
        #expect(UpdatesPane.status(checking: false, lastCheck: now.addingTimeInterval(-5), foundNothing: false, now: now) == "Last checked just now")
        let morning = Calendar.current.startOfDay(for: now).addingTimeInterval(8 * 3600 + 45 * 60)
        let later = morning.addingTimeInterval(3600)
        #expect(
            UpdatesPane.status(checking: false, lastCheck: morning, foundNothing: true, now: later)
                == "Heron is up to date · checked today at \(morning.formatted(date: .omitted, time: .shortened))")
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
