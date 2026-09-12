import Foundation

/// The window's sections, in sidebar order.
///
/// Raw values are persisted as `LastSection`, so they are fixed for good;
/// the ⌘-key for each section is its raw value.
enum AppSection: Int, CaseIterable, Identifiable {
    case cameras = 1
    case effects = 2
    case overlay = 3
    case autoSwitch = 4
    case shortcuts = 5
    case extensionStatus = 6
    case preferences = 7

    enum Group: String, CaseIterable {
        case output = "Output"
        case automation = "Automation"
        case system = "System"

        var sections: [AppSection] { AppSection.allCases.filter { $0.group == self } }
    }

    var id: Int { rawValue }

    var group: Group {
        switch self {
        case .cameras, .effects, .overlay: return .output
        case .autoSwitch, .shortcuts: return .automation
        case .extensionStatus, .preferences: return .system
        }
    }

    var title: String {
        switch self {
        case .cameras: return "Preview & Cameras"
        case .effects: return "Effects"
        case .overlay: return "Overlay"
        case .autoSwitch: return "Auto-Switch"
        case .shortcuts: return "Shortcuts"
        case .extensionStatus: return "Extension & Status"
        case .preferences: return "Preferences"
        }
    }

    var subtitle: String {
        switch self {
        case .cameras: return "What other apps receive, and which camera feeds it."
        case .effects: return "Applied before the frame leaves CamCycle, so every app sees them."
        case .overlay: return "A second camera as a picture-in-picture inset."
        case .autoSwitch: return "Rotate through your cameras on a timer."
        case .shortcuts: return "Global keys that work in every app."
        case .extensionStatus: return "The virtual camera other apps see, and what feeds it."
        case .preferences: return "How CamCycle looks and starts."
        }
    }

    var symbol: String {
        switch self {
        case .cameras: return "video.fill"
        case .effects: return "wand.and.stars"
        case .overlay: return "pip"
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
