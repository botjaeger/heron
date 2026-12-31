import Foundation
import HeronCore
import Observation

/// Every user preference, stored in UserDefaults. `@Observable` makes the UI update when a value
/// changes; each property writes itself back to UserDefaults in `didSet`.
@MainActor
@Observable
public final class AppSettings {
    @ObservationIgnored private let defaults: UserDefaults

    public enum Appearance: String, CaseIterable, Codable { case system, light, dark }
    public enum GraphRange: Int, CaseIterable, Codable {
        case oneMinute = 60, tenMinutes = 600, oneHour = 3600, oneDay = 86_400
        public var label: String { [60: "1 min", 600: "10 min", 3600: "1 h", 86_400: "24 h"][rawValue]! }
        /// In full, for a pop-up and VoiceOver: "10 minutes".
        public var name: String { [60: "1 minute", 600: "10 minutes", 3600: "1 hour", 86_400: "24 hours"][rawValue]! }
        /// For the page header's picker: "10m".
        public var short: String { [60: "1m", 600: "10m", 3600: "1h", 86_400: "24h"][rawValue]! }
    }
    public enum SensorChoice: String, CaseIterable, Codable { case hottest, cpu, gpu, ssd }

    // General
    public var appearance: Appearance { didSet { save(appearance.rawValue, "appearance") } }
    public var temperatureUnit: Format.TemperatureUnit { didSet { save(temperatureUnit.rawValue, "temperatureUnit") } }
    public var interval: Double { didSet { save(interval, "interval") } }
    public var slowOnLowBattery: Bool { didSet { save(slowOnLowBattery, "slowOnLowBattery") } }

    // Menu bar
    public var menuItems: [MenuItemConfig] { didSet { saveJSON(menuItems, "menuItems") } }
    /// The Heron icon before the metrics. With no metric shown it is drawn anyway (see `showsIcon`).
    public var showIcon: Bool { didSet { save(showIcon, "showIcon") } }
    public var colourMode: MenuBarColour { didSet { save(colourMode.rawValue, "colourMode") } }
    public var spacing: MenuBarSpacing { didSet { save(spacing.rawValue, "spacing") } }
    /// Values turn red when `Warnings` says so: hot, critical memory pressure, a nearly full drive, a low battery.
    public var warnRed: Bool { didSet { save(warnRed, "warnRed") } }
    /// Where a value's label sits: beside it ("CPU 18%") or small, stacked above it.
    public var menuLabelPlacement: MenuLabelPlacement { didSet { save(menuLabelPlacement.rawValue, "menuLabelPlacement") } }

    /// The drives the Disk item shows, each as its own item, by path. Empty: the startup disk.
    public private(set) var menuDrives: [String] { didSet { save(menuDrives, "menuDrives") } }

    // Overview
    /// The drives turned on or off for the overview, by path. One that is not in it follows the
    /// default: on inside the Mac, off outside it.
    public private(set) var overviewDrives: [String: Bool] { didSet { saveJSON(overviewDrives, "overviewDrives") } }
    /// The overview's sections, top to bottom. Always every section exactly once.
    public private(set) var overviewOrder: [OverviewPart] { didSet { save(overviewOrder.map(\.rawValue), "overviewOrder") } }
    /// Cards left out of the dropdown. Never all of them. The Overview page has its own list, `hiddenTiles`.
    public private(set) var hiddenSections: Set<OverviewPart> { didSet { save(OverviewPart.allCases.filter(hiddenSections.contains).map(\.rawValue), "hiddenSections") } }
    /// Tiles left out of the Overview page (its Edit). Never all of them.
    public private(set) var hiddenTiles: Set<OverviewPart> { didSet { save(OverviewPart.allCases.filter(hiddenTiles.contains).map(\.rawValue), "hiddenTiles") } }
    /// The Fans tile, which is no section of the dropdown: the section it follows on the Overview
    /// page ("" is first of all), and whether it is left out.
    public private(set) var fansTileAfter: String { didSet { save(fansTileAfter, "fansTileAfter") } }
    public var fansTileHidden: Bool { didSet { save(fansTileHidden, "fansTileHidden") } }
    /// The Heron window without its sidebar (View › Hide Sidebar).
    public var sidebarHidden: Bool { didSet { save(sidebarHidden, "sidebarHidden") } }

