import AppKit
import Carbon.HIToolbox
import CoreGraphics

/// Modifier keys in a form that belongs to no framework.
///
/// The same combination has to be handed to Carbon (`RegisterEventHotKey`),
/// compared against a `CGEvent` in the game-mode tap, read from an `NSEvent`
/// while recording and written to UserDefaults. Each of those spells the
/// modifiers differently, so one small type owns every conversion and the rest
/// of the app never sees a framework's bit layout.
struct Modifiers: OptionSet, Codable, Hashable, Sendable {
    let rawValue: UInt8

    init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    static let control = Modifiers(rawValue: 1)
    static let option = Modifiers(rawValue: 2)
    static let shift = Modifiers(rawValue: 4)
    static let command = Modifiers(rawValue: 8)

    /// Shift alone is a typed character, not a shortcut; one of these has to
    /// be present for a combination to be registrable and unambiguous.
    var hasPrimaryModifier: Bool {
        !isDisjoint(with: [.control, .option, .command])
    }

    // MARK: Carbon

    var carbon: UInt32 {
        var flags: UInt32 = 0
        if contains(.control) { flags |= UInt32(controlKey) }
        if contains(.option) { flags |= UInt32(optionKey) }
        if contains(.shift) { flags |= UInt32(shiftKey) }
        if contains(.command) { flags |= UInt32(cmdKey) }
        return flags
    }

    // MARK: CoreGraphics

    /// Only the four modifier bits are read; caps lock, fn, the numeric-pad
    /// flag and the non-coalesced marker a `CGEvent` also carries are ignored,
    /// so a shortcut works whatever state those are in.
    init(cgFlags: CGEventFlags) {
        var result: Modifiers = []
        if cgFlags.contains(.maskControl) { result.insert(.control) }
        if cgFlags.contains(.maskAlternate) { result.insert(.option) }
        if cgFlags.contains(.maskShift) { result.insert(.shift) }
        if cgFlags.contains(.maskCommand) { result.insert(.command) }
        self = result
    }

    // MARK: AppKit

    init(nsFlags: NSEvent.ModifierFlags) {
        var result: Modifiers = []
        if nsFlags.contains(.control) { result.insert(.control) }
        if nsFlags.contains(.option) { result.insert(.option) }
        if nsFlags.contains(.shift) { result.insert(.shift) }
        if nsFlags.contains(.command) { result.insert(.command) }
        self = result
    }

    var nsFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.control) { flags.insert(.control) }
        if contains(.option) { flags.insert(.option) }
        if contains(.shift) { flags.insert(.shift) }
        if contains(.command) { flags.insert(.command) }
        return flags
    }
}

/// A physical key plus modifiers. The key code is layout-independent, so a
/// binding recorded on one keyboard layout fires on the same key under
/// another; only its displayed name changes.
struct KeyCombo: Codable, Hashable, Sendable {
    var keyCode: UInt32
    var modifiers: Modifiers

    init(keyCode: UInt32, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Convenience for the tables and tests: `⌃⌘` plus a key.
    static func controlCommand(_ keyCode: UInt32) -> KeyCombo {
        KeyCombo(keyCode: keyCode, modifiers: [.control, .command])
    }
}
