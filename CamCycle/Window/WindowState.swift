import Combine
import Foundation

/// What the window remembers about itself between launches: the section
/// that was open, whether the preview was collapsed, and which source row
/// was showing its controls. Kept apart from `AppModel` because none of it
/// is about sources — it is about where the user was looking.
final class WindowState: ObservableObject {

    private static let lastSectionKey = "LastSection"
    private static let previewCollapsedKey = "PreviewCollapsed"
    /// The key predates screens; its value is a `SourceID` raw value, which
    /// for a camera is what 2.3 wrote.
    private static let expandedSourceKey = "ExpandedCameraID"

    @Published var section: AppSection {
        didSet { defaults.set(section.rawValue, forKey: Self.lastSectionKey) }
    }

    @Published var previewCollapsed: Bool {
        didSet { defaults.set(previewCollapsed, forKey: Self.previewCollapsedKey) }
    }

    /// The source whose row is open on Preview & Sources. A single ID rather
    /// than a set is what makes "one row open at a time" true by construction.
    @Published var expandedSourceID: String? {
        didSet {
            if let expandedSourceID {
                defaults.set(expandedSourceID, forKey: Self.expandedSourceKey)
            } else {
                defaults.removeObject(forKey: Self.expandedSourceKey)
            }
        }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        section = AppSection(rawValue: defaults.integer(forKey: Self.lastSectionKey)) ?? .cameras
        previewCollapsed = defaults.bool(forKey: Self.previewCollapsedKey)
        expandedSourceID = defaults.string(forKey: Self.expandedSourceKey)
    }
}