    // Modules
    public var graphRange: GraphRange { didSet { save(graphRange.rawValue, "graphRange") } }
    /// The CPU panel's top processes by CPU.
    public var showCPUProcesses: Bool { didSet { save(showCPUProcesses, "showCPUProcesses") } }
    /// The Memory panel's top processes by memory.
    public var showMemoryProcesses: Bool { didSet { save(showMemoryProcesses, "showMemoryProcesses") } }
    public var showCores: Bool { didSet { save(showCores, "showCores") } }
    public var networkInBits: Bool { didSet { save(networkInBits, "networkInBits") } }
    public var showPublicIP: Bool { didSet { save(showPublicIP, "showPublicIP") } }
    public var hideDiskImages: Bool { didSet { save(hideDiskImages, "hideDiskImages") } }
    public var hideUnknownSensors: Bool { didSet { save(hideUnknownSensors, "hideUnknownSensors") } }
    /// The temperatures on the overview's Sensors card, in order: one to `SensorCardItem.limit`.
    public var sensorCard: [SensorCardItem] { didSet { save(sensorCard.map(\.rawValue), "sensorCard") } }
    /// The fan glyph and speed in the Sensors card's title row.
    public var sensorCardFans: Bool { didSet { save(sensorCardFans, "sensorCardFans") } }
    /// "Hottest · CPU 6" on the Sensors card. The menu bar never names the sensor: its tooltip does.
    public var nameHottest: Bool { didSet { save(nameHottest, "nameHottest") } }
    /// The sensor the menu bar temperature shows: the temperature item's variant (earlier versions
    /// stored it separately under "menuBarSensor").
    public var menuBarSensor: SensorChoice {
        get { style(of: .temperature).sensor ?? .hottest }
        set { setStyle(.temperature, MenuItemStyle(sensor: newValue)) }
    }

    // Alerts
    public var alertRules: [AlertRule] { didSet { saveJSON(alertRules, "alertRules") } }
    public var alertCooldown: Bool { didSet { save(alertCooldown, "alertCooldown") } }
    /// The last notifications Heron sent, newest first, at most `RecentAlert.limit` (Alerts › Recent).
    public private(set) var recentAlerts: [RecentAlert] { didSet { saveJSON(recentAlerts, "recentAlerts") } }

    // AI usage (accounts live in AIUsageService; these are how they show)
    public var aiUsage: AIUsageSettings { didSet { saveJSON(aiUsage, "aiUsage") } }

    // Updates
    public var betaUpdates: Bool { didSet { save(betaUpdates, "betaUpdates") } }

