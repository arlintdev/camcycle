import AppKit

/// The menu bar menu, built in code.
///
/// Built here rather than from a nib or a SwiftUI `commands` block so the
/// Source menu can carry the same ⌃⌘ combinations as the global shortcuts:
/// Carbon consumes the keystroke first, so nothing fires twice, and if a
/// global registration ever fails the menu item still works while CamCycle
/// is in front.
enum MainMenu {

    static func build(target: AppDelegate) -> NSMenu {
        let main = NSMenu()
        main.addItem(wrap(appMenu(target)))
        main.addItem(wrap(fileMenu()))
        main.addItem(wrap(editMenu()))
        main.addItem(wrap(sourceMenu(target)))
        main.addItem(wrap(viewMenu(target)))
        let window = windowMenu(target)
        main.addItem(wrap(window))
        NSApplication.shared.windowsMenu = window
        return main
    }

    // MARK: Menus

    private static func appMenu(_ target: AppDelegate) -> NSMenu {
        let menu = NSMenu(title: "CamCycle")
        menu.addItem(item("About CamCycle", #selector(AppDelegate.showAbout), target: target))
        menu.addItem(.separator())
        menu.addItem(item("Preferences…", #selector(AppDelegate.showPreferences), target: target, key: ","))
        menu.addItem(.separator())
        menu.addItem(item("Hide CamCycle", #selector(NSApplication.hide(_:)), key: "h"))
        menu.addItem(
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), key: "h", modifiers: [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Quit CamCycle", #selector(NSApplication.terminate(_:)), key: "q"))
        return menu
    }

    private static func fileMenu() -> NSMenu {
        let menu = NSMenu(title: "File")
        menu.addItem(item("Close", #selector(NSWindow.performClose(_:)), key: "w"))
        return menu
    }

    /// Standard first-responder selectors, so the hosted text fields get
    /// their editing keys.
    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(item("Undo", Selector(("undo:")), key: "z"))
        menu.addItem(item("Redo", Selector(("redo:")), key: "z", modifiers: [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(NSText.cut(_:)), key: "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), key: "c"))
        menu.addItem(item("Paste", #selector(NSText.paste(_:)), key: "v"))
        menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), key: "a"))
        return menu
    }

    /// Populated on open by the delegate, from the model's current sources.
    private static func sourceMenu(_ target: AppDelegate) -> NSMenu {
        let menu = NSMenu(title: "Source")
        menu.autoenablesItems = false
        menu.delegate = target
        return menu
    }

    private static func viewMenu(_ target: AppDelegate) -> NSMenu {
        let menu = NSMenu(title: "View")
        for section in AppSection.allCases {
            let entry = item(section.title, #selector(AppDelegate.showSection(_:)), target: target, key: section.commandKey)
            entry.tag = section.rawValue
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        menu.addItem(
            item("Toggle Preview", #selector(AppDelegate.togglePreview), target: target, key: "p", modifiers: [.command, .option]))
        return menu
    }

    private static func windowMenu(_ target: AppDelegate) -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), key: "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Open CamCycle", #selector(AppDelegate.openMainWindow), target: target, key: "0"))
        menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        return menu
    }

    // MARK: Helpers

    private static func wrap(_ menu: NSMenu) -> NSMenuItem {
        let holder = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        return holder
    }

    private static func item(
        _ title: String, _ action: Selector, target: AnyObject? = nil, key: String = "",
        modifiers: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = target
        entry.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        return entry
    }
}
