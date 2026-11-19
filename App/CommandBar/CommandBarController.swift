import AppKit
import LatchkeeSecurity
import SwiftUI

/// The floating command bar (design item 40) and the global shortcut that
/// toggles it (design item 34).
///
/// The panel is non-activating: it takes the keyboard without making Latchkee
/// the active app, so after copying, the app you were in still has focus and
/// ⌘V pastes straight into it.
@MainActor
final class CommandBarController: NSObject, NSWindowDelegate {
    private let model: VaultModel
    private let hotKeys = HotKeyService()
    private var panel: CommandBarPanel?
    private var defaultsObserver: NSObjectProtocol?
    /// Opens (or re-opens) the main window; set by the main window's view.
    var openMainWindow: (() -> Void)?

    init(model: VaultModel) {
        self.model = model
        super.init()
        registerStoredHotKey()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.registerStoredHotKey() }
        }
    }

    var shortcutDisplay: String? { hotKeys.registered?.displayString }

    func toggle() {
        if let panel, panel.isVisible { close() } else { show() }
    }

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2,
                                         y: visible.maxY - visible.height / 4 - size.height))
        }
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard let panel else { return }
        // Clear first: ordering out resigns key, which calls back into close().
        self.panel = nil
        panel.delegate = nil
        panel.orderOut(nil)
        // Drop the view (and its query and results) rather than keep it hidden.
        panel.contentView = nil
    }

    func showMainWindow() {
        close()
        NSApp.activate()
        openMainWindow?()
    }

    // Closing when the panel loses key keeps it from lingering behind other apps.
    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    private func makePanel() -> CommandBarPanel {
        let panel = CommandBarPanel(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 380),
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
            backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.delegate = self
        let view = CommandBarView(close: { [weak self] in self?.close() },
                                  openMainWindow: { [weak self] in self?.showMainWindow() })
            .environment(model)
        panel.contentView = NSHostingView(rootView: view)
        return panel
    }

    private func registerStoredHotKey() {
        let wanted = HotKey.stored
        guard wanted != hotKeys.registered else { return }
        if let wanted {
            hotKeys.register(wanted) { [weak self] in self?.toggle() }
        } else {
            hotKeys.unregister()
        }
    }
}

/// A borderless panel that can take keyboard focus.
final class CommandBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Escape closes, like Spotlight.
    override func cancelOperation(_ sender: Any?) {
        (delegate as? CommandBarController)?.close()
    }
}
