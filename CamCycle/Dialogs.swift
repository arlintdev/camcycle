import AppKit

/// The alerts the menu and the settings window both raise, kept in one place so
/// the two never word the same question differently.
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
    static func explainAccessibilityRequirement() {
        let alert = NSAlert()
        alert.messageText = accessibilityTitle
        alert.informativeText = accessibilityExplanation
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Open Accessibility Settings")
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            SystemSettingsPane.openAccessibility()
        }
    }

    static func confirmRemovingExtension() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Remove the CamCycle camera extension?"
        alert.informativeText =
            "Apps will stop seeing “CamCycle” as a camera until you install it again."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func show(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        NSAlert(error: error).runModal()
    }
}