    // First run and changelog
    public var onboardingDone: Bool { didSet { save(onboardingDone, "onboardingDone") } }
    public var lastSeenVersion: String { didSet { save(lastSeenVersion, "lastSeenVersion") } }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func get<T>(_ key: String, _ fallback: T) -> T { defaults.object(forKey: key) as? T ?? fallback }
        func json<T: Decodable>(_ key: String, _ fallback: T) -> T {
            guard let data = defaults.data(forKey: key), let value = try? JSONDecoder().decode(T.self, from: data) else { return fallback }
            return value
        }
        appearance = Appearance(rawValue: get("appearance", "system")) ?? .system
        temperatureUnit = Format.TemperatureUnit(rawValue: get("temperatureUnit", "celsius")) ?? .celsius
        // Only the intervals the picker offers; anything else (0.5 s of earlier versions, hand-edited
        // defaults) becomes 1 s.
        interval = Self.intervals.contains(get("interval", 1.0)) ? get("interval", 1.0) : 1.0
        slowOnLowBattery = get("slowOnLowBattery", true)
        // Styles of earlier versions become the variant that shows the same thing; the menu bar
        // sensor, stored on its own before, becomes the temperature item's variant.
        let storedSensor = defaults.string(forKey: "menuBarSensor").flatMap(SensorChoice.init(rawValue:))
        let loadedItems = MenuItemConfig.merged(json("menuItems", MenuItemConfig.defaults))
        // The global "Labels on bars" / "Labels on values" switches of earlier versions became each
        // item's own label: off turns the label off for every item whose look it covered.
        let barLabels = defaults.object(forKey: "barLabels") as? Bool ?? true
        let valueLabels = defaults.object(forKey: "valueLabels") as? Bool ?? true
        menuItems = loadedItems.map { item in
            let style = item.kind.variant(for: item.style, sensor: storedSensor)
            var label = item.label
            switch item.kind.label(of: style) {
            case .bar? where !barLabels: label = false
            case .tag? where !valueLabels: label = false
            default: break
            }
            return MenuItemConfig(kind: item.kind, enabled: item.enabled, style: style, label: label)
        }
        showIcon = get("showIcon", true)
        colourMode = MenuBarColour(rawValue: get("colourMode", "monochrome")) ?? .monochrome
        spacing = MenuBarSpacing(rawValue: get("spacing", "regular")) ?? .regular
        warnRed = get("warnRed", true)
        menuLabelPlacement = MenuLabelPlacement(rawValue: get("menuLabelPlacement", "beside")) ?? .beside
        menuDrives = get("menuDrives", [String]())
        overviewDrives = json("overviewDrives", [String: Bool]())
        overviewOrder = OverviewPart.ordered(get("overviewOrder", [String]()))
        // A dropdown or a page with every section hidden would be empty: show them all again.
        func hidden(_ key: String) -> Set<OverviewPart> {
            let parts = Set(get(key, [String]()).compactMap(OverviewPart.init(rawValue:)))
            return parts.count < OverviewPart.allCases.count ? parts : []
        }
        hiddenSections = hidden("hiddenSections")
        hiddenTiles = hidden("hiddenTiles")
        fansTileAfter = get("fansTileAfter", OverviewPart.sensors.rawValue)
        fansTileHidden = get("fansTileHidden", false)
        sidebarHidden = get("sidebarHidden", false)
        graphRange = GraphRange(rawValue: get("graphRange", 600)) ?? .tenMinutes
        // One "showTopProcesses" switch of earlier versions became one per panel: both start from it.
        let legacyTop = defaults.object(forKey: "showTopProcesses") as? Bool
        showCPUProcesses = get("showCPUProcesses", legacyTop ?? true)
        showMemoryProcesses = get("showMemoryProcesses", legacyTop ?? true)
        if legacyTop != nil {
            if defaults.object(forKey: "showCPUProcesses") == nil { defaults.set(legacyTop, forKey: "showCPUProcesses") }
            if defaults.object(forKey: "showMemoryProcesses") == nil { defaults.set(legacyTop, forKey: "showMemoryProcesses") }
        }
        showCores = get("showCores", true)
        networkInBits = get("networkInBits", false)
        showPublicIP = get("showPublicIP", false)
        hideDiskImages = get("hideDiskImages", true)
        hideUnknownSensors = get("hideUnknownSensors", true)
        sensorCard = SensorCardItem.cleaned(get("sensorCard", [String]()))
        sensorCardFans = get("sensorCardFans", true)
        nameHottest = get("nameHottest", false)
        alertRules = json("alertRules", AlertRule.defaults)
        alertCooldown = get("alertCooldown", true)
        recentAlerts = Array(json("recentAlerts", [RecentAlert]()).prefix(RecentAlert.limit))
        aiUsage = json("aiUsage", AIUsageSettings())
        betaUpdates = get("betaUpdates", false)
        onboardingDone = get("onboardingDone", false)
        lastSeenVersion = get("lastSeenVersion", "")
        // Settings of features that no longer exist (fan control, separate menu bar items).
        for key in Self.retiredKeys { defaults.removeObject(forKey: key) }
        // Keep a migration: "menuBarSensor", "barLabels" and "valueLabels" are gone after this launch.
        if menuItems != loadedItems { saveJSON(menuItems, "menuItems") }
    }

    /// Back to factory settings.
    public func reset() {
        // Forget every stored preference except first-run state, then read the defaults back.
        let keep: Set<String> = ["onboardingDone", "lastSeenVersion"]
        for key in Self.keys where !keep.contains(key) { defaults.removeObject(forKey: key) }
        let fresh = AppSettings(defaults: defaults)
        appearance = fresh.appearance; temperatureUnit = fresh.temperatureUnit; interval = fresh.interval
        slowOnLowBattery = fresh.slowOnLowBattery; menuItems = fresh.menuItems
        showIcon = fresh.showIcon; colourMode = fresh.colourMode; spacing = fresh.spacing; warnRed = fresh.warnRed
        menuLabelPlacement = fresh.menuLabelPlacement; menuDrives = fresh.menuDrives; overviewDrives = fresh.overviewDrives
        overviewOrder = fresh.overviewOrder; hiddenSections = fresh.hiddenSections; hiddenTiles = fresh.hiddenTiles
        fansTileAfter = fresh.fansTileAfter; fansTileHidden = fresh.fansTileHidden; sidebarHidden = fresh.sidebarHidden
        graphRange = fresh.graphRange; showCPUProcesses = fresh.showCPUProcesses; showMemoryProcesses = fresh.showMemoryProcesses; showCores = fresh.showCores
        networkInBits = fresh.networkInBits
        showPublicIP = fresh.showPublicIP; hideDiskImages = fresh.hideDiskImages; hideUnknownSensors = fresh.hideUnknownSensors
        sensorCard = fresh.sensorCard; sensorCardFans = fresh.sensorCardFans; nameHottest = fresh.nameHottest
        alertRules = fresh.alertRules; alertCooldown = fresh.alertCooldown; recentAlerts = fresh.recentAlerts; betaUpdates = fresh.betaUpdates
        aiUsage = fresh.aiUsage
    }

    /// Notes a notification Heron just sent, for Alerts › Recent: newest first, the oldest past
    /// `RecentAlert.limit` dropped.
    public func recordAlert(title: String, body: String, at date: Date = Date()) {
        recentAlerts = Array(([RecentAlert(title: title, body: body, date: date)] + recentAlerts).prefix(RecentAlert.limit))
    }

    /// Alerts › Recent's Clear.
    public func clearRecentAlerts() { recentAlerts = [] }

    /// Edit Overview › Restore Defaults: which tiles show and their order (the dropdown's too) back
    /// as Heron ships them; the rest stays.
    public func restoreOverviewDefaults() {
        for key in HeronPage.overviewKeys { defaults.removeObject(forKey: key) }
        let fresh = AppSettings(defaults: defaults)
        overviewOrder = fresh.overviewOrder; hiddenTiles = fresh.hiddenTiles
        fansTileAfter = fresh.fansTileAfter; fansTileHidden = fresh.fansTileHidden
    }

    /// Sampling intervals offered by Settings › General's Update every (D4).
    public static let intervals: [Double] = [1, 2, 5, 60]

    /// An interval as Update every names it: "1 second", "5 seconds", "1 minute".
    public static func intervalLabel(_ value: Double) -> String {
        if value >= 60, value.truncatingRemainder(dividingBy: 60) == 0 { return value == 60 ? "1 minute" : "\(Int(value / 60)) minutes" }
        return (value == value.rounded() ? String(Int(value)) : String(value)) + (value == 1 ? " second" : " seconds")
    }

    static let keys = [
        "appearance", "temperatureUnit", "interval", "slowOnLowBattery", "menuItems",
        "showIcon", "colourMode", "spacing", "warnRed", "menuLabelPlacement", "menuDrives", "overviewDrives", "overviewOrder", "hiddenSections", "hiddenTiles",
        "fansTileAfter", "fansTileHidden", "sidebarHidden", "graphRange",
        "showCPUProcesses", "showMemoryProcesses", "showCores", "networkInBits", "showPublicIP", "hideDiskImages", "hideUnknownSensors",
        "sensorCard", "sensorCardFans", "nameHottest", "alertRules", "alertCooldown", "recentAlerts", "aiUsage", "betaUpdates", "onboardingDone", "lastSeenVersion",
    ]

    /// Stored by earlier versions; removed at launch. "menuBarSensor" became the temperature item's
    /// variant; "barLabels" and "valueLabels" became each item's own label; "showTopProcesses" became
    /// "showCPUProcesses" and "showMemoryProcesses"; "cardStyles" went when every overview card got one
    /// look, "copyPicture" with the panels' picture button (Heron Paper), "miniWindowShown" and
    /// "miniTiles" with the mini window.
    static let retiredKeys = [
        "combineItems", "fanMode", "fanCurve", "fanRiskAccepted", "menuBarSensor", "barLabels", "valueLabels", "showTopProcesses", "cardStyles", "copyPicture",
        "miniWindowShown", "miniTiles",
    ]

    private func save(_ value: Any, _ key: String) { defaults.set(value, forKey: key) }
    private func saveJSON<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    public func isShown(_ kind: MenuItemKind) -> Bool { menuItems.first { $0.kind == kind }?.enabled ?? false }
    public func style(of kind: MenuItemKind) -> MenuItemStyle {
        let saved = menuItems.first { $0.kind == kind }?.style ?? kind.styles[0]
        return kind.styles.contains(saved) ? saved : kind.styles[0]
    }

    /// The metrics shown inside the Heron menu bar item, in order.
    public var shownItems: [MenuItemConfig] { menuItems.filter(\.enabled) }

    /// Whether the menu bar item draws the Heron icon: with nothing else shown, the icon is the item.
    public var showsIcon: Bool { showIcon || shownItems.isEmpty }

    public func isHidden(_ part: OverviewPart) -> Bool { hiddenSections.contains(part) }

    public func isTileHidden(_ part: OverviewPart) -> Bool { hiddenTiles.contains(part) }

    /// Hides or shows a card of the dropdown. The last visible card cannot be hidden; returns
    /// false when the change was refused.
    @discardableResult
    public func setHidden(_ part: OverviewPart, _ hidden: Bool) -> Bool {
        if !hidden { hiddenSections.remove(part); return true }
        guard hiddenSections.contains(part) || hiddenSections.count + 1 < OverviewPart.allCases.count else { return false }
        hiddenSections.insert(part)
        return true
    }

    /// The same for a tile of the Overview page.
    @discardableResult
    public func setTileHidden(_ part: OverviewPart, _ hidden: Bool) -> Bool {
        if !hidden { hiddenTiles.remove(part); return true }
        guard hiddenTiles.contains(part) || hiddenTiles.count + 1 < OverviewPart.allCases.count else { return false }
        hiddenTiles.insert(part)
        return true
    }

    /// Shows or hides a drive on the overview's Disk card. One that is nearly full shows anyway.
    public func setDriveInOverview(_ volume: VolumeReading, _ shown: Bool) { overviewDrives[volume.path] = shown }

    /// Whether the menu bar's Disk item shows the drive: chosen, or the startup disk when none is.
    public func isDriveInMenuBar(_ volume: VolumeReading) -> Bool { menuDrives.isEmpty ? volume.isRoot : menuDrives.contains(volume.path) }

    /// Puts a drive in the menu bar or takes it away. With none left the startup disk shows again.
    public func setDriveInMenuBar(_ volume: VolumeReading, _ shown: Bool, among volumes: [VolumeReading]) {
        let chosen = volumes.filter { $0.path == volume.path ? shown : isDriveInMenuBar($0) }
        // The startup disk alone is the default, with the label it has always had.
        menuDrives = chosen.allSatisfy(\.isRoot) ? [] : chosen.map(\.path)
    }

    /// Sets the overview order; duplicates are dropped and missing sections added at the end.
    public func setOverviewOrder(_ order: [OverviewPart]) { overviewOrder = OverviewPart.ordered(order.map(\.rawValue)) }

    /// The Overview page's tiles in order, hidden ones included: every section, and Fans after the
    /// section it follows.
    public var tileOrder: [OverviewTile] {
        var tiles = overviewOrder.map(OverviewTile.part)
        tiles.insert(.fans, at: overviewOrder.firstIndex { $0.rawValue == fansTileAfter }.map { $0 + 1 } ?? 0)
        return tiles
    }

    /// Sets that order; the dropdown's cards follow it.
    public func setTileOrder(_ order: [OverviewTile]) {
        setOverviewOrder(order.compactMap(\.part))
        fansTileAfter = order.firstIndex(of: .fans).flatMap { $0 > 0 ? order[$0 - 1].part?.rawValue : nil } ?? ""
    }

    public func isTileHidden(_ tile: OverviewTile) -> Bool { tile.part.map { isTileHidden($0) } ?? fansTileHidden }

    public func setShown(_ kind: MenuItemKind, _ shown: Bool) {
        guard let i = menuItems.firstIndex(where: { $0.kind == kind }) else { return }
        menuItems[i].enabled = shown
    }

    public func setStyle(_ kind: MenuItemKind, _ style: MenuItemStyle) {
        guard let i = menuItems.firstIndex(where: { $0.kind == kind }) else { return }
        menuItems[i].style = style
    }

    /// The item's own label ("CPU" over its bar, "CPU" before "34%"). Only drawn by looks that have one.
    public func showsLabel(_ kind: MenuItemKind) -> Bool { menuItems.first { $0.kind == kind }?.label ?? true }

    public func setLabel(_ kind: MenuItemKind, _ shown: Bool) {
        guard let i = menuItems.firstIndex(where: { $0.kind == kind }) else { return }
        menuItems[i].label = shown
    }

    /// Moves an item onto another's place in the menu bar order (Settings › Menu Bar, drag or ⌥⌘↑ ↓).
    public func moveItem(_ kind: MenuItemKind, onto target: MenuItemKind) {
        let order = OverviewArrange.move(menuItems.map(\.kind), kind, onto: target)
        menuItems = order.compactMap { k in menuItems.first { $0.kind == k } }
    }
}

