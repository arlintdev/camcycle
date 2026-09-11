import AVFoundation
import AppKit
import Combine
import ServiceManagement
import SwiftUI

/// Owns the menu bar item and wires the catalog, capture engine, hotkeys and
/// system extension together.
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let catalog = CameraCatalog()
    private let sink = VirtualCameraSink()
    private lazy var capture = CaptureEngine(sink: sink)
    private let extensionManager = SystemExtensionManager()
    private lazy var autoSwitcher = AutoSwitcher { [weak self] in
        self?.catalog.selectNextInRotation()
    }

    private var hotKeys: HotKeyManager?
    private var gameModeHotKeys: GameModeHotKeys?
    private var statusItem: NSStatusItem!
    private var cancellables: Set<AnyCancellable> = []
    private var cameraAccessGranted = false
    private var rotationWasRunningBeforePause = false

    private static let mirrorDefaultsKey = "MirrorOutgoingImage"
    private static let gameModeDefaultsKey = "ShortcutsWorkInGames"

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        capture.isMirrored = UserDefaults.standard.bool(forKey: Self.mirrorDefaultsKey)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "arrow.triangle.2.circlepath.camera",
            accessibilityDescription: "CamCycle")
            ?? NSImage(systemSymbolName: "video.fill", accessibilityDescription: "CamCycle")
        statusItem.button?.image?.isTemplate = true

        catalog.onSelectionChange = { [weak self] device in
            self?.capture.use(device)
            self?.rebuildMenu()
        }

        sink.onStateChange = { [weak self] _ in self?.rebuildMenu() }
        sink.start()

        catalog.$cameras
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildMenu() }
            .store(in: &cancellables)

        extensionManager.$status
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildMenu() }
            .store(in: &cancellables)

        autoSwitcher.onChange = { [weak self] in self?.rebuildMenu() }

        hotKeys = HotKeyManager(perform: hotKeyHandler)
        gameModeHotKeys = GameModeHotKeys(perform: hotKeyHandler)
        if UserDefaults.standard.bool(forKey: Self.gameModeDefaultsKey) {
            enableGameMode()
        }

        autoSwitcher.restoreIfPreviouslyRunning()

        capture.requestAccess { [weak self] granted in
            guard let self else { return }
            self.cameraAccessGranted = granted
            if granted {
                self.catalog.refresh()
                self.capture.use(self.catalog.selected)
            }
            self.rebuildMenu()
        }

        rebuildMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        autoSwitcher.stop()
        capture.stop()
        sink.stop()
    }

    // MARK: Menu

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(header(statusHeadline))

        if !cameraAccessGranted {
            let item = NSMenuItem(
                title: "Grant Camera Access…", action: #selector(openCameraPrivacySettings),
                keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }

        menu.addItem(.separator())
        menu.addItem(header("Cameras"))

        if catalog.cameras.isEmpty {
            menu.addItem(disabled("No cameras found"))
        } else {
            for (offset, device) in catalog.cameras.enumerated() {
                let position = offset + 1
                let item = NSMenuItem(
                    title: device.localizedName, action: #selector(selectCamera(_:)),
                    keyEquivalent: position <= 9 ? String(position) : "")
                item.keyEquivalentModifierMask = [.command, .control]
                item.target = self
                item.tag = position
                item.state =
                    device.uniqueID == catalog.selected?.uniqueID ? .on : .off
                menu.addItem(item)
            }

            let cycle = NSMenuItem(
                title: "Cycle to Next Camera", action: #selector(cycleCamera), keyEquivalent: "0")
            cycle.keyEquivalentModifierMask = [.command, .control]
            cycle.target = self
            menu.addItem(.separator())
            menu.addItem(cycle)
        }

        menu.addItem(.separator())

        let pause = NSMenuItem(
            title: capture.isPaused ? "Resume Sharing" : "Pause Sharing",
            action: #selector(togglePauseFromMenu), keyEquivalent: "p")
        pause.keyEquivalentModifierMask = [.command, .control]
        pause.target = self
        pause.toolTip =
            "Releases every camera so the indicator light goes out and other apps can use them."
        menu.addItem(pause)

        menu.addItem(autoSwitchItem())

        let mirror = NSMenuItem(
            title: "Mirror Image", action: #selector(toggleMirror), keyEquivalent: "")
        mirror.target = self
        mirror.state = capture.isMirrored ? .on : .off
        menu.addItem(mirror)

        menu.addItem(.separator())

        let install = NSMenuItem(
            title: sink.state == .notFound
                ? "Install Camera Extension…" : "Reinstall Camera Extension…",
            action: #selector(installExtension), keyEquivalent: "")
        install.target = self
        menu.addItem(install)

        // Always offered: the extension can be installed but not yet feeding,
        // and that is exactly when removing and reinstalling is useful.
        let remove = NSMenuItem(
            title: "Remove Camera Extension…", action: #selector(uninstallExtension),
            keyEquivalent: "")
        remove.target = self
        menu.addItem(remove)

        let gameMode = NSMenuItem(
            title: "Shortcuts Work in Games", action: #selector(toggleGameMode), keyEquivalent: "")
        gameMode.target = self
        gameMode.state = (gameModeHotKeys?.isRunning ?? false) ? .on : .off
        menu.addItem(gameMode)

        let launch = NSMenuItem(
            title: "Open at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launch.target = self
        launch.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(launch)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit CamCycle", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
    }

    private var statusHeadline: String {
        switch extensionManager.status {
        case .working(let message):
            return message
        case .needsApproval:
            return "Approve CamCycle in System Settings ▸ General ▸ Login Items"
        case .failed(let message):
            return "Extension error: \(message)"
        case .idle:
            switch sink.state {
            case .connected:
                if capture.isPaused { return "Paused — no camera in use" }
                let name = catalog.selected?.localizedName ?? "no camera"
                return "Feeding “CamCycle” from \(name)"
            case .deviceOnly:
                return "Camera extension installed, but not receiving video"
            case .notFound:
                return "Camera extension not installed"
            }
        }
    }

    /// "Auto-Switch" with the interval choices and which cameras take part.
    private func autoSwitchItem() -> NSMenuItem {
        let item = NSMenuItem(
            title: autoSwitcher.isRunning
                ? "Auto-Switch: \(AutoSwitcher.label(for: autoSwitcher.interval))"
                : "Auto-Switch: Off",
            action: nil, keyEquivalent: "")

        let submenu = NSMenu()
        submenu.autoenablesItems = false

        let off = NSMenuItem(
            title: "Off", action: #selector(stopAutoSwitch), keyEquivalent: "a")
        off.keyEquivalentModifierMask = [.command, .control]
        off.target = self
        off.state = autoSwitcher.isRunning ? .off : .on
        submenu.addItem(off)
        submenu.addItem(.separator())

        for interval in AutoSwitcher.intervals {
            let choice = NSMenuItem(
                title: AutoSwitcher.label(for: interval), action: #selector(setAutoSwitchInterval(_:)),
                keyEquivalent: "")
            choice.target = self
            choice.representedObject = interval
            choice.state = autoSwitcher.isRunning && autoSwitcher.interval == interval ? .on : .off
            submenu.addItem(choice)
        }

        submenu.addItem(.separator())
        submenu.addItem(header("Cameras in Rotation"))

        if catalog.cameras.isEmpty {
            submenu.addItem(disabled("No cameras found"))
        } else {
            for device in catalog.cameras {
                let member = NSMenuItem(
                    title: device.localizedName, action: #selector(toggleRotationMembership(_:)),
                    keyEquivalent: "")
                member.target = self
                member.representedObject = device.uniqueID
                member.state = catalog.isInRotation(device) ? .on : .off
                submenu.addItem(member)
            }
        }

        item.submenu = submenu
        return item
    }

    private func header(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
        return item
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    // MARK: Actions

    @objc private func selectCamera(_ sender: NSMenuItem) {
        if capture.isPaused { togglePause() }
        catalog.select(index: sender.tag)
    }

    @objc private func cycleCamera() {
        catalog.selectNext()
    }

    @objc private func togglePauseFromMenu() {
        togglePause()
    }

    /// Releases the cameras, or takes them back.
    ///
    /// A running rotation is suspended rather than cancelled, so resuming puts
    /// things back exactly as they were.
    private func togglePause() {
        let pausing = !capture.isPaused

        if pausing {
            rotationWasRunningBeforePause = autoSwitcher.isRunning
            if autoSwitcher.isRunning { autoSwitcher.stop() }
        } else if rotationWasRunningBeforePause {
            autoSwitcher.start()
            rotationWasRunningBeforePause = false
        }

        capture.setPaused(pausing)

        // `setPaused` hops to the session queue, so give it a moment before the
        // menu reads the new value back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.rebuildMenu()
        }
    }

    @objc private func stopAutoSwitch() {
        autoSwitcher.stop()
    }

    @objc private func setAutoSwitchInterval(_ sender: NSMenuItem) {
        guard let interval = sender.representedObject as? TimeInterval else { return }
        autoSwitcher.setInterval(interval)
        if !autoSwitcher.isRunning { autoSwitcher.start() }
    }

    @objc private func toggleRotationMembership(_ sender: NSMenuItem) {
        guard let uniqueID = sender.representedObject as? String,
            let device = catalog.cameras.first(where: { $0.uniqueID == uniqueID })
        else { return }
        catalog.setRotation(!catalog.isInRotation(device), for: device)
        rebuildMenu()
    }

    /// Full-screen games capture the keyboard, so the Carbon hot keys never
    /// reach us there. An event tap does, but needs Accessibility, so this
    /// stays off until the user asks for it.
    @objc private func toggleGameMode() {
        if gameModeHotKeys?.isRunning == true {
            gameModeHotKeys?.stop()
            hotKeys = HotKeyManager(perform: hotKeyHandler)
            UserDefaults.standard.set(false, forKey: Self.gameModeDefaultsKey)
            rebuildMenu()
            return
        }

        guard GameModeHotKeys.hasAccessibilityPermission else {
            GameModeHotKeys.requestAccessibilityPermission()
            let alert = NSAlert()
            alert.messageText = "CamCycle needs Accessibility access"
            alert.informativeText =
                "Full-screen games take over the keyboard, so the normal shortcuts never "
                + "reach CamCycle. Watching for them directly requires Accessibility "
                + "access, which lets CamCycle see keystrokes.\n\n"
                + "Turn CamCycle on in System Settings \u{25B8} Privacy & Security \u{25B8} "
                + "Accessibility, then choose this menu item again.\n\n"
                + "If you would rather not grant that, set the game to Borderless window "
                + "mode instead \u{2014} the shortcuts work in that mode with no extra "
                + "permission."
            alert.alertStyle = .informational
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return
        }

        enableGameMode()
        rebuildMenu()
    }

    private func enableGameMode() {
        // Only one mechanism may own the combinations at a time.
        hotKeys?.unregisterAll()
        hotKeys = nil

        guard gameModeHotKeys?.start() == true else {
            hotKeys = HotKeyManager(perform: hotKeyHandler)
            UserDefaults.standard.set(false, forKey: Self.gameModeDefaultsKey)
            return
        }
        UserDefaults.standard.set(true, forKey: Self.gameModeDefaultsKey)
    }

    /// Shared by both shortcut mechanisms so their behaviour cannot diverge.
    private var hotKeyHandler: (HotKeyManager.Action) -> Void {
        { [weak self] action in
            guard let self else { return }
            switch action {
            case .select(let index):
                // An explicit choice should stick, not be overwritten a moment
                // later by the rotation. Choosing a camera while paused means
                // you want that camera, so it also resumes.
                if self.autoSwitcher.isRunning { self.autoSwitcher.stop() }
                if self.capture.isPaused { self.togglePause() }
                self.catalog.select(index: index)
            case .cycleNext:
                self.catalog.selectNext()
            case .toggleAutoSwitch:
                self.autoSwitcher.toggle()
            case .togglePause:
                self.togglePause()
            }
        }
    }

    @objc private func toggleMirror() {
        capture.isMirrored.toggle()
        UserDefaults.standard.set(capture.isMirrored, forKey: Self.mirrorDefaultsKey)
        rebuildMenu()
    }

    @objc private func installExtension() {
        extensionManager.install()
    }

    @objc private func uninstallExtension() {
        let alert = NSAlert()
        alert.messageText = "Remove the CamCycle camera extension?"
        alert.informativeText =
            "Apps will stop seeing “CamCycle” as a camera until you install it again."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        extensionManager.uninstall()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
        rebuildMenu()
    }

    @objc private func openCameraPrivacySettings() {
        guard
            let url = URL(
                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
        else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
