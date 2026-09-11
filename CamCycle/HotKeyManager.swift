import Carbon.HIToolbox
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "hotkeys")

/// Registers the global shortcuts.
///
/// Carbon's `RegisterEventHotKey` is used rather than a `CGEventTap` because it
/// needs no Accessibility permission and does not see keystrokes it was not
/// registered for.
final class HotKeyManager {

    /// `⌃⌘1` … `⌃⌘9` select a camera by position; `⌃⌘0` cycles to the next one.
    enum Action {
        case select(Int)
        case cycleNext
        case toggleAutoSwitch
        case togglePause
    }

    static let cycleShortcutLabel = "⌃⌘0"
    static let autoSwitchShortcutLabel = "⌃⌘A"
    static let pauseShortcutLabel = "⌃⌘P"
    static func selectShortcutLabel(_ index: Int) -> String { "⌃⌘\(index)" }

    private static let signature: OSType = 0x434D_4359  // 'CMCY'

    /// US-layout virtual key codes for the digit row, 1 through 9 then 0.
    private static let digitKeyCodes: [UInt32] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29]

    /// Virtual key code for "A", which toggles the auto-switch rotation.
    private static let aKeyCode: UInt32 = 0

    /// Virtual key code for "P", which releases or reclaims the cameras.
    private static let pKeyCode: UInt32 = 35

    /// The single source of truth for the shortcuts, shared with the event tap
    /// used in games so the two can never drift apart.
    static let bindings: [(keyCode: UInt32, action: Action, label: String)] = {
        var result: [(keyCode: UInt32, action: Action, label: String)] = []
        for (offset, keyCode) in digitKeyCodes.enumerated() {
            let isZero = offset == 9
            result.append(
                (keyCode, isZero ? .cycleNext : .select(offset + 1), isZero ? "0" : "\(offset + 1)"))
        }
        result.append((aKeyCode, .toggleAutoSwitch, "A"))
        result.append((pKeyCode, .togglePause, "P"))
        return result
    }()

    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var eventHandler: EventHandlerRef?
    private var actions: [UInt32: Action] = [:]

    private let perform: (Action) -> Void

    init(perform: @escaping (Action) -> Void) {
        self.perform = perform
        installHandler()
        registerHotKeys()
    }

    deinit { unregisterAll() }

    /// Releases the combinations so another mechanism can claim them.
    func unregisterAll() {
        hotKeyRefs.compactMap { $0 }.forEach { UnregisterEventHotKey($0) }
        hotKeyRefs.removeAll()
        actions.removeAll()
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
    }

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

    private func registerHotKeys() {
        let modifiers = UInt32(cmdKey | controlKey)

        for (index, binding) in Self.bindings.enumerated() {
            let identifier = UInt32(index + 1)
            actions[identifier] = binding.action

            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(
                binding.keyCode, modifiers,
                EventHotKeyID(signature: Self.signature, id: identifier),
                GetApplicationEventTarget(), 0, &reference)

            if status == noErr {
                hotKeyRefs.append(reference)
            } else {
                // Most often another app already owns the combination.
                log.error(
                    "could not register hotkey ⌃⌘\(binding.label, privacy: .public): status \(status)")
                actions[identifier] = nil
            }
        }
    }

    private func handle(identifier: UInt32) {
        guard let action = actions[identifier] else { return }
        DispatchQueue.main.async { self.perform(action) }
    }
}
