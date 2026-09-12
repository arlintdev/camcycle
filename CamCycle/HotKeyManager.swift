import Carbon.HIToolbox
import Combine
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "hotkeys")

/// Registers the global shortcuts.
///
/// Carbon's `RegisterEventHotKey` is used rather than a `CGEventTap` because it
/// needs no Accessibility permission and does not see keystrokes it was not
/// registered for.
final class HotKeyManager {

    /// The single source of truth for the shortcuts, shared with the event tap
    /// used in games and with every menu and chip, so none of them can drift
    /// apart. User-editable and persisted; see `ShortcutBindingsStore`.
    static let bindings = ShortcutBindingsStore()

    private static let signature: OSType = 0x434D_4359  // 'CMCY'

    /// Actions whose combination could not be registered — almost always
    /// because another app already owns it. Surfaced in the Shortcuts pane so
    /// the user can pick a different one; the menu item still works while
    /// CamCycle is in front.
    private(set) var unavailable: Set<ShortcutAction> = [] {
        didSet { if unavailable != oldValue { onUnavailableChange?(unavailable) } }
    }
    var onUnavailableChange: ((Set<ShortcutAction>) -> Void)?

    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?
    private var actions: [UInt32: ShortcutAction] = [:]
    private var isSuspended = false
    private var subscription: AnyCancellable?

    private let perform: (ShortcutAction) -> Void

    init(perform: @escaping (ShortcutAction) -> Void) {
        self.perform = perform
        installHandler()
        register(Self.bindings.current)
        // `@Published` emits the new table before storing it, so the value is
        // taken from the publisher rather than read back from the store.
        subscription = Self.bindings.$current
            .dropFirst()
            .sink { [weak self] bindings in
                guard let self, !self.isSuspended else { return }
                self.unregisterHotKeys()
                self.register(bindings)
            }
    }

    deinit {
        unregisterHotKeys()
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    /// Lets go of every combination while a shortcut is being recorded, so
    /// the keystroke reaches the recorder instead of switching a camera.
    func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        unregisterHotKeys()
    }

    /// Re-registers whatever the table says now, edits included.
    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        register(Self.bindings.current)
    }

    // MARK: Carbon

    private func installHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))

        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            manager.handle(identifier: hotKeyID.id)
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(), callback, 1, &eventType,
            Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
    }

    private func register(_ bindings: ShortcutBindings) {
        var failed: Set<ShortcutAction> = []
        for (index, action) in ShortcutAction.allCases.enumerated() {
            guard let combo = bindings.combo(for: action) else { continue }
            let identifier = UInt32(index + 1)

            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(
                combo.keyCode, combo.modifiers.carbon,
                EventHotKeyID(signature: Self.signature, id: identifier),
                GetApplicationEventTarget(), 0, &reference)

            if status == noErr, let reference {
                hotKeyRefs.append(reference)
                actions[identifier] = action
            } else {
                // Most often another app already owns the combination.
                log.error(
                    "could not register \(KeyComboFormatter.symbols(for: combo), privacy: .public) for \(action.identifier, privacy: .public): status \(status)"
                )
                failed.insert(action)
            }
        }
        unavailable = failed
    }

    private func unregisterHotKeys() {
        hotKeyRefs.forEach { UnregisterEventHotKey($0) }
        hotKeyRefs.removeAll()
        actions.removeAll()
    }

    private func handle(identifier: UInt32) {
        guard let action = actions[identifier] else { return }
        DispatchQueue.main.async { self.perform(action) }
    }
}
