import AppKit

/// Deep links into System Settings.
///
/// Kept together because the pane identifiers are undocumented and shift
/// between releases; one place to fix is better than three.
enum SystemSettingsPane {

    /// Where the camera extension is approved and switched on or off.
    ///
    /// `com.apple.ExtensionsPreferences` is the Privacy & Security ▸ Extensions
    /// pane on macOS 13 and 14, which is where Camera Extensions lived. macOS 15
    /// moved them to General ▸ Login Items & Extensions, and that pane declares
    /// `com.apple.ExtensionsPreferences` as a URL alias, so the same link lands
    /// in the right place on every supported release. The query narrows it to
    /// the Camera Extensions list where that is honoured. The bare Login Items
    /// pane is the fallback for a release that rejects the alias.
    static func openCameraExtensions() {
        open([
            "x-apple.systempreferences:com.apple.ExtensionsPreferences"
                + "?extensionPointIdentifier=com.apple.system_extension.cmio",
            "x-apple.systempreferences:com.apple.LoginItems-Settings.extension",
        ])
    }

    static func openAccessibility() {
        open(["x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"])
    }

    static func openCameraPrivacy() {
        open(["x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"])
    }

    /// Where Screen Recording is granted; needed only to share a display or
    /// window as a source.
    static func openScreenRecordingPrivacy() {
        open(["x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"])
    }

    private static func open(_ candidates: [String]) {
        for candidate in candidates {
            guard let url = URL(string: candidate) else { continue }
            if NSWorkspace.shared.open(url) { return }
        }
    }
}