public enum MenuItemKind: String, Codable, CaseIterable, Identifiable, Sendable {
    /// `ai`: AI plan usage (Claude, ChatGPT, OpenCode, Antigravity limits), drawn from `AIUsageService`.
    case cpu, temperature, network, memory, gpu, disk, fans, battery, ai
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .cpu: return "CPU"
        case .temperature: return "Temperature"
        case .network: return "Network"
        case .memory: return "Memory"
        case .gpu: return "GPU"
        case .disk: return "Disk"
        case .fans: return "Fans"
        case .battery: return "Battery"
        case .ai: return "AI Usage"
        }
    }
    public var color: MetricColor {
        switch self {
        case .cpu: return .cpu
        case .gpu: return .gpu
        case .memory, .battery: return .memory
        case .network: return .network
        // Red means attention only: a normal temperature is drawn in the plain ink, also with
        // metric colours. `MenuBarSegment.isWarning` turns it red when it is too hot.
        // AI limits are orange or red by severity (`AIMenuBarItem`), else the plain ink.
        case .temperature, .disk, .fans, .ai: return .neutral
        }
    }

    /// What kind of label a look has: a word over the bar, a tag before the value, or none
    /// (graph, gauge, "351 GB free", "2,779 rpm", network, battery).
    public enum LabelKind: Sendable { case bar, tag }

    public func label(of style: MenuItemStyle) -> LabelKind? {
        switch (self, variant(for: style)) {
        case (.cpu, .bar), (.gpu, .bar), (.memory, .bar), (.disk, .bar): return .bar
        case (.cpu, .text), (.gpu, .text), (.memory, .text), (.memory, .pressure), (.temperature, _), (.disk, .percent), (.fans, .percent): return .tag
        default: return nil
        }
    }
    /// What this item can show; the first is the default. Every variant says what its number is.
    public var styles: [MenuItemStyle] {
        switch self {
        case .cpu, .gpu: return [.bar, .text, .graph, .gauge]
        case .memory: return [.bar, .text, .usedGB, .freeGB, .pressure, .graph, .gauge]
        case .disk: return [.free, .used, .percent, .bar]
        case .temperature: return [.hottest, .cpu, .gpu, .ssd]
        case .network: return [.both, .down, .up, .graph]
        case .fans: return [.rpm, .percent]
        case .battery: return [.both, .icon, .percent]
        // One look: which limits it shows is set in Settings › Menu Bar › AI usage (`AIUsageSettings`).
        case .ai: return [.text]
        }
    }

    /// The name of a look in Settings › Menu Bar › Style in menu bar.
    public func title(of style: MenuItemStyle) -> String {
        switch (self, style) {
        case (.ai, _): return "Limits"
        case (_, .text): return "Percent"
        case (.memory, .usedGB): return "Used"
        case (.memory, .freeGB): return "Available"
        case (.network, .both): return "Both"
        case (.network, .down): return "Download"
        case (.network, .up): return "Upload"
        case (.disk, .free): return "Free Space"
        case (.disk, .used): return "Used Space"
        case (.fans, .rpm): return "Speed"
        case (.fans, .percent): return "Percent of Maximum"
        case (.battery, .both): return "Icon and Percent"
        case (.temperature, .hottest): return "Hottest Sensor"
        case (.temperature, .cpu), (.temperature, .gpu), (.temperature, .ssd): return style.rawValue.uppercased()
        default: return style.title
        }
    }

    /// The variant a stored style becomes. Styles of earlier versions map to what they showed
    /// (battery "bar" was the icon, "text" the icon and %; temperature "text" showed the separately
    /// stored sensor, CPU by default); a style this item does not offer falls back to the default.
    /// `sensor`: the retired "menuBarSensor" value, when one is still stored.
    func variant(for stored: MenuItemStyle, sensor: AppSettings.SensorChoice? = nil) -> MenuItemStyle {
        switch (self, stored, sensor) {
        case (.temperature, _, let sensor?): return MenuItemStyle(sensor: sensor)
        case (.temperature, .text, nil): return .cpu
        case (.battery, .bar, _): return .icon
        case (.battery, .text, _): return .both
        default: return styles.contains(stored) ? stored : styles[0]
        }
    }
}

