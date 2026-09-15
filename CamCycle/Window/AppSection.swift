import Foundation

/// The window's sections, in sidebar order.
///
/// Raw values are persisted as `LastSection` and the ⌘-key for each section
/// is its raw value. 2.3 retired the Overlay section and closed the gap, so
/// a value saved by 2.2 may open the neighbouring pane once; keeping the key
/// equal to the raw value was worth that one mis-open. The first case keeps
/// its 2.3 name — the section became *Preview & Sources* in 2.4 — because
/// the raw value is what is stored, not the name.
enum AppSection: Int, CaseIterable, Identifiable {
    case cameras = 1
    case effects = 2
    case autoSwitch = 3
    case shortcuts = 4
    case extensionStatus = 5
    case preferences = 6

    enum Group: String, CaseIterable {
        case output = "Output"
        case automation = "Automation"
        case system = "System"

        var sections: [AppSection] { AppSection.allCases.filter { $0.group == self } }
    }

    var id: Int { rawValue }

    var group: Group {
        switch self {
        case .cameras, .effects: return .output
        case .autoSwitch, .shortcuts: return .automation
        case .extensionStatus, .preferences: return .system
        }
    }

    var title: String {
        switch self {
        case .cameras: return "Preview & Sources"
        case .effects: return "Effects"
        case .autoSwitch: return "Auto-Switch"
        case .shortcuts: return "Shortcuts"
        case .extensionStatus: return "Extension & Status"
        case .preferences: return "Preferences"
        }
    }

    var subtitle: String {
        switch self {
        case .cameras:
            return "Build the shot: the main picture, up to three overlays, and what each one looks like — cameras, displays and windows alike."
        case .effects: return "Applied before the frame leaves CamCycle, so every app sees them."
        case .autoSwitch: return "Rotate through your sources on a timer."
        case .shortcuts: return "Global keys that work in every app."
        case .extensionStatus: return "The virtual camera other apps see, and what feeds it."
        case .preferences: return "How CamCycle looks and starts."
        }
    }

    var symbol: String {
        switch self {
        case .cameras: return "video.fill"
        case .effects: return "wand.and.stars"
        case .autoSwitch: return "arrow.triangle.2.circlepath"
        case .shortcuts: return "keyboard"
        case .extensionStatus: return "puzzlepiece.extension"
        case .preferences: return "gearshape"
        }
    }

    /// The digit after ⌘ that opens this section.
    var commandKey: String { String(rawValue) }

    var next: AppSection? {
        AppSection(rawValue: rawValue + 1)
    }

    var previous: AppSection? {
        AppSection(rawValue: rawValue - 1)
    }
}
