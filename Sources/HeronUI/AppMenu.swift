import AppKit
import HeronCore

/// The app's main menu: shown while one of Heron's windows is open. AppKit also routes key
/// equivalents through it: without an Edit menu, ⌘C / ⌘V / ⌘A did nothing in the alert limit
/// field, and without a Close Window item ⌘W did not close the window.
@MainActor
public enum AppMenu {
    /// What the items do, kept here because a menu item holds its target weakly.
    private static var actions: AppMenuActions?

    /// Without `services` (tests) Heron's own items are greyed out; the system's work.
    public static func make(services: AppServices? = nil, settings: AppSettings? = nil, monitor: Monitor? = nil) -> NSMenu {
        let target = AppMenuActions(services: services, settings: settings, monitor: monitor)
        actions = target
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
        }
        func item(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            entry.keyEquivalentModifierMask = modifiers
            return entry
        }
        /// An item of Heron's own.
        func own(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
            let entry = item(title, action, key, modifiers)
            entry.target = target
            entry.tag = tag
            return entry
        }
        submenu(
            "Heron",
            [
                own("About Heron", #selector(AppMenuActions.about)),
                .separator(),
                own("Settings…", #selector(AppMenuActions.settingsPage), ","),
                own("Check for Updates…", #selector(AppMenuActions.updates)),
                .separator(),
                item("Hide Heron", #selector(NSApplication.hide(_:)), "h"),
                item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
                item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
                .separator(),
                item("Quit Heron", #selector(NSApplication.terminate(_:)), "q"),
            ])
        submenu(
            "File",
            [
                own("Add AI Account…", #selector(AppMenuActions.addAccount)),
                own("Add Alert Rule…", #selector(AppMenuActions.addRule)),
                .separator(),
                item("Close Window", #selector(NSWindow.performClose(_:)), "w"),
            ])
        submenu(
            "Edit",
            [
                item("Undo", Selector(("undo:")), "z"),
                item("Redo", Selector(("redo:")), "z", [.command, .shift]),
                .separator(),
                item("Cut", #selector(NSText.cut(_:)), "x"),
                item("Copy", #selector(NSText.copy(_:)), "c"),
                item("Paste", #selector(NSText.paste(_:)), "v"),
                item("Select All", #selector(NSText.selectAll(_:)), "a"),
                .separator(),
                own("Find", #selector(AppMenuActions.find), "f"),
            ])
        submenu(
            "View",
            HeronPage.viewMenu.enumerated().map { own($1.title, #selector(AppMenuActions.page(_:)), "\($0 + 1)", tag: $0) } + [
                .separator(),
                own("Edit Overview", #selector(AppMenuActions.editOverview)),
                .separator(),
                own("Hide Sidebar", #selector(AppMenuActions.sidebar), "s", [.command, .control]),
                .separator(),
                item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
            ])
        submenu(
            "Window",
            [
                item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
                item("Zoom", #selector(NSWindow.performZoom(_:))),
                .separator(),
                item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
            ])
        submenu(
            "Help",
            [
                own("Heron Help", #selector(AppMenuActions.help)),
                own("What’s New in Heron", #selector(AppMenuActions.whatsNew)),
                .separator(),
                own("Open Activity Monitor", #selector(AppMenuActions.activityMonitor)),
            ])
        return main
    }
}

/// The main menu's own items: each asks the app through `AppServices`, as the views do.
@MainActor
final class AppMenuActions: NSObject, NSMenuItemValidation {
    private let services: AppServices?
    private let settings: AppSettings?
    private let monitor: Monitor?

    init(services: AppServices?, settings: AppSettings?, monitor: Monitor?) {
        self.services = services; self.settings = settings; self.monitor = monitor
    }

    @objc func about() { services?.showAbout() }
    @objc func settingsPage() { services?.openSettings(SettingsRoute(.general)) }
    @objc func updates() {
        guard let services else { return }
        if services.update.waiting != nil { services.showUpdate() } else { services.checkForUpdates() }
    }
    @objc func addAccount() { services?.openSettings(.aiUsageAdd) }
    @objc func addRule() { services?.openSettings(.addRule) }
    @objc func find() { services?.findRequests += 1 }
    @objc func page(_ item: NSMenuItem) { services?.openSettings(.open(HeronPage.viewMenu[item.tag])) }
    @objc func editOverview() { services?.openSettings(.editOverview) }
    @objc func sidebar() { settings?.sidebarHidden.toggle() }
    @objc func help() { services?.openURL(AppServices.website) }
    @objc func whatsNew() { services?.showChangelog() }
    @objc func activityMonitor() { services?.openActivityMonitor() }

    /// Find and the sidebar need the Heron window in front; a page this Mac has no reading for is
    /// not in the menu, as in the sidebar.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let services else { return false }
        let inFront = NSApp.keyWindow?.title == SettingsView.windowTitle
        switch item.action {
        case #selector(find): return inFront
        case #selector(sidebar):
            item.title = settings?.sidebarHidden == true ? "Show Sidebar" : "Hide Sidebar"
            return inFront
        case #selector(updates):
            item.title = services.update.menuTitle
            return services.updaterAvailable
        case #selector(page(_:)):
            guard case .section(let part) = HeronPage.viewMenu[item.tag], let monitor else { return true }
            item.isHidden = !WindowSidebar.hardware(monitor.snapshot).contains(part)
            return !item.isHidden
        default: return true
        }
    }
}

/// The menu a right-click on Heron's menu bar item opens, ordered by use: Settings first, Quit last.
@MainActor
public enum StatusMenu {
    public enum Entry: CaseIterable, Sendable {
        case settings, activityMonitor, checkForUpdates, whatsNew, about, quit

        public var title: String {
            switch self {
            case .settings: return "Settings…"
            case .activityMonitor: return "Open Activity Monitor"
            case .checkForUpdates: return "Check for Updates…"
            case .whatsNew: return "What’s New"
            case .about: return "About Heron"
            case .quit: return "Quit Heron"
            }
        }

        /// The ⌘ shortcut shown beside it.
        public var key: String {
            switch self {
            case .settings: return ","
            case .quit: return "q"
            default: return ""
            }
        }
    }

    /// The entries in order; nil is a separator.
    public static let layout: [Entry?] = [.settings, .activityMonitor, nil, .checkForUpdates, .whatsNew, .about, nil, .quit]

    /// The menu, each entry sending its `action` to `target`. An entry whose action is nil is greyed
    /// out (Check for Updates… in a build without updates). While an update waits, Check for
    /// Updates… reads "Update to Heron 1.1.0…" with the icon's blue dot (`UpdateState.menuTitle`).
    public static func make(target: AnyObject, update: UpdateState = .idle, action: (Entry) -> Selector?) -> NSMenu {
        let menu = NSMenu()
        for entry in layout {
            guard let entry else { menu.addItem(.separator()); continue }
            let title =
                switch entry {
                case .checkForUpdates: update.menuTitle
                default: entry.title
                }
            let item = NSMenuItem(title: title, action: action(entry), keyEquivalent: entry.key)
            item.keyEquivalentModifierMask = .command
            item.target = target
            if entry == .checkForUpdates, update.waiting != nil { item.image = waitingDot }
            menu.addItem(item)
        }
        return menu
    }

    /// The blue dot of an update that waits: on the menu bar icon and beside its menu item.
    static let waitingDot: NSImage = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
        NSColor(hex: Theme.Palette.accent).setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
        return true
    }
}