/// What a menu bar item shows (its "variant"). `MenuItemKind.styles` lists each kind's own.
public enum MenuItemStyle: String, Codable, CaseIterable, Sendable {
    /// `bar`: a small label over a horizontal meter ("CPU" over ▭).
    case bar, text, graph, gauge
    /// Memory: "27.6 GB used", "8.4 GB available" (free + cached), "Pressure 61%".
    case usedGB = "usedgb", freeGB = "freegb", pressure
    /// Disk: "351 GB free", "644 GB used"; disk and fans: "DISK 65%", "FAN 37%".
    case free, used, percent
    /// Temperature: which sensor.
    case hottest, cpu, gpu, ssd
    /// Network: "↑ / ↓" stacked, download, upload.
    case both, down, up
    /// Fans: "2,779 rpm". Battery: the battery icon.
    case rpm, icon
    public var title: String { rawValue.capitalized }

    /// The temperature variant for a sensor, and back.
    public init(sensor: AppSettings.SensorChoice) {
        switch sensor {
        case .hottest: self = .hottest
        case .cpu: self = .cpu
        case .gpu: self = .gpu
        case .ssd: self = .ssd
        }
    }
    public var sensor: AppSettings.SensorChoice? {
        switch self {
        case .hottest: return .hottest
        case .cpu: return .cpu
        case .gpu: return .gpu
        case .ssd: return .ssd
        default: return nil
        }
    }
}

