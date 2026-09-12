import AppKit

/// The alerts the menus and the window both raise, kept in one place so the
/// two never word the same question differently.
///
/// Each one is a sheet on the main window when that window is showing — a
/// sheet inherits the window's appearance — and a modal alert otherwise,
/// which is what a status-item menu with no window needs.
enum Dialogs {

    /// Why game mode needs Accessibility, and the alternative that does not.
    static let accessibilityExplanation =
        "Full-screen games take over the keyboard, so the normal shortcuts never "
        + "reach CamCycle. Watching for them directly requires Accessibility "
        + "access, which lets CamCycle see keystrokes.\n\n"
        + "Turn CamCycle on in System Settings \u{25B8} Privacy & Security \u{25B8} "
        + "Accessibility, then turn this option on again.\n\n"
        + "If you would rather not grant that, set the game to Borderless window "
        + "mode instead \u{2014} the shortcuts work in that mode with no extra "
        + "permission."

    static let accessibilityTitle = "CamCycle needs Accessibility access"

    /// Shown after the system's own prompt, which says nothing about why.
    static func explainAccessibilityRequirement(in window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = accessibilityTitle
        alert.informativeText = accessibilityExplanation
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Open Accessibility Settings")
        alert.addButton(withTitle: "OK")
        present(alert, in: window) { response in
            if response == .alertFirstButtonReturn {
                SystemSettingsPane.openAccessibility()
            }
        }
    }

    static func confirmRemovingExtension(in window: NSWindow?, completion: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = "Remove the CamCycle camera extension?"
        alert.informativeText =
            "Apps will stop seeing “CamCycle” as a camera until you install it again."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        present(alert, in: window) { response in
            completion(response == .alertFirstButtonReturn)
        }
    }

    static func show(_ error: Error, in window: NSWindow?) {
        present(NSAlert(error: error), in: window) { _ in }
    }

    private static func present(
        _ alert: NSAlert, in window: NSWindow?, completion: @escaping (NSApplication.ModalResponse) -> Void
    ) {
        NSApp.activate()
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }
}
