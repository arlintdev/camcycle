import Combine
import Foundation

/// What the window remembers about itself between launches: the section
/// that was open, whether the preview was collapsed, and which camera row
/// was showing its controls. Kept apart from `AppModel` because none of it
/// is about cameras — it is about where the user was looking.
final class WindowState: ObservableObject {

    private static let lastSectionKey = "LastSection"
    private static let previewCollapsedKey = "PreviewCollapsed"
    private static let expandedCameraKey = "ExpandedCameraID"

    @Published var section: AppSection {
        didSet { defaults.set(section.rawValue, forKey: Self.lastSectionKey) }
    }

    @Published var previewCollapsed: Bool {
        didSet { defaults.set(previewCollapsed, forKey: Self.previewCollapsedKey) }
    }

    /// The camera whose row is open on Preview & Cameras. A single ID rather
    /// than a set is what makes "one row open at a time" true by construction.
    @Published var expandedCameraID: String? {
        didSet {
            if let expandedCameraID {
                defaults.set(expandedCameraID, forKey: Self.expandedCameraKey)
            } else {
                defaults.removeObject(forKey: Self.expandedCameraKey)
            }
        }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        section = AppSection(rawValue: defaults.integer(forKey: Self.lastSectionKey)) ?? .cameras
        previewCollapsed = defaults.bool(forKey: Self.previewCollapsedKey)
        expandedCameraID = defaults.string(forKey: Self.expandedCameraKey)
    }
}