public struct MenuItemConfig: Codable, Equatable, Identifiable, Sendable {
    public var kind: MenuItemKind
    public var enabled: Bool
    public var style: MenuItemStyle
    /// The item's label ("CPU" over the bar, "CPU" before "34%"), for looks that have one (`MenuItemKind.label(of:)`).
    public var label: Bool
    public var id: String { kind.rawValue }

    public init(kind: MenuItemKind, enabled: Bool, style: MenuItemStyle, label: Bool = true) {
        self.kind = kind; self.enabled = enabled; self.style = style; self.label = label
    }

    /// A stored style this version does not know (hand-edited, or from a newer version) becomes
    /// the item's default instead of throwing away every saved item. Items saved before labels
    /// were per item have no `label`: on (the global switches are migrated in `AppSettings.init`).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(MenuItemKind.self, forKey: .kind)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        style = (try? c.decode(MenuItemStyle.self, forKey: .style)) ?? kind.styles[0]
        label = (try? c.decodeIfPresent(Bool.self, forKey: .label)) ?? true
    }

    /// Heron has ONE menu bar item. By default it is the Heron icon alone; each enabled
    /// metric is drawn inside that item, after the icon, in this order.
    public static let defaults: [MenuItemConfig] = [
        .init(kind: .cpu, enabled: false, style: .bar),
        .init(kind: .gpu, enabled: false, style: .bar),
        .init(kind: .memory, enabled: false, style: .bar),
        .init(kind: .temperature, enabled: false, style: .hottest),
        .init(kind: .network, enabled: false, style: .both),
        .init(kind: .disk, enabled: false, style: .free),
        .init(kind: .fans, enabled: false, style: .rpm),
        .init(kind: .battery, enabled: false, style: .both),
        .init(kind: .ai, enabled: false, style: .text),
    ]

    /// Keeps saved order and adds any item kinds introduced by a newer version.
    static func merged(_ saved: [MenuItemConfig]) -> [MenuItemConfig] {
        var seen = Set<MenuItemKind>()
        // One entry per kind: a duplicate would create two status items and two rows in Settings.
        var result = saved.filter { seen.insert($0.kind).inserted }
        for item in defaults where !result.contains(where: { $0.kind == item.kind }) { result.append(item) }
        return result
    }
}

