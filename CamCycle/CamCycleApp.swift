import AppKit

/// AppKit-owned entry point.
///
/// The window, the status item, the Dock menu and the main menu are all
/// `AppDelegate`'s, and every one of them is AppKit; a SwiftUI `App` scene
/// would only add a second, toolchain-dependent menu on top. Building the
/// application here keeps the main menu's key equivalents under our control
/// so they can mirror the shortcut table.
@main
enum CamCycleMain {

    /// `NSApplication.delegate` is unowned, so the delegate must live here.
    private static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.mainMenu = MainMenu.build(target: delegate)
        app.run()
    }
}
