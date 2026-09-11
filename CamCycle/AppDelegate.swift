import AVFoundation
import AppKit
import Combine

/// Owns the menu bar item and the settings window; everything else is the
/// model's.
///
/// The menu is rebuilt from `AppModel` whenever the model changes, so it can
/// never show something the settings window would not.
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let model = AppModel()
    private var statusItem: NSStatusItem!
    private lazy var settingsWindow = SettingsWindowController(model: model)
    private var cancellables: Set<AnyCancellable> = []
    private var keyEquivalentMonitor: Any?

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "arrow.triangle.2.circlepath.camera",
            accessibilityDescription: "CamCycle")
            ?? NSImage(systemSymbolName: "video.fill", accessibilityDescription: "CamCycle")
        statusItem.button?.image?.isTemplate = true

        // `objectWillChange` fires before the value lands; hopping through the
        // run loop means the rebuild reads the value after.
        model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildMenu() }
            .store(in: &cancellables)

        installKeyEquivalentMonitor()
        model.start()
        rebuildMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }

    /// With no main menu of its own, an `LSUIElement` app has nowhere to hang
    /// `⌘,` and `⌘W`. SwiftUI's stand-in menu would answer `⌘,` by opening its
    /// empty `Settings` scene, so both are handled here before dispatch.
    private func installKeyEquivalentMonitor() {
        keyEquivalentMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Caps Lock, fn and the keypad flag ride along on every key event
            // without being part of the shortcut; menus ignore them and so
            // must this, or the event falls through to SwiftUI's menu.
            let modifiers = event.modifierFlags
                .intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            guard modifiers == .command else {
                return event
            }
            // Caps Lock also upper-cases the character, unlike Shift, which
            // `charactersIgnoringModifiers` strips.
            switch event.charactersIgnoringModifiers?.lowercased() {
            case ",":
                self?.showSettings()
                return nil
            case "w":
                guard let window = NSApp.keyWindow else { return event }
                window.performClose(nil)
                return nil
            default:
                return event
            }
        }
    }

    // MARK: Menu

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(header(model.statusHeadline))

        if !model.cameraAccessGranted {
            let item = NSMenuItem(
                title: "Grant Camera Access…", action: #selector(openCameraPrivacySettings),
                keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }

        menu.addItem(.separator())
        menu.addItem(header("Cameras"))

        if model.cameras.isEmpty {
            menu.addItem(disabled("No cameras found"))
        } else {
            for (offset, device) in model.cameras.enumerated() {
                let position = offset + 1
                let item = NSMenuItem(
                    title: device.localizedName, action: #selector(selectCamera(_:)),
                    keyEquivalent: position <= 9 ? String(position) : "")
                item.keyEquivalentModifierMask = [.command, .control]
                item.target = self
                item.tag = position
                item.state = model.isSelected(device) ? .on : .off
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
            title: model.isPaused ? "Resume Sharing" : "Pause Sharing",
            action: #selector(togglePause), keyEquivalent: "p")
        pause.keyEquivalentModifierMask = [.command, .control]
        pause.target = self
        pause.toolTip =
            "Releases every camera so the indicator light goes out and other apps can use them."
        menu.addItem(pause)

        menu.addItem(autoSwitchItem())

        let mirror = NSMenuItem(
            title: "Mirror Image", action: #selector(toggleMirror), keyEquivalent: "")
        mirror.target = self
        mirror.state = model.isMirrored ? .on : .off
        menu.addItem(mirror)

        menu.addItem(.separator())

        let install = NSMenuItem(
            title: model.extensionAction.title, action: #selector(installExtension),
            keyEquivalent: "")
        install.target = self
        install.isEnabled = !model.isExtensionBusy
        menu.addItem(install)

        let remove = NSMenuItem(
            title: "Remove Camera Extension…", action: #selector(uninstallExtension),
            keyEquivalent: "")
        remove.target = self
        remove.isEnabled = model.canRemoveExtension
        menu.addItem(remove)

        if model.extensionStatus == .awaitingApproval {
            let approve = NSMenuItem(
                title: "Open Camera Extensions Settings…",
                action: #selector(openCameraExtensionsSettings), keyEquivalent: "")
            approve.target = self
            menu.addItem(approve)
        }

        let gameMode = NSMenuItem(
            title: "Shortcuts Work in Games", action: #selector(toggleGameMode), keyEquivalent: "")
        gameMode.target = self
        gameMode.state = model.isGameModeEnabled ? .on : .off
        menu.addItem(gameMode)

        let launch = NSMenuItem(
            title: "Open at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launch.target = self
        launch.state = model.isOpenAtLoginEnabled ? .on : .off
        menu.addItem(launch)

        menu.addItem(.separator())

        let settings = NSMenuItem(
            title: "CamCycle Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settings.keyEquivalentModifierMask = [.command]
        settings.target = self
        menu.addItem(settings)

        let quit = NSMenuItem(title: "Quit CamCycle", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
    }

    /// "Auto-Switch" with the interval choices and which cameras take part.
    private func autoSwitchItem() -> NSMenuItem {
        let item = NSMenuItem(
            title: model.isAutoSwitching
                ? "Auto-Switch: \(AutoSwitcher.label(for: model.autoSwitchInterval))"
                : "Auto-Switch: Off",
            action: nil, keyEquivalent: "")

        let submenu = NSMenu()
        submenu.autoenablesItems = false

        // The global ⌃⌘A toggles, so it is shown beside whichever item does what
        // the toggle would do right now: "Off" while running, the current
        // interval while stopped. Pinning it to "Off" would advertise the
        // opposite of the key's effect half the time.
        let off = NSMenuItem(
            title: "Off", action: #selector(stopAutoSwitch),
            keyEquivalent: model.isAutoSwitching ? "a" : "")
        off.keyEquivalentModifierMask = [.command, .control]
        off.target = self
        off.state = model.isAutoSwitching ? .off : .on
        submenu.addItem(off)
        submenu.addItem(.separator())

        for interval in AutoSwitcher.intervals {
            let isCurrent = model.autoSwitchInterval == interval
            let choice = NSMenuItem(
                title: AutoSwitcher.label(for: interval), action: #selector(setAutoSwitchInterval(_:)),
                keyEquivalent: !model.isAutoSwitching && isCurrent ? "a" : "")
            choice.keyEquivalentModifierMask = [.command, .control]
            choice.target = self
            choice.representedObject = interval
            choice.state = model.isAutoSwitching && isCurrent ? .on : .off
            submenu.addItem(choice)
        }

        submenu.addItem(.separator())
        submenu.addItem(header("Cameras in Rotation"))

        if model.cameras.isEmpty {
            submenu.addItem(disabled("No cameras found"))
        } else {
            for device in model.cameras {
                let member = NSMenuItem(
                    title: device.localizedName, action: #selector(toggleRotationMembership(_:)),
                    keyEquivalent: "")
                member.target = self
                member.representedObject = device.uniqueID
                member.state = model.isInRotation(device) ? .on : .off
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
        model.selectCamera(at: sender.tag)
    }

    @objc private func cycleCamera() {
        model.cycle()
    }

    @objc private func togglePause() {
        model.togglePause()
    }

    @objc private func stopAutoSwitch() {
        model.setAutoSwitch(enabled: false)
    }

    @objc private func setAutoSwitchInterval(_ sender: NSMenuItem) {
        guard let interval = sender.representedObject as? TimeInterval else { return }
        model.startAutoSwitch(every: interval)
    }

    @objc private func toggleRotationMembership(_ sender: NSMenuItem) {
        guard let uniqueID = sender.representedObject as? String,
            let device = model.cameras.first(where: { $0.uniqueID == uniqueID })
        else { return }
        model.setRotation(!model.isInRotation(device), for: device)
    }

    @objc private func toggleGameMode() {
        if model.setGameMode(!model.isGameModeEnabled) == .needsAccessibilityPermission {
            Dialogs.explainAccessibilityRequirement()
        }
    }

    @objc private func toggleMirror() {
        model.toggleMirror()
    }

    @objc private func installExtension() {
        model.installExtension()
    }

    @objc private func uninstallExtension() {
        guard Dialogs.confirmRemovingExtension() else { return }
        model.removeExtension()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            try model.setOpenAtLogin(!model.isOpenAtLoginEnabled)
        } catch {
            Dialogs.show(error)
        }
    }

    @objc private func openCameraPrivacySettings() {
        SystemSettingsPane.openCameraPrivacy()
    }

    @objc private func openCameraExtensionsSettings() {
        SystemSettingsPane.openCameraExtensions()
    }

    @objc private func showSettings() {
        settingsWindow.show()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
