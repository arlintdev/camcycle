import AppKit
import Carbon.HIToolbox

/// Turns a `KeyCombo` into what the user sees: menu-style symbols for chips and
/// labels, the key-equivalent pair an `NSMenuItem` wants, and words for
/// VoiceOver.
///
/// Character keys are named through the current keyboard layout, so a
/// binding on key code 0 reads "A" on QWERTY and whatever that key prints on
/// the layout in use. Keys that print nothing get the glyphs the menu bar uses.
enum KeyComboFormatter {

    /// `⌃⌥⇧⌘` in the order macOS draws them, then the key.
    static func symbols(for combo: KeyCombo) -> String {
        modifierSymbols(combo.modifiers) + keyName(for: combo.keyCode)
    }

    /// "Control Command P" — for accessibility labels and hints.
    static func spoken(for combo: KeyCombo) -> String {
        var words: [String] = []
        if combo.modifiers.contains(.control) { words.append("Control") }
        if combo.modifiers.contains(.option) { words.append("Option") }
        if combo.modifiers.contains(.shift) { words.append("Shift") }
        if combo.modifiers.contains(.command) { words.append("Command") }
        words.append(SpecialKey(keyCode: combo.keyCode)?.spokenName ?? keyName(for: combo.keyCode))
        return words.joined(separator: " ")
    }

    /// What `NSMenuItem` needs to show and fire this combination; nil for a key
    /// the current layout cannot name, which a menu cannot display either.
    static func menuKeyEquivalent(for combo: KeyCombo) -> (key: String, mask: NSEvent.ModifierFlags)? {
        if let special = SpecialKey(keyCode: combo.keyCode) {
            return (special.menuKeyEquivalent, combo.modifiers.nsFlags)
        }
        guard let character = translated(keyCode: combo.keyCode) else { return nil }
        // AppKit wants the unshifted character with Shift in the mask, not
        // the shifted one.
        return (character.lowercased(), combo.modifiers.nsFlags)
    }

    // MARK: Pieces

    static func modifierSymbols(_ modifiers: Modifiers) -> String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        return result
    }

    static func keyName(for keyCode: UInt32) -> String {
        if let special = SpecialKey(keyCode: keyCode) { return special.symbol }
        if let character = translated(keyCode: keyCode) { return character.uppercased() }
        return "Key \(keyCode)"
    }

    /// The character the key prints with no modifiers on the current
    /// ASCII-capable layout, via `UCKeyTranslate`. Nil for keys that print
    /// nothing or when no layout data is available.
    private static func translated(keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let layoutData = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data

        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = layoutData.withUnsafeBytes { bytes -> OSStatus in
            guard let base = bytes.baseAddress else { return OSStatus(paramErr) }
            return UCKeyTranslate(
                base.assumingMemoryBound(to: UCKeyboardLayout.self),
                UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState, characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        let string = String(utf16CodeUnits: characters, count: length)
        // Control characters (Return, Tab, Escape…) are covered by `SpecialKey`;
        // anything else non-printing has no useful name.
        guard let scalar = string.unicodeScalars.first, !CharacterSet.controlCharacters.contains(scalar),
            !string.trimmingCharacters(in: .whitespaces).isEmpty
        else { return nil }
        return string
    }

    /// Keys that print nothing, or whose printed form is not what a menu shows.
    private struct SpecialKey {
        let symbol: String
        let spokenName: String
        let menuKeyEquivalent: String

        init?(keyCode: UInt32) {
            guard let entry = Self.table[keyCode] else { return nil }
            symbol = entry.symbol
            spokenName = entry.spoken
            menuKeyEquivalent = entry.menu
        }

        private static func function(_ number: Int, _ scalar: Int) -> (symbol: String, spoken: String, menu: String) {
            ("F\(number)", "F\(number)", String(Character(UnicodeScalar(scalar)!)))
        }

        private static let table: [UInt32: (symbol: String, spoken: String, menu: String)] = [
            36: ("↩", "Return", "\r"),
            48: ("⇥", "Tab", "\t"),
            49: ("Space", "Space", " "),
            51: ("⌫", "Delete", "\u{8}"),
            53: ("⎋", "Escape", "\u{1b}"),
            71: ("⌧", "Clear", String(Character(UnicodeScalar(NSClearLineFunctionKey)!))),
            76: ("⌅", "Enter", "\u{3}"),
            114: ("Help", "Help", String(Character(UnicodeScalar(NSHelpFunctionKey)!))),
            115: ("↖", "Home", String(Character(UnicodeScalar(NSHomeFunctionKey)!))),
            116: ("⇞", "Page Up", String(Character(UnicodeScalar(NSPageUpFunctionKey)!))),
            117: ("⌦", "Forward Delete", String(Character(UnicodeScalar(NSDeleteFunctionKey)!))),
            119: ("↘", "End", String(Character(UnicodeScalar(NSEndFunctionKey)!))),
            121: ("⇟", "Page Down", String(Character(UnicodeScalar(NSPageDownFunctionKey)!))),
            123: ("←", "Left Arrow", String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!))),
            124: ("→", "Right Arrow", String(Character(UnicodeScalar(NSRightArrowFunctionKey)!))),
            125: ("↓", "Down Arrow", String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))),
            126: ("↑", "Up Arrow", String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))),
            122: function(1, NSF1FunctionKey), 120: function(2, NSF2FunctionKey),
            99: function(3, NSF3FunctionKey), 118: function(4, NSF4FunctionKey),
            96: function(5, NSF5FunctionKey), 97: function(6, NSF6FunctionKey),
            98: function(7, NSF7FunctionKey), 100: function(8, NSF8FunctionKey),
            101: function(9, NSF9FunctionKey), 109: function(10, NSF10FunctionKey),
            103: function(11, NSF11FunctionKey), 111: function(12, NSF12FunctionKey),
            105: function(13, NSF13FunctionKey), 107: function(14, NSF14FunctionKey),
            113: function(15, NSF15FunctionKey), 106: function(16, NSF16FunctionKey),
            64: function(17, NSF17FunctionKey), 79: function(18, NSF18FunctionKey),
            80: function(19, NSF19FunctionKey), 90: function(20, NSF20FunctionKey),
        ]
    }
}
