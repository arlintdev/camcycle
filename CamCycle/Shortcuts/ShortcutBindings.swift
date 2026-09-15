import Combine
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "shortcuts")

/// Everything a global shortcut can do.
///
/// Encoded by a stable string identifier rather than a case index, so the
/// stored table survives cases being reordered or added.
enum ShortcutAction: Hashable, Codable, CaseIterable, Sendable {
    case selectCamera(Int)
    case cycleNext
    case toggleAutoSwitch
    case togglePause
    case toggleBeRightBack

    /// Sources 1–9 first, in the order the Shortcuts pane lists them. The
    /// case and its stored identifier keep their camera spelling so saved
    /// tables still decode.
    static let allCases: [ShortcutAction] =
        (1...9).map(ShortcutAction.selectCamera) + [.cycleNext, .toggleAutoSwitch, .togglePause, .toggleBeRightBack]

    var identifier: String {
        switch self {
        case .selectCamera(let position): return "camera.\(position)"
        case .cycleNext: return "cycle"
        case .toggleAutoSwitch: return "autoSwitch"
        case .togglePause: return "pause"
        case .toggleBeRightBack: return "brb"
        }
    }

    init?(identifier: String) {
        guard let match = ShortcutAction.allCases.first(where: { $0.identifier == identifier }) else { return nil }
        self = match
    }

    var title: String {
        switch self {
        case .selectCamera(let position): return "Source \(position)"
        case .cycleNext: return "Cycle to next source"
        case .toggleAutoSwitch: return "Auto-Switch"
        case .togglePause: return "Pause sharing"
        case .toggleBeRightBack: return "Be Right Back"
        }
    }

    var detail: String {
        switch self {
        case .selectCamera(let position): return "Switch to source \(position) in the list order"
        case .cycleNext: return "Skips overlay sources and screens not in the rotation"
        case .toggleAutoSwitch: return "Start or stop the rotation"
        case .togglePause: return "Release every camera and screen"
        case .toggleBeRightBack: return "Show or hide your card"
        }
    }

    // MARK: Codable

    init(from decoder: Decoder) throws {
        let identifier = try decoder.singleValueContainer().decode(String.self)
        guard let action = ShortcutAction(identifier: identifier) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath, debugDescription: "unknown shortcut action \(identifier)"))
        }
        self = action
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(identifier)
    }
}

/// The complete shortcut table: every action has exactly one combination and
/// no two actions share one.
///
/// Stored as a dictionary keyed by the action's identifier. An action missing
/// from a decoded table gets its default, so a table saved by an older version
/// still covers an action added later.
struct ShortcutBindings: Codable, Equatable, Sendable {

    private(set) var combos: [ShortcutAction: KeyCombo]

    /// `⌃⌘1`–`⌃⌘9`, `⌃⌘0`, `⌃⌘A`, `⌃⌘P`, `⌃⌘B` — US-layout key codes for the
    /// digit row, A, P and B.
    static let defaults: ShortcutBindings = {
        let digits: [UInt32] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
        var combos: [ShortcutAction: KeyCombo] = [:]
        for (offset, keyCode) in digits.enumerated() {
            combos[.selectCamera(offset + 1)] = .controlCommand(keyCode)
        }
        combos[.cycleNext] = .controlCommand(29)
        combos[.toggleAutoSwitch] = .controlCommand(0)
        combos[.togglePause] = .controlCommand(35)
        combos[.toggleBeRightBack] = .controlCommand(11)
        return ShortcutBindings(combos: combos)
    }()

    private init(combos: [ShortcutAction: KeyCombo]) {
        self.combos = combos
    }

    func combo(for action: ShortcutAction) -> KeyCombo? {
        combos[action]
    }

    func action(for combo: KeyCombo) -> ShortcutAction? {
        combos.first { $0.value == combo }?.key
    }

    func isDefault(_ action: ShortcutAction) -> Bool {
        combos[action] == Self.defaults.combos[action]
    }

    /// True when no two actions share a combination.
    var isConsistent: Bool {
        Set(combos.values).count == combos.count
    }

    mutating func set(_ combo: KeyCombo, for action: ShortcutAction) {
        combos[action] = combo
    }