/// A temperature the overview's Sensors card can show (Settings › Menu Bar › Dropdown).
/// "Hottest" is the hottest named sensor, the menu bar's ▲; the others are component averages.
public enum SensorCardItem: String, CaseIterable, Codable, Sendable {
    case hottest, cpu, gpu, ssd, battery, wireless, enclosure
    public var title: String {
        switch self {
        case .hottest: return "Hottest"
        case .cpu, .gpu, .ssd: return rawValue.uppercased()
        default: return rawValue.capitalized
        }
    }

    /// The card shows at most this many.
    public static let limit = 5
    public static let defaults: [SensorCardItem] = [.hottest, .cpu, .gpu]

    /// A stored list made whole: unknown names and repeats dropped, at most `limit`; an empty list
    /// becomes the default (the card keeps at least one temperature).
    static func cleaned(_ stored: [String]) -> [SensorCardItem] {
        var result: [SensorCardItem] = []
        for item in stored.compactMap(SensorCardItem.init(rawValue:)) where !result.contains(item) && result.count < limit { result.append(item) }
        return result.isEmpty ? defaults : result
    }

    /// Picks `item` (at the end, while fewer than `limit` are picked) or unpicks it (unless it is
    /// the last one left).
    public static func toggled(_ list: [SensorCardItem], _ item: SensorCardItem) -> [SensorCardItem] {
        if list.contains(item) { return list.count > 1 ? list.filter { $0 != item } : list }
        return list.count < limit ? list + [item] : list
    }
}

