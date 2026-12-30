import AppKit
import HeronCore
import HeronUI
import SwiftUI

/// Opens and reuses the app's windows: Settings (which holds About and What's New), Welcome, the update window.
@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    private let monitor: Monitor
    private let settings: AppSettings
    private let services: AppServices
    private let ai: AIUsageService
    private var windows: [String: NSWindow] = [:]
    /// Privacy Mode: Settings lists account e-mail addresses, so every window Heron opens stays out
    /// of screenshots, recordings and shared screens, as the popover and its panels do
    /// (`StatusBarController.privacy`).
    var privacy = false {
        didSet { if privacy != oldValue { for window in windows.values { window.setPrivate(privacy) } } }
    }

    init(monitor: Monitor, settings: AppSettings, services: AppServices, ai: AIUsageService) {
        self.monitor = monitor
        self.settings = settings
        self.services = services
        self.ai = ai
        super.init()
        // A sheet is a window of its own and does not take its parent's sharing type: the Add
        // account sheet on Settings showed in recordings with Privacy Mode on (smoke, 2026-11-26).
        // Every Heron window's sheet follows its parent, the popover's panels' too.
        NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: nil, queue: .main) { note in
            let parent = note.object as? NSWindow
            MainActor.assumeIsolated {
                // The sheet is attached right after this notification.
                DispatchQueue.main.async { if let parent { parent.setPrivate(parent.sharingType == .none) } }
            }
        }
        // A display removed or made smaller while the Heron window is open: it shrinks to what
        // the screen now holds (it opened at a size taken from the screen's `visibleFrame`).
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.fitHeronWindow() }
        }
    }

    private func fitHeronWindow() {
        guard let window = windows["settings"], !window.styleMask.contains(.fullScreen), let screen = window.screen ?? NSScreen.main else { return }
        let fit = screen.visibleFrame.size
        let size = window.contentRect(forFrameRect: window.frame).size
        if size.width > fit.width || size.height > fit.height {
            window.setContentSize(CGSize(width: min(size.width, fit.width), height: min(size.height, fit.height)))
            window.center()
        }
    }

    func showSettings(_ route: SettingsRoute = SettingsRoute(.general)) {
        // Open already: it goes to the page, keeping its size and place.
        if windows["settings"] != nil { services.go(to: route) }
        // Resizable from `SettingsView.size` up, to full screen; it opens at `comfortableSize` (the
        // mockup's window) and the pages follow the width. Long pages scroll.
        // The Heron window (D8): Overview, the hardware pages and Settings in one window.
        show("settings", title: SettingsView.windowTitle, sidebar: true) { SettingsView(route: route) }
    }

    func showOnboarding() { show("onboarding", title: "Welcome to Heron", untitled: true) { OnboardingView() } }
    func closeOnboarding() { windows["onboarding"]?.close() }
    /// What's New and About open in Settings (Updates › What's New, About in the pane's place):
    /// windows of their own stayed open after Settings closed (2026-12-15).
    func showChangelog() { showSettings(.whatsNewPage) }
    func showAbout() { showSettings(.aboutPage) }
    func showUpdate() { show("update", title: "Update Heron") { UpdateView() } }
    func closeUpdate() { windows["update"]?.close() }

    /// `sidebar`: the content runs up under a transparent title bar (the Heron window, as in the design:
    /// the sidebar starts at the window's top edge, the traffic lights over it).
    /// `untitled`: the same title bar without the window's title (the first run and About draw
    /// their own heading under the traffic lights).
    private func show<V: View>(
        _ id: String, title: String, sidebar: Bool = false, untitled: Bool = false,
        @ViewBuilder content: () -> V
    ) {
        // Any window still in `windows` is open (closing removes it), even one not visible: Hide
        // Heron (⌘H) orders windows out, and a second copy made then stacked on the first.
        if let existing = windows[id] {
            if NSApp.isHidden { NSApp.unhide(nil) }
            if existing.isMiniaturized { existing.deminiaturize(nil) }
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let root = content().environment(monitor).environment(settings).environment(services).environment(ai)
        let controller = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: controller)
        window.title = title
        // Every window but the Heron window is a fixed size; content scrolls where it runs long.
        window.styleMask = [.titled, .closable]
        if sidebar || untitled {
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }
        if sidebar {
            window.styleMask.formUnion([.resizable, .miniaturizable])
            window.collectionBehavior.insert(.fullScreenPrimary)
            // An empty toolbar makes the title bar as tall as the sidebar's top band
            // (`WindowSidebar.band`), so the traffic lights sit in its middle.
            window.toolbar = NSToolbar()
            window.toolbarStyle = .unified
            window.contentMinSize = SettingsView.size
            window.setContentSize(SettingsView.openingSize(on: NSScreen.main?.visibleFrame.size))
        }
        window.isReleasedWhenClosed = false
        window.setPrivate(privacy)
        window.delegate = self
        window.center()
        windows[id] = window
        updatePolicy()
        // Menu bar apps are not active by default; activate so the window comes to the front.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
            let id = windows.first(where: { $0.value === window })?.key
        else { return }
        if id == "onboarding" && !settings.onboardingDone { settings.onboardingDone = true }
        // Closing the update window is "Later" (its own button closes it the same way).
        if id == "update" {
            windows[id] = nil
            services.laterUpdate()
        }
        // A closed window kept its SwiftUI view alive, and a hidden Settings on Menu Bar re-rendered
        // its previews on every sample. Every open builds a fresh window, so let this one go.
        windows[id] = nil
        DispatchQueue.main.async { window.contentViewController = nil }
        updatePolicy()
    }
}

extension NSWindow {
    /// Privacy Mode for this window and the sheet on it (a sheet is a window of its own):
    /// `sharingType` .none keeps them out of screenshots, recordings and shared screens.
    func setPrivate(_ on: Bool) {
        let type: NSWindow.SharingType = on ? .none : .readOnly
        for window in [self, attachedSheet].compactMap({ $0 }) where window.sharingType != type { window.sharingType = type }
    }
}

extension WindowManager {
    /// ⌘-Tab and the Dock list Heron while one of its windows is open, so the user can switch back
    /// to Settings, About or the update window; with none open Heron is menu bar only again.
    /// Deferred one turn: reopening Settings closes the old window first, and the icon would flicker.
    func updatePolicy() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let policy: NSApplication.ActivationPolicy = windows.isEmpty ? .accessory : .regular
            guard NSApp.activationPolicy() != policy else { return }
            NSApp.setActivationPolicy(policy)
            if policy == .regular { NSApp.activate(ignoringOtherApps: true) }
        }
    }
}
