import SwiftUI

@main
struct CamCycleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The interface is the menu bar item and the AppKit settings window,
        // both owned by AppDelegate. `Settings` keeps SwiftUI happy without
        // showing a window; AppDelegate intercepts ⌘, so this scene never opens.
        Settings { EmptyView() }
    }
}
