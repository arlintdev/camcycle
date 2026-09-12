import Combine
import Foundation

/// What the window remembers about itself between launches: the section
/// that was open and whether the preview was collapsed. Kept apart from
/// `AppModel` because none of it is about cameras.
final class WindowState: ObservableObject {

    private static let lastSectionKey = "LastSection"
    private static let previewCollapsedKey = "PreviewCollapsed"

    @Published var section: AppSection {
        didSet { defaults.set(section.rawValue, forKey: Self.lastSectionKey) }
    }

    @Published var previewCollapsed: Bool {
        didSet { defaults.set(previewCollapsed, forKey: Self.previewCollapsedKey) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        section = AppSection(rawValue: defaults.integer(forKey: Self.lastSectionKey)) ?? .cameras
        previewCollapsed = defaults.bool(forKey: Self.previewCollapsedKey)
    }
}
