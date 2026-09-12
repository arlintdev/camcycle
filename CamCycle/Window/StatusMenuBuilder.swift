import AppKit

/// Builds every AppKit menu from the model: the status item's menu, the Dock
/// menu, and the Camera menu in the menu bar.
///
/// One builder so the three agree on titles, checkmarks and key equivalents
/// — the Dock menu is a subset of the status menu, and the Camera menu is
/// the sharing half of it.
struct StatusMenuBuilder {

    private unowned let model: AppModel
    private unowned let target: AppDelegate

    init(model: AppModel, target: AppDelegate) {
        self.model = model
        self.target = target
    }

    // MARK: Menus

    func statusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(header(model.statusHeadline))
        menu.addItem(action("Open CamCycle", #selector(AppDelegate.openMainWindow)))

        if !model.cameraAccessGranted {
            menu.addItem(action("Grant Camera Access…", #selector(AppDelegate.openCameraPrivacySettings)))
        }

        menu.addItem(.separator())
        menu.addItem(header("Cameras"))
        addCameraList(to: menu)

        menu.addItem(.separator())
        menu.addItem(pauseItem())
        menu.addItem(beRightBackItem())
        menu.addItem(autoSwitchItem())
        menu.addItem(mirrorItem())
        menu.addItem(safeAreaItem())

        menu.addItem(.separator())

        let install = action(model.extensionAction.title, #selector(AppDelegate.installExtension))
        install.isEnabled = !model.isExtensionBusy
        menu.addItem(install)

        let remove = action("Remove Camera Extension…", #selector(AppDelegate.uninstallExtension))
        remove.isEnabled = model.canRemoveExtension
        menu.addItem(remove)

        if model.extensionStatus == .awaitingApproval {
            menu.addItem(
                action("Open Camera Extensions Settings…", #selector(AppDelegate.openCameraExtensionsSettings)))
        }

        let gameMode = action("Shortcuts Work in Games", #selector(AppDelegate.toggleGameMode))
        gameMode.state = model.isGameModeEnabled ? .on : .off
        menu.addItem(gameMode)

        let launch = action("Open at Login", #selector(AppDelegate.toggleLaunchAtLogin))
        launch.state = model.isOpenAtLoginEnabled ? .on : .off
        menu.addItem(launch)

        menu.addItem(.separator())
        menu.addItem(action("Preferences…", #selector(AppDelegate.showPreferences), key: ",", modifiers: [.command]))
        menu.addItem(action("Quit CamCycle", #selector(AppDelegate.quit), key: "q", modifiers: [.command]))
        return menu
    }

    /// Right-click on the Dock icon: the window, the cameras, and the two
    /// states worth toggling without opening anything.
    func dockMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(action("Open CamCycle", #selector(AppDelegate.openMainWindow)))
        menu.addItem(.separator())
        addCameraList(to: menu)
        menu.addItem(.separator())
        menu.addItem(pauseItem())
        menu.addItem(beRightBackItem())
        return menu
    }

    /// The Camera menu in the menu bar, rebuilt each time it opens.
    func cameraMenuItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        items.append(pauseItem())
        items.append(beRightBackItem())
        items.append(cycleItem())
        items.append(autoSwitchToggleItem())
        items.append(mirrorItem())
        items.append(action("Reset Effects", #selector(AppDelegate.resetEffects)))
        items.append(.separator())
        if model.cameras.isEmpty {
            items.append(disabled("No cameras found"))
        } else {
            items.append(contentsOf: cameraItems())
        }
        return items
    }

    // MARK: Shared items

    private func addCameraList(to menu: NSMenu) {
        if model.cameras.isEmpty {
            menu.addItem(disabled("No cameras found"))
            return
        }
        cameraItems().forEach(menu.addItem)
        menu.addItem(.separator())
        menu.addItem(cycleItem())
    }

    private func cameraItems() -> [NSMenuItem] {
        model.cameras.enumerated().map { offset, device in
            let position = offset + 1
            let item = action(
                device.displayName, #selector(AppDelegate.selectCamera(_:)),
                shortcut: position <= 9 ? .selectCamera(position) : nil)
            item.tag = position
            item.state = model.isSelected(device) ? .on : .off
            if model.effects.overlay.enabled, device.uniqueID == model.effects.overlay.cameraUniqueID {
                item.toolTip = "Currently the overlay camera. Selecting it swaps the two."
            }
            return item
        }
    }

    private func cycleItem() -> NSMenuItem {
        action("Cycle to Next Camera", #selector(AppDelegate.cycleCamera), shortcut: .cycleNext)
    }

    private func pauseItem() -> NSMenuItem {
        let item = action(
            model.isPaused ? "Resume Sharing" : "Pause Sharing", #selector(AppDelegate.togglePause),
            shortcut: .togglePause)
        item.toolTip =
            "Releases every camera so the indicator light goes out and other apps can use them."
        return item
    }

    private func beRightBackItem() -> NSMenuItem {
        let item = action("Be Right Back", #selector(AppDelegate.toggleBeRightBack), shortcut: .toggleBeRightBack)
        item.state = model.isBeRightBack ? .on : .off
        item.toolTip =
            "Sends your Be Right Back card instead of video. The camera stays on, so coming back is instant."
        return item
    }

    private func mirrorItem() -> NSMenuItem {
        let item = action("Mirror Image", #selector(AppDelegate.toggleMirror))
        item.state = model.isMirrored ? .on : .off
        return item
    }

    /// "Safe Area: Square" with the three choices; the one place the safe
    /// area can be switched without opening the window, for the moment a
    /// Slack call starts.
    private func safeAreaItem() -> NSMenuItem {
        let current = model.effects.framing.safeArea
        let item = NSMenuItem(title: "Safe Area: \(current.title)", action: nil, keyEquivalent: "")
        item.toolTip = "Keeps the overlay inset and name tag inside the part of the picture apps such as Slack show."

        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for area in SafeArea.allCases {
            let choice = action(area.title, #selector(AppDelegate.setSafeArea(_:)))
            choice.representedObject = area.rawValue
            choice.state = area == current ? .on : .off
            submenu.addItem(choice)
        }
        item.submenu = submenu
        return item
    }

    private func autoSwitchToggleItem() -> NSMenuItem {
        action(
            model.isAutoSwitching
                ? "Stop Auto-Switch" : "Start Auto-Switch (\(AutoSwitcher.label(for: model.autoSwitchInterval)))",
            #selector(AppDelegate.toggleAutoSwitch), shortcut: .toggleAutoSwitch)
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

        // The global Auto-Switch shortcut toggles, so it is shown beside
        // whichever item does what the toggle would do right now: "Off" while
        // running, the current interval while stopped. Pinning it to "Off"
        // would advertise the opposite of the key's effect half the time.
        let off = action(
            "Off", #selector(AppDelegate.stopAutoSwitch), shortcut: model.isAutoSwitching ? .toggleAutoSwitch : nil)
        off.state = model.isAutoSwitching ? .off : .on
        submenu.addItem(off)
        submenu.addItem(.separator())

        for interval in AutoSwitcher.intervals {
            let isCurrent = model.autoSwitchInterval == interval
            let choice = action(
                AutoSwitcher.label(for: interval), #selector(AppDelegate.setAutoSwitchInterval(_:)),
                shortcut: !model.isAutoSwitching && isCurrent ? .toggleAutoSwitch : nil)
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
                let member = action(device.displayName, #selector(AppDelegate.toggleRotationMembership(_:)))
                member.representedObject = device.uniqueID
                member.state = model.isInRotation(device) ? .on : .off
                submenu.addItem(member)
            }
        }

        item.submenu = submenu
        return item
    }

    // MARK: Item construction

    /// An item targeting the delegate, showing the user's current combination
    /// for `shortcut`. A key the current layout cannot name leaves the item
    /// without a key equivalent rather than showing a wrong one.
    private func action(_ title: String, _ selector: Selector, shortcut: ShortcutAction? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = target
        if let shortcut, let equivalent = model.menuKeyEquivalent(for: shortcut) {
            item.keyEquivalent = equivalent.key
            item.keyEquivalentModifierMask = equivalent.mask
        }
        return item
    }

    /// An item with a fixed, in-app key equivalent (`⌘,`, `⌘Q`).
    private func action(
        _ title: String, _ selector: Selector, key: String, modifiers: NSEvent.ModifierFlags
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = target
        item.keyEquivalentModifierMask = modifiers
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
}
