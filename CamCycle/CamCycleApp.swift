import SwiftUI

@main
struct CamCycleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The entire interface is the menu bar item owned by AppDelegate.
        // `Settings` keeps SwiftUI happy without showing a window.
        Settings { EmptyView() }
    }
}
