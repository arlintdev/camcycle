import AppKit
import Foundation

/// Custom shortcuts: recording, rebinding and the labels every menu and chip
/// shows. The table itself lives in `HotKeyManager.bindings`; `shortcuts`
/// mirrors it so SwiftUI and the menus update together.
extension AppModel {

    var isRecordingShortcut: Bool { recordingShortcut != nil }

    // MARK: Recording

    /// Suspends both delivery mechanisms so the keystroke being recorded is
    /// captured rather than acted on. Starting a second recorder simply moves
    /// the session to it; the first one notices and stops its monitors.
    func beginShortcutRecording(for action: ShortcutAction) {
        if recordingShortcut == nil {
            setShortcutDeliverySuspended(true)
        }
        recordingShortcut = action
    }

    /// No-op unless `action` is the one recording, so a recorder that was
    /// superseded cannot end its successor's session.
    func endShortcutRecording(for action: ShortcutAction) {
        guard recordingShortcut == action else { return }
        recordingShortcut = nil
        setShortcutDeliverySuspended(false)
    }

    // MARK: Changing the table

    /// Validates, persists and re-registers in one step; throws a
    /// `ShortcutValidationError` and changes nothing otherwise.
    func rebind(_ action: ShortcutAction, to combo: KeyCombo) throws {
        try HotKeyManager.bindings.set(combo, for: action)
    }

    func resetShortcut(_ action: ShortcutAction) throws {
        try HotKeyManager.bindings.reset(action)
    }

    func resetAllShortcuts() {
        HotKeyManager.bindings.resetAll()
    }

    var shortcutsAreDefault: Bool {
        shortcuts == .defaults
    }

    // MARK: Labels

    /// `⌃⌘P` — for chips, tooltips and the status menu.
    func shortcutLabel(for action: ShortcutAction) -> String {
        shortcuts.combo(for: action).map(KeyComboFormatter.symbols(for:)) ?? ""
    }

    /// "Control Command P" — for VoiceOver.
    func shortcutSpokenLabel(for action: ShortcutAction) -> String {
        shortcuts.combo(for: action).map(KeyComboFormatter.spoken(for:)) ?? ""
    }

    func defaultShortcutLabel(for action: ShortcutAction) -> String {
        ShortcutBindings.defaults.combo(for: action).map(KeyComboFormatter.symbols(for:)) ?? ""
    }

    /// 1-based, matching the menu order; nil beyond the ninth source, which
    /// has no shortcut.
    func shortcutLabel(forSourceAt position: Int) -> String? {
        position <= 9 ? shortcutLabel(for: .selectCamera(position)) : nil
    }

    /// The key equivalent an `NSMenuItem` shows for `action`, or nil when the
    /// current layout has no name for the key.
    func menuKeyEquivalent(for action: ShortcutAction) -> (key: String, mask: NSEvent.ModifierFlags)? {
        shortcuts.combo(for: action).flatMap(KeyComboFormatter.menuKeyEquivalent(for:))
    }
}
