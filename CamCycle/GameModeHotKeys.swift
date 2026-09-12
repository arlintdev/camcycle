import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "gamehotkeys")

/// Delivers the shortcuts inside games that capture the keyboard.
///
/// Full-screen exclusive games take the keyboard, so WindowServer never
/// dispatches a Carbon hot key to us. A session-level event tap sees the
/// keystroke first and can act on it — at the cost of needing Accessibility,
/// which is why this is opt-in and off by default.
///
/// The tap consumes the combinations it handles, so they never reach the game
/// and never double-fire alongside the Carbon hot keys. Everything else passes
/// through untouched.
final class GameModeHotKeys {

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let perform: (ShortcutAction) -> Void

    /// While a shortcut is being recorded every keystroke passes through, so
    /// the recorder sees the combination instead of the tap acting on it.
    var isSuspended = false

    init(perform: @escaping (ShortcutAction) -> Void) {
        self.perform = perform
    }

    deinit { stop() }

    var isRunning: Bool { tap != nil }

    static var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    /// Opens System Settings at the Accessibility pane with CamCycle listed.
    static func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        guard Self.hasAccessibilityPermission else {
            log.error("cannot start the event tap without Accessibility permission")
            return false
        }

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<GameModeHotKeys>.fromOpaque(refcon).takeUnretainedValue()
            return monitor.handle(type: type, event: event)
        }

        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            log.error("CGEvent.tapCreate failed")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.tap = tap
        runLoopSource = source
        log.info("event tap started")
        return true
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        CFMachPortInvalidate(tap)
        self.tap = nil
        runLoopSource = nil
        log.info("event tap stopped")
    }

    /// Runs on the main run loop, where the tap's source lives, so reading the
    /// main-thread binding store here is in order.
    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // The system disables a tap that takes too long or is interrupted;
        // re-arming it is the documented recovery.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown, !isSuspended else { return Unmanaged.passUnretained(event) }

        // Exact match on the four modifiers: `⌃⌘1` must not fire on `⌃⌥⌘1`.
        let combo = KeyCombo(
            keyCode: UInt32(event.getIntegerValueField(.keyboardEventKeycode)),
            modifiers: Modifiers(cgFlags: event.flags))
        guard let action = HotKeyManager.bindings.current.action(for: combo) else {
            return Unmanaged.passUnretained(event)
        }

        // A held key repeats; a toggle must not flip back and forth with it.
        // The repeats are still swallowed so the game never sees them.
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            DispatchQueue.main.async { self.perform(action) }
        }
        return nil
    }
}