    mutating func reset(_ action: ShortcutAction) {
        combos[action] = Self.defaults.combos[action]
    }

    // MARK: Codable

    init(from decoder: Decoder) throws {
        let stored = try decoder.singleValueContainer().decode([String: KeyCombo].self)
        var combos = Self.defaults.combos
        for (identifier, combo) in stored {
            guard let action = ShortcutAction(identifier: identifier) else { continue }
            combos[action] = combo
        }
        self.combos = combos
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Dictionary(uniqueKeysWithValues: combos.map { ($0.key.identifier, $0.value) }))
    }
}

enum ShortcutValidationError: Error, Equatable {
    /// No Control, Option or Command: the combination is a typed character.
    case needsModifier
    /// Another action already has this combination.
    case duplicate(ShortcutAction)
    /// macOS or the app itself owns this combination.
    case reserved

    var message: String {
        switch self {
        case .needsModifier: return "Add Control, Option or Command."
        case .duplicate(let action): return "Already used by \(action.title)."
        case .reserved: return "Reserved by macOS."
        }
    }
}

/// The one shortcut table, persisted, with the rules for changing it.
///
/// `HotKeyManager.bindings` holds the single instance; the Carbon hot keys,
/// the game-mode event tap, the menus and the Shortcuts pane all read
/// `current`, which is what keeps them from ever disagreeing. Main thread only.
final class ShortcutBindingsStore: ObservableObject {

    private static let defaultsKey = "ShortcutBindings"

    /// Combinations the system claims before any app sees them, or that the
    /// app menu needs for its own basic behaviour.
    private static let reserved: Set<KeyCombo> = [
        KeyCombo(keyCode: 12, modifiers: .command),  // ⌘Q
        KeyCombo(keyCode: 13, modifiers: .command),  // ⌘W
        KeyCombo(keyCode: 4, modifiers: .command),  // ⌘H
        KeyCombo(keyCode: 48, modifiers: .command),  // ⌘Tab
        KeyCombo(keyCode: 49, modifiers: .command),  // ⌘Space
    ]

    @Published private(set) var current: ShortcutBindings

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        current = Self.load(from: defaults)
    }

    func validate(_ combo: KeyCombo, for action: ShortcutAction) -> ShortcutValidationError? {
        guard combo.modifiers.hasPrimaryModifier else { return .needsModifier }
        guard !Self.reserved.contains(combo) else { return .reserved }
        if let owner = current.action(for: combo), owner != action {
            return .duplicate(owner)
        }
        return nil
    }

    func set(_ combo: KeyCombo, for action: ShortcutAction) throws {
        if let error = validate(combo, for: action) { throw error }
        guard current.combo(for: action) != combo else { return }
        current.set(combo, for: action)
        persist()
    }

    /// Fails only when the default now belongs to another action — the user
    /// moved it there, and taking it back silently would break that binding.
    func reset(_ action: ShortcutAction) throws {
        guard !current.isDefault(action), let combo = ShortcutBindings.defaults.combo(for: action) else { return }
        if let error = validate(combo, for: action) { throw error }
        current.reset(action)
        persist()
    }

    func resetAll() {
        guard current != .defaults else { return }
        current = .defaults
        persist()
    }

    // MARK: Persistence

    private func persist() {
        if current == .defaults {
            defaults.removeObject(forKey: Self.defaultsKey)
            return
        }
        do {
            defaults.set(try JSONEncoder().encode(current), forKey: Self.defaultsKey)
        } catch {
            log.error("could not encode the shortcut table: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A table that fails to decode, or that somehow holds a duplicate, is
    /// replaced by the defaults rather than registering half a table.
    private static func load(from defaults: UserDefaults) -> ShortcutBindings {
        guard let data = defaults.data(forKey: defaultsKey) else { return .defaults }
        do {
            let decoded = try JSONDecoder().decode(ShortcutBindings.self, from: data)
            guard decoded.isConsistent else {
                log.error("stored shortcut table has duplicate combinations; using defaults")
                return .defaults
            }
            return decoded
        } catch {
            log.error("could not decode the shortcut table; using defaults: \(error.localizedDescription, privacy: .public)")
            return .defaults
        }
    }
}
