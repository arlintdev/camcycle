import AppKit
import SwiftUI

/// Hosts the one settings window.
///
/// Built with AppKit rather than a SwiftUI `Settings` scene because an
/// `LSUIElement` app has no main menu to open that scene from, and bringing it
/// to the front from a status item menu is unreliable. Owning the `NSWindow`
/// makes "activate, then show" a plain two-liner, and keeping the controller
/// alive means the same window is reopened rather than a second one created.
final class SettingsWindowController: NSWindowController, NSWindowDelegate {

    private let model: AppModel

    /// Wide enough for the longest status line, narrow enough to read as a
    /// settings window. Height is the user's to change.
    private static let width: CGFloat = 520

    init(model: AppModel) {
        self.model = model

        let hosting = NSHostingController(rootView: SettingsView(model: model))
        // The window, not the SwiftUI content, decides the size; otherwise the
        // form's intrinsic size fights the user's resizing.
        hosting.sizingOptions = []

        let window = NSWindow(contentViewController: hosting)
        window.title = "CamCycle"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: Self.width, height: 700))
        window.contentMinSize = NSSize(width: Self.width, height: 360)
        window.contentMaxSize = NSSize(width: Self.width, height: CGFloat.greatestFiniteMagnitude)
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("CamCycleSettings")

        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SettingsWindowController is created in code")
    }

    /// Brings the window to the front, activating the app first: a menu bar
    /// app is never the active one when its menu is used, and an inactive
    /// app's windows stay behind everything else.
    func show() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: NSWindowDelegate

    /// The user may have just come back from System Settings.
    func windowDidBecomeKey(_ notification: Notification) {
        model.refreshEnvironment()
    }

    /// `show()` made this the active app; nothing undoes that when the window
    /// goes, and an agent app with no windows would then swallow every
    /// keystroke while another app's menu bar stays on screen. Hiding hands
    /// activation back to whatever the user was in before. The status item is
    /// unaffected, and the next `show()` activates and unhides again.
    func windowWillClose(_ notification: Notification) {
        NSApp.hide(nil)
    }
}
