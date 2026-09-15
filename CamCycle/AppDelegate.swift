import AppKit
import Combine

/// Application lifecycle, the status item, the Dock menu and the one window.
///
/// CamCycle is a Dock app that keeps running after its window closes, like a
/// chat client: the menu bar item and the shortcuts are the product, the
/// window is where they are configured. Every menu is built from `AppModel`,
/// so a menu can never show something the window would not.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private let model = AppModel()
    private let windowState = WindowState()
    private var statusItem: NSStatusItem!
    private var mainWindow: MainWindowController!
    private lazy var menus = StatusMenuBuilder(model: model, target: self)
    private var cancellables: Set<AnyCancellable> = []

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "camera.aperture",
            accessibilityDescription: "CamCycle")
            ?? NSImage(systemSymbolName: "video.fill", accessibilityDescription: "CamCycle")
        statusItem.button?.image?.isTemplate = true

        mainWindow = MainWindowController(model: model, windowState: windowState)

        // `objectWillChange` fires before the value lands; hopping through the
        // run loop means the rebuild reads the value after.
        model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildStatusMenu() }
            .store(in: &cancellables)

        model.start()
        rebuildStatusMenu()

        if !model.startHidden {
            mainWindow.show()
        }
    }

    /// A Dock click with no window showing reopens it; with the window already
    /// up, AppKit's default brings it forward.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            mainWindow.show()
        }
        return true
    }

    /// Closing the window is not quitting: the menu bar item and the shortcuts
    /// keep working until the user chooses Quit.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        menus.dockMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }

    // MARK: Menus

    private func rebuildStatusMenu() {
        statusItem.menu = menus.statusMenu()
    }

    /// The Source menu in the menu bar lists whatever sources exist right now,
    /// so it is filled in as it opens rather than rebuilt on every change.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.items = menus.sourceMenuItems()
    }

    // MARK: Window

    @objc func openMainWindow() {
        mainWindow.show()
    }

    @objc func showPreferences() {
        mainWindow.show(section: .preferences)
    }

    /// `sender.tag` is the section's raw value.
    @objc func showSection(_ sender: NSMenuItem) {
        guard let section = AppSection(rawValue: sender.tag) else { return }
        mainWindow.show(section: section)
    }

    @objc func togglePreview() {
        windowState.previewCollapsed.toggle()
    }

    @objc func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    // MARK: Sources and sharing

    @objc func selectSource(_ sender: NSMenuItem) {
        model.selectSource(at: sender.tag)
    }

    @objc func cycleSource() {
        model.cycle()
    }

    @objc func togglePause() {
        model.togglePause()
    }

    @objc func toggleBeRightBack() {
        model.toggleBeRightBack()
    }

    @objc func toggleAutoSwitch() {
        model.toggleAutoSwitch()
    }

    @objc func stopAutoSwitch() {
        model.setAutoSwitch(enabled: false)
    }

    @objc func setAutoSwitchInterval(_ sender: NSMenuItem) {
        guard let interval = sender.representedObject as? TimeInterval else { return }
        model.startAutoSwitch(every: interval)
    }

    /// `sender.representedObject` is the source's raw ID.
    @objc func toggleRotationMembership(_ sender: NSMenuItem) {
        guard let rawID = sender.representedObject as? String,
            let source = model.sources.first(where: { $0.id == SourceID(rawValue: rawID) })
        else { return }
        model.setRotation(!model.isInRotation(source), for: source)
    }

    @objc func toggleMirror() {
        model.toggleMirror()
    }

    @objc func resetEffects() {
        model.resetEffects()
    }

    /// `sender.representedObject` is the `SafeArea` raw value.
    @objc func setSafeArea(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let area = SafeArea(rawValue: raw) else { return }
        model.setSafeArea(area)
    }

    // MARK: System

    @objc func toggleGameMode() {
        if model.setGameMode(!model.isGameModeEnabled) == .needsAccessibilityPermission {
            Dialogs.explainAccessibilityRequirement(in: mainWindow.window)
        }
    }

    @objc func installExtension() {
        model.installExtension()
    }

    @objc func uninstallExtension() {
        Dialogs.confirmRemovingExtension(in: mainWindow.window) { [model] confirmed in
            if confirmed { model.removeExtension() }
        }
    }

    @objc func reconnectVirtualCamera() {
        model.reconnectVirtualCamera()
    }

    @objc func copyDiagnostics() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(model.diagnosticSummary, forType: .string)
    }

    @objc func toggleLaunchAtLogin() {
        do {
            try model.setOpenAtLogin(!model.isOpenAtLoginEnabled)
        } catch {
            Dialogs.show(error, in: mainWindow.window)
        }
    }

    @objc func openCameraPrivacySettings() {
        SystemSettingsPane.openCameraPrivacy()
    }

    @objc func openCameraExtensionsSettings() {
        SystemSettingsPane.openCameraExtensions()
    }

    @objc func quit() {
        NSApp.terminate(nil)
    }
}
