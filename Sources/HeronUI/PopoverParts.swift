import AppKit
import HeronCore
import SwiftUI

// MARK: - Shared pieces

/// The charge as a bar in the battery's colour (red when low), with macOS's charge limit as a tick
/// and the part above it hatched.
struct ChargeMeter: View {
    var battery: BatteryReading
    var height: CGFloat = 8

    var body: some View {
        let low = Warnings.isLow(battery)
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.track)
                if let x = battery.chargeLimit.map({ w * CGFloat($0.unitClamped) }) {
                    Hatch().fill(Color.primary.opacity(0.1)).frame(width: max(0, w - x)).offset(x: x)
                }
                Rectangle().fill(low ? Theme.warning : Theme.battery).frame(width: w * CGFloat(battery.percent.unitClamped))
                if let x = battery.chargeLimit.map({ w * CGFloat($0.unitClamped) }) { Rectangle().fill(Color.primary).frame(width: 2).offset(x: x - 1) }
            }
            .clipShape(RoundedRectangle(cornerRadius: Paper.barRadius))
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Charge \(Format.percent(battery.percent))" + (battery.chargeLimit.map { ", limit \(Format.percent($0))" } ?? ""))
    }
}

/// Diagonal stripes, 3 points on and 3 off at 135°: the charge macOS keeps back above its limit.
struct Hatch: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            var x = rect.minX - rect.height
            while x < rect.maxX {
                p.move(to: CGPoint(x: x, y: rect.maxY)); p.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
                p.addLine(to: CGPoint(x: x + rect.height + 3, y: rect.minY)); p.addLine(to: CGPoint(x: x + 3, y: rect.maxY)); p.closeSubpath()
                x += 6
            }
        }
        .intersection(Path(rect))
    }
}

/// One wording for the battery state everywhere: "Charging · 2h 15m to full"; with a macOS charge
/// limit, "Charging to 80% · 2h 15m" and, once there on the adapter, "Held at 80% limit".
enum BatteryStatus {
    static func text(_ b: BatteryReading) -> String {
        if let limit = b.chargeLimit {
            let cap = Int((limit.unitClamped * 100).rounded())
            if b.isCharging { return "Charging to \(cap)%" + (b.minutesRemaining.map { " · \(Format.minutes($0))" } ?? "") }
            if b.onAC && Int((b.percent.unitClamped * 100).rounded()) >= cap { return "Held at \(cap)% limit" }
        }
        var parts: [String] = []
        if b.isCharging { parts.append("Charging") } else if b.onAC { parts.append("On power adapter") } else { parts.append("On battery") }
        if let m = b.minutesRemaining { parts.append(b.isCharging ? "\(Format.minutes(m)) to full" : "\(Format.minutes(m)) left") }
        return parts.joined(separator: " · ")
    }

    /// The same as a sentence, for the Heron window: "Held at the 80% limit", "Charging, 1h 10m to full".
    static func sentence(_ b: BatteryReading) -> String {
        text(b).replacingOccurrences(of: "Held at ", with: "Held at the ").replacingOccurrences(of: " · ", with: ", ")
    }
}

/// A panel's list of apps: a caption (and what 100% means), then each app's name and value over a
/// bar measured against the first.
struct ProcessList: View {
    struct Row {
        var name: String
        var value: String
        /// What the bar measures (CPU share, bytes); the first row's bar is full.
        var amount: Double
        /// The process the row is named after, for its icon.
        var pid: Int32?
    }
    var title: String
    var caption: String?
    var rows: [Row]
    var color: Color
    /// No readings yet (`Snapshot.awaitingReadings`): the list keeps the room of `reserved` rows
    /// and draws none (no placeholder text).
    var waiting = false
    private let reserved = 5

    var body: some View {
        // No apps and no readings on their way: no card (no placeholder).
        if !rows.isEmpty || waiting { card }
    }