/// A section of the overview popover, in the order Edit overview gives. `ai`: AI plan usage, shown
/// only once an AI account exists (a stored order without it gets it appended, like any new part).
public enum OverviewPart: String, CaseIterable, Codable, Sendable, Identifiable {
    case cpu, gpu, memory, network, disk, ai, sensors, battery
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .cpu, .gpu: return rawValue.uppercased()
        case .ai: return "AI Usage"
        default: return rawValue.capitalized
        }
    }

    /// A stored order made whole: unknown names dropped, duplicates merged (first one wins),
    /// missing sections added at the end in default order.
    static func ordered(_ stored: [String]) -> [OverviewPart] {
        var result: [OverviewPart] = []
        for part in stored.compactMap(OverviewPart.init(rawValue:)) where !result.contains(part) { result.append(part) }
        return result + allCases.filter { !result.contains($0) }
    }
}

/// A tile of the Overview page: a section's, or Fans, which the dropdown shows on its Sensors card.
public enum OverviewTile: Hashable, Identifiable, Sendable {
    case part(OverviewPart), fans
    public var id: String { part?.rawValue ?? "fans" }
    public var part: OverviewPart? { if case .part(let part) = self { part } else { nil } }
}

/// Menu bar item colour: one ink like every other menu bar item, or each metric in its colour.
public enum MenuBarColour: String, CaseIterable, Codable, Sendable {
    case monochrome, metric
    public var title: String { self == .monochrome ? "Monochrome" : "Metric Colors" }
}

/// Where a menu bar value's label sits: beside it, or small and stacked above it (same width kept).
public enum MenuLabelPlacement: String, CaseIterable, Codable, Sendable {
    case beside, above
    public var title: String { self == .beside ? "Beside the Value" : "Above the Value" }
}

/// Space between the parts of the menu bar item.
public enum MenuBarSpacing: String, CaseIterable, Codable, Sendable {
    case compact, regular, wide
    public var title: String { rawValue.capitalized }
    public var gap: CGFloat {
        switch self {
        case .compact: return 5
        case .regular: return 10
        case .wide: return 16
        }
    }
}

public enum PopoverKind: String, CaseIterable, Identifiable {
    /// `ai`: the AI usage panel (the overview part of the same name).
    case overview, cpu, gpu, memory, disk, network, sensors, battery, ai
    public var id: String { rawValue }

    /// Page heading.
    public var title: String {
        switch self {
        case .overview: return "Heron"
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "Memory"
        case .disk: return "Disk"
        case .network: return "Network"
        case .sensors: return "Sensors"
        case .battery: return "Battery"
        case .ai: return "AI Usage"
        }
    }
}

/// A notification Heron sent: what it said and when (Alerts › Recent).
public struct RecentAlert: Codable, Equatable, Hashable, Sendable {
    public var title: String
    public var body: String
    public var date: Date
    public init(title: String, body: String, date: Date) { self.title = title; self.body = body; self.date = date }
    /// How many Alerts › Recent keeps.
    public static let limit = 20
}
