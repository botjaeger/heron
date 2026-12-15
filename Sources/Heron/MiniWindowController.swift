import AppKit
import HeronCore
import HeronUI
import SwiftUI

/// The mini window: the tiles the user picked (`AppSettings.miniTiles`) in a small panel that
/// floats over other windows on every Space. `AppSettings.miniWindowShown` opens and closes it
/// (Settings › General, the menu bar item's menu, the popover's footer); `AppDelegate` applies it
/// after every sample. Drag it by its background; it remembers where it was.
@MainActor
final class MiniWindowController {
    private let monitor: Monitor
    private let settings: AppSettings
    private let services: AppServices
    private let ai: AIUsageService
    /// A clicked tile: the popover opens with that section's panel.
    var openPanel: (OverviewPart) -> Void = { _ in }
    private var window: MiniPanel?
    private let state = MiniState()
    /// Display changes, for the life of the app (the controller lives as long as Heron).
    private var screenObserver: (any NSObjectProtocol)?

    /// Privacy Mode (Settings › General): out of screen recordings and shared screens, like the popover.
    var privacy = false {
        didSet { if privacy != oldValue { window?.setPrivate(privacy) } }
    }

    init(monitor: Monitor, settings: AppSettings, services: AppServices, ai: AIUsageService) {
        self.monitor = monitor
        self.settings = settings
        self.services = services
        self.ai = ai
        // A display removed or rearranged: a window left where no screen is comes back to the
        // main screen's corner.
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepOnScreen() }
        }
    }

    private func keepOnScreen() {
        guard let window, !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) else { return }
        window.setFrameTopLeftPoint(Self.corner)
    }

    /// The first place: the top right corner of the main screen.
    private static var corner: NSPoint {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        return NSPoint(x: visible.maxX - MiniWindowView.width - 20, y: visible.maxY - 20)
    }

    var isVisible: Bool { window?.isVisible ?? false }

    /// Opens or closes the window to match the setting. Cheap: runs after every sample.
    func apply() {
        if settings.miniWindowShown, !isVisible { show() } else if !settings.miniWindowShown, isVisible { hide() }
    }

    private func show() {
        let panel = window ?? makeWindow()
        window = panel
        panel.setPrivate(privacy)
        panel.orderFrontRegardless()
    }

    /// Closing drops the SwiftUI view: an ordered-out window's view kept updating on every sample
    /// (`DetailPanelWindow.hide`).
    private func hide() {
        state.editing = false
        window?.orderOut(nil)
        window = nil
    }

    private func makeWindow() -> MiniPanel {
        let panel = MiniPanel()
        let root = MiniRoot(
            state: state, open: { [weak self] part in self?.openPanel(part) }, close: { [weak self] in self?.settings.miniWindowShown = false },
            // While editing, a drag on a tile reorders it: the window must not move with it.
            editingChanged: { [weak panel] editing in panel?.isMovableByWindowBackground = !editing },
            resized: { [weak panel] size in panel?.fit(size) }
        )
        .environment(monitor).environment(settings).environment(services).environment(ai)
        panel.host(AnyView(root))
        // Where it was last time; the first time, the top right corner of the main screen.
        if !panel.setFrameUsingName(MiniPanel.frameName) { panel.setFrameTopLeftPoint(Self.corner) }
        panel.setFrameAutosaveName(MiniPanel.frameName)
        window = panel
        keepOnScreen()  // saved on a display that is gone
        return panel
    }

    /// Smoke test: the window's frame, or "closed".
    var debugState: String {
        guard let window, window.isVisible else { return "closed" }
        return "\(Int(window.frame.width))x\(Int(window.frame.height)) private=\(window.sharingType == .none)"
    }
}

/// Whether the tiles are being edited; owned by the controller so closing the window ends editing.
@MainActor
@Observable
final class MiniState {
    var editing = false
}

/// Hosts `MiniWindowView` and reports its size, so the window follows its content.
private struct MiniRoot: View {
    @Bindable var state: MiniState
    var open: (OverviewPart) -> Void
    var close: () -> Void
    var editingChanged: (Bool) -> Void
    var resized: (CGSize) -> Void

    var body: some View {
        MiniWindowView(editing: $state.editing, open: open, close: close)
            .onGeometryChange(for: CGSize.self) {
                $0.size
            } action: {
                resized($0)
            }
            .onChange(of: state.editing) { _, editing in editingChanged(editing) }
    }
}

/// A borderless panel with the popover's material that floats on every Space. It can become key
/// (its buttons and drags work on the first click) without activating Heron.
private final class MiniPanel: NSPanel {
    static let frameName = "HeronMiniWindow"
    private let effect = NSVisualEffectView()

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: MiniWindowView.width, height: 120),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        setAccessibilityTitle("Heron mini window")
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        contentView = effect
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func host(_ view: AnyView) {
        let host = NSHostingView(rootView: view)
        host.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: effect.leadingAnchor), host.topAnchor.constraint(equalTo: effect.topAnchor),
        ])
        host.layoutSubtreeIfNeeded()
        fit(host.fittingSize)
    }

    /// The content's size, keeping the top left corner where it is (the window grows down).
    func fit(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let top = frame.maxY
        let new = NSRect(x: frame.minX, y: top - size.height, width: size.width, height: size.height)
        if new != frame { setFrame(new, display: true) }
    }
}
