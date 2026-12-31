import HeronCore
import SwiftUI

/// When a value turns red. One home, so the menu bar, the overview, the panels and Settings agree:
/// a reading red in one place is red in every other (a guard test keeps the thresholds out of
/// every other file).
enum Warnings {
    /// Too hot, in °C (shown in the user's unit).
    static let hotCelsius = 90.0
    /// Under this much free space a drive is nearly full (the default "almost full" alert).
    static let nearlyFullBytes: UInt64 = 10_000_000_000

    static func isHot(_ celsius: Double) -> Bool { celsius >= hotCelsius }

    /// Over this share used, it is nearly full too.
    static let nearlyFullUsed = 0.95

    /// Over 95% used, or under 10 GB free, whichever comes first. Never a drive that cannot be written to.
    static func isNearlyFull(_ volume: VolumeReading) -> Bool {
        !volume.isReadOnly && (volume.usedFraction > nearlyFullUsed || volume.available < nearlyFullBytes)
    }

    /// Where a volume turns nearly full, as a share used: 95%, or earlier when 10 GB is less.
    static func nearlyFullFraction(total: UInt64) -> Double {
        guard total > 0 else { return nearlyFullUsed }
        // A volume under 10 GB is nearly full from the start: 0, never a negative share.
        return max(0, min(nearlyFullUsed, 1 - Double(nearlyFullBytes) / Double(total)))
    }

    /// Busy: at or over 90% load for the whole last minute (`Snapshot.cpuLowestLastMinute`). A
    /// moment at 100% is normal work; a minute without a let-up is worth a look.
    static let busyLoad = 0.9

    static func isBusy(lowestLastMinute: Double?) -> Bool { (lowestLastMinute ?? 0) >= busyLoad }

    /// Fans near full speed: on average at or over 90% of their maximum (`FanSummary.fraction`).
    static let fansNearMax = 0.9

    static func fansAtMax(_ fans: [Fan]) -> Bool { (FanSummary.fraction(fans) ?? 0) >= fansNearMax }

    /// Fans idling: stopped, or on average under 30% of their maximum (Apple silicon's fans rest
    /// near a fifth of it). Not a warning; the Heron window's fans card says Idle.
    static let fansIdleBelow = 0.3

    static func fansIdle(_ fans: [Fan]) -> Bool {
        guard let rpm = FanSummary.rpm(fans), rpm > 0 else { return true }
        return FanSummary.fraction(fans).map { $0 < fansIdleBelow } ?? false
    }

    /// Below 20% and running on the battery (macOS's own low-battery level).
    static let lowBattery = 0.2

    static func isLow(_ battery: BatteryReading) -> Bool { battery.present && !battery.onAC && battery.percent < lowBattery }

    /// A temperature's text colour: red when hot.
    static func color(celsius: Double) -> Color { isHot(celsius) ? Theme.warning : .primary }

    /// A volume's meter colour: the text colour, red when nearly full.
    static func color(volume: VolumeReading) -> Color { isNearlyFull(volume) ? Theme.warning : .primary }

    /// A limit reset that runs out within a week is shown amber: use it or lose it.
    static let resetSoon: TimeInterval = 7 * 86400

    static func isResetExpiringSoon(_ date: Date?, now: Date = Date()) -> Bool {
        guard let date else { return false }
        return date.timeIntervalSince(now) <= resetSoon
    }

    /// The full scale of a temperature's mini bar in the Sensors panel (a scale, not a warning).
    static let barScaleCelsius = 110.0
}