    private var card: some View {
        Card(spacing: 4) {
            PanelCaption(text: title, trailing: caption)
            let top = max(rows.map(\.amount).max() ?? 0, 1e-9)
            VStack(spacing: 0) {
                if rows.isEmpty {
                    ForEach(0..<reserved, id: \.self) { _ in Color.clear.frame(height: Self.rowHeight) }
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    VStack(spacing: 4) {
                        HStack(alignment: .center, spacing: 8) {
                            ProcessIcon(pid: row.pid, name: row.name, size: 16)
                            Text(row.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(row.value).font(Theme.number(13, weight: .semibold)).fixedSize()
                        }
                        Meter(fraction: row.amount / top, color: color, height: 3)
                    }
                    .frame(height: Self.rowHeight)
                    .overlay(alignment: .top) { if i > 0 { DashedRule() } }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// "142%", "1,036%": a process's share of one core, so it passes 100% (`Format.percent` stops there).
    static func percent(_ cpu: Double) -> String { Int((max(0, cpu) * 100).rounded()).formatted(.number.locale(Locale(identifier: "en_US"))) + "%" }

    /// One row: the name line (the 16 pt icon), its bar and the room round them.
    static let rowHeight: CGFloat = 32
}

/// A process's icon: its app's icon (the running app by pid, else the app bundle it runs from),
/// else `DefaultProcessIcon`. Looked up once per process and kept (`ProcessIcons`).
struct ProcessIcon: View {
    var pid: Int32?
    var name: String
    var size: CGFloat

    var body: some View {
        if let pid, let image = ProcessIcons.icon(pid: pid, name: name) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true)
        } else {
            DefaultProcessIcon(size: size)
        }
    }
}

/// The icon of a process with none of its own: a graphite tile, corners a quarter of its size,
/// with a white terminal window.
struct DefaultProcessIcon: View {
    var size: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: size / 4).fill(Theme.processTile)
            .overlay(HeronIconView(.terminal, size: size * 0.62, weight: 2.4).foregroundStyle(.white))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Process icons, kept per pid (with the name, so a reused pid looks again).
@MainActor enum ProcessIcons {
    private static var cache: [Int32: (name: String, image: NSImage?)] = [:]
    /// How many lookups ran: a test proves the second ask for a pid is answered from the cache.
    private(set) static var lookups = 0

    static func icon(pid: Int32, name: String) -> NSImage? {
        if let known = cache[pid], known.name == name { return known.image }
        if cache.count > 256 { cache.removeAll() }
        lookups += 1
        let image = lookup(pid: pid)
        cache[pid] = (name, image)
        return image
    }

    /// The running app's icon, else its app bundle's; nil for a plain binary or XPC service.
    static func lookup(pid: Int32) -> NSImage? {
        if let app = NSRunningApplication(processIdentifier: pid), app.bundleURL?.pathExtension == "app", let icon = app.icon { return icon }
        guard let path = ProcessNaming.executablePath(pid: pid), let bundle = ProcessNaming.appBundle(path: path), bundle.hasSuffix(".app") else { return nil }
        return NSWorkspace.shared.icon(forFile: bundle)
    }
}

/// 0.342 → "34" (the "%" drawn separately, smaller).
func wholePercent(_ fraction: Double) -> String { "\(Int((fraction.unitClamped * 100).rounded()))" }

/// A temperature in the text colour, red from 90°.
@MainActor func temperatureText(_ celsius: Double, _ settings: AppSettings) -> Text {
    Text(Format.temperature(celsius, unit: settings.temperatureUnit)).font(Theme.number(12, weight: .semibold))
        .foregroundStyle(Warnings.color(celsius: celsius))
}

/// "Temperature ........ 79°", red from 90°.
@MainActor func temperatureRow(_ key: String, _ celsius: Double, _ settings: AppSettings) -> KeyValueRow {
    KeyValueRow(key: key, value: Format.temperature(celsius, unit: settings.temperatureUnit), valueColor: Warnings.color(celsius: celsius))
}

/// The memory card's content: the pressure in a ring, then what fills the memory, and swap.
struct MemorySummary: View {
    /// "36 GB": what the Mac came with is a whole number.
    static func installed(_ bytes: UInt64) -> String { Format.bytes(bytes).replacingOccurrences(of: ".0 ", with: " ") }

    var memory: MemoryReading?

    var body: some View {
        let m = memory
        HStack(alignment: .center, spacing: 18) {
            VStack(spacing: 4) {
                ZStack {
                    Circle().inset(by: 3).stroke(Theme.track, lineWidth: 6)
                    // No number from the kernel: the level word, in its colour, and no share drawn.
                    if let p = m?.pressurePercent {
                        Circle().inset(by: 3).trim(from: 0, to: CGFloat(p.unitClamped)).stroke(pressureColor(m?.pressure), lineWidth: 6).rotationEffect(.degrees(-90))
                    }
                    Text(m?.pressurePercent.map { "\(wholePercent($0))%" } ?? m?.pressure.rawValue.capitalized ?? "").font(Theme.number(14))
                        .foregroundStyle(pressureColor(m?.pressure)).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 8)
                }
                .frame(width: 58, height: 58)
                Text("Pressure").font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            .frame(width: 74)
            VStack(spacing: 2) {
                row("App", m?.app)
                row("Wired", m?.wired)
                row("Compressed", m?.compressed)
                row("Swap", m?.swapUsed)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func row(_ name: String, _ bytes: UInt64?) -> some View {
        HStack(spacing: 6) {
            Text(name).foregroundStyle(Theme.muted)
            Spacer(minLength: 4)
            Text(Format.bytes(bytes ?? 0)).font(Theme.number(12, weight: .semibold)).fixedSize()
        }
        .font(.system(size: 12)).lineLimit(1).frame(height: 16)
    }
}

/// The chart glyph's column at a row's right edge.
enum ChartGlyph {
    static let column: CGFloat = 16
}
