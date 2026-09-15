import AVFoundation
import CoreGraphics
import Foundation
import ScreenCaptureKit
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "sources")

// MARK: - Identity

/// What a role, a layer, a preset, a rotation entry or a shortcut names.
///
/// The raw value is the persisted spelling. For a camera it is the bare
/// `AVCaptureDevice.uniqueID`, so every value a 2.3 install wrote — the
/// selection, the exclusions, the presets, the layers — decodes as a camera
/// without a migration; screens carry a `screen:` prefix a camera's unique ID
/// never has, so the two cannot collide.
struct SourceID: Hashable, Codable, Sendable, RawRepresentable, CustomStringConvertible {

    enum Kind: Hashable, Sendable {
        case camera(uniqueID: String)
        /// `CGDisplayCreateUUIDFromDisplayID`, as an uppercase string.
        case display(uuid: String)
        /// A UUID minted when the picker returned; window IDs themselves are
        /// not stable across launches.
        case window(token: String)
        case application(bundleIdentifier: String)
    }

    private static let screenPrefix = "screen:"
    private static let displayPrefix = "display:"
    private static let windowPrefix = "window:"
    private static let applicationPrefix = "app:"

    let rawValue: String

    /// Never fails: an unknown `screen:` spelling from a later version reads
    /// as a window token, which the catalog lists as unavailable rather than
    /// crashing on.
    init(rawValue: String) {
        self.rawValue = rawValue
    }

    static func camera(_ uniqueID: String) -> SourceID {
        SourceID(rawValue: uniqueID)
    }

    static func display(uuid: String) -> SourceID {
        SourceID(rawValue: screenPrefix + displayPrefix + uuid)
    }

    static func window(token: String) -> SourceID {
        SourceID(rawValue: screenPrefix + windowPrefix + token)
    }

    static func application(bundleIdentifier: String) -> SourceID {
        SourceID(rawValue: screenPrefix + applicationPrefix + bundleIdentifier)
    }

    var kind: Kind {
        guard rawValue.hasPrefix(Self.screenPrefix) else { return .camera(uniqueID: rawValue) }
        let rest = String(rawValue.dropFirst(Self.screenPrefix.count))
        if rest.hasPrefix(Self.displayPrefix) {
            return .display(uuid: String(rest.dropFirst(Self.displayPrefix.count)))
        }
        if rest.hasPrefix(Self.applicationPrefix) {
            return .application(bundleIdentifier: String(rest.dropFirst(Self.applicationPrefix.count)))
        }
        if rest.hasPrefix(Self.windowPrefix) {
            return .window(token: String(rest.dropFirst(Self.windowPrefix.count)))
        }
        return .window(token: rest)
    }

    var isScreen: Bool {
        rawValue.hasPrefix(Self.screenPrefix)
    }

    /// For logs and diagnostics only; the raw value is what is stored.
    var description: String {
        isScreen ? rawValue : "cam:" + rawValue
    }
}

// MARK: - Screen source record

/// A display, window or application the user can share. Displays are
/// automatic — the catalog makes one per connected screen — windows and
/// applications come from the picker and persist.
struct ScreenSource: Equatable, Codable, Sendable, Identifiable {

    enum Target: Equatable, Sendable {
        case display(uuid: String)
        /// `windowID` is the last one seen: a hint for re-matching after a
        /// launch, never trusted on its own.
        case window(bundleIdentifier: String, title: String, windowID: CGWindowID?)
        case application(bundleIdentifier: String)
    }

    let id: SourceID
    var target: Target
    /// "Display 1", "Display 2 (Studio Display)", "Apple — Safari", "Keynote".
    /// Displays are renamed on every refresh; picked sources keep the name the
    /// picker saw.
    var name: String
    var showsCursor = true

    init(display uuid: String, name: String) {
        id = .display(uuid: uuid)
        target = .display(uuid: uuid)
        self.name = name
    }

    init(window: SCWindow) {
        let bundleIdentifier = window.owningApplication?.bundleIdentifier ?? ""
        let title = window.title ?? ""
        id = .window(token: UUID().uuidString)
        target = .window(bundleIdentifier: bundleIdentifier, title: title, windowID: window.windowID)
        name = Self.windowName(title: title, application: window.owningApplication?.applicationName ?? "")
    }

    init(application: SCRunningApplication) {
        id = .application(bundleIdentifier: application.bundleIdentifier)
        target = .application(bundleIdentifier: application.bundleIdentifier)
        name = application.applicationName.isEmpty ? application.bundleIdentifier : application.applicationName
    }

    /// "Title — App"; a window without a title is named after its app alone,
    /// and one without an app after its title.
    static func windowName(title: String, application: String) -> String {
        switch (title.isEmpty, application.isEmpty) {
        case (false, false): return "\(title) — \(application)"
        case (false, true): return title
        case (true, false): return application
        case (true, true): return "Window"
        }
    }

    var isDisplay: Bool {
        if case .display = target { return true }
        return false
    }

    /// "Display" / "Window" / "App", for accessibility labels and diagnostics.
    var kindTitle: String {
        Self.kindTitle(of: target)
    }

    private static func kindTitle(of target: Target) -> String {
        switch target {
        case .display: return "Display"
        case .window: return "Window"
        case .application: return "App"
        }
    }

    // MARK: Codable

    /// Flat, one shape per kind, decoded field by field with defaults like
    /// every 2.x struct. `id` and `kind` are required: a record without them
    /// is malformed and the store drops that record, not the array.
    private enum CodingKeys: String, CodingKey {
        case id, kind, uuid, bundleIdentifier, title, windowID, name, showsCursor
    }

    private static let displayKind = "display"
    private static let windowKind = "window"
    private static let applicationKind = "application"

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = SourceID(rawValue: try container.decode(String.self, forKey: .id))
        let kind = try container.decode(String.self, forKey: .kind)
        let decodedTarget: Target
        switch kind {
        case Self.displayKind:
            decodedTarget = .display(uuid: try container.decodeIfPresent(String.self, forKey: .uuid) ?? "")
        case Self.windowKind:
            decodedTarget = .window(
                bundleIdentifier: try container.decodeIfPresent(String.self, forKey: .bundleIdentifier) ?? "",
                title: try container.decodeIfPresent(String.self, forKey: .title) ?? "",
                windowID: try container.decodeIfPresent(CGWindowID.self, forKey: .windowID))
        case Self.applicationKind:
            decodedTarget = .application(
                bundleIdentifier: try container.decodeIfPresent(String.self, forKey: .bundleIdentifier) ?? "")
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: container, debugDescription: "unknown screen source kind \(kind)")
        }
        target = decodedTarget
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? Self.kindTitle(of: decodedTarget)
        showsCursor = try container.decodeIfPresent(Bool.self, forKey: .showsCursor) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id.rawValue, forKey: .id)
        switch target {
        case .display(let uuid):
            try container.encode(Self.displayKind, forKey: .kind)
            try container.encode(uuid, forKey: .uuid)
        case .window(let bundleIdentifier, let title, let windowID):
            try container.encode(Self.windowKind, forKey: .kind)
            try container.encode(bundleIdentifier, forKey: .bundleIdentifier)
            try container.encode(title, forKey: .title)
            try container.encodeIfPresent(windowID, forKey: .windowID)
        case .application(let bundleIdentifier):
            try container.encode(Self.applicationKind, forKey: .kind)
            try container.encode(bundleIdentifier, forKey: .bundleIdentifier)
        }
        try container.encode(name, forKey: .name)
        try container.encode(showsCursor, forKey: .showsCursor)
    }
}

// MARK: - A listed source

/// One thing in the sources list: a connected camera, a connected display, or
/// a picked window or application (available or not).
struct Source: Identifiable, Equatable {

    enum Kind {
        case camera(AVCaptureDevice)
        case screen(ScreenSource)
    }

    let kind: Kind
    let id: SourceID
    /// A camera's de-duplicated name, as before; a screen's record name.
    let displayName: String
    /// False only for a picked window or application whose target cannot be
    /// found right now. Cameras and displays are listed only while connected,
    /// so for them this is always true.
    let isAvailable: Bool

    init(_ device: AVCaptureDevice) {
        kind = .camera(device)
        id = .camera(device.uniqueID)
        displayName = device.displayName
        isAvailable = true
    }

    init(_ screen: ScreenSource, isAvailable: Bool) {
        kind = .screen(screen)
        id = screen.id
        displayName = screen.name
        self.isAvailable = isAvailable
    }

    var device: AVCaptureDevice? {
        if case .camera(let device) = kind { return device }
        return nil
    }

    var screen: ScreenSource? {
        if case .screen(let screen) = kind { return screen }
        return nil
    }

    var isScreen: Bool {
        screen != nil
    }

    /// The row's type glyph.
    var symbolName: String {
        switch kind {
        case .camera(let device):
            switch device.deviceType {
            case .builtInWideAngleCamera: return "laptopcomputer"
            case .continuityCamera: return "iphone"
            case .deskViewCamera: return "iphone.landscape"
            case .external: return "web.camera"
            default: return "video"
            }
        case .screen(let screen):
            switch screen.target {
            case .display: return "display"
            case .window: return "macwindow"
            case .application: return "macwindow.on.rectangle"
            }
        }
    }

    /// The first word of a row's accessibility label: "Camera" / "Display" /
    /// "Window" / "App".
    var kindDescription: String {
        switch kind {
        case .camera: return "Camera"
        case .screen(let screen): return screen.kindTitle
        }
    }

    /// A device is identified by its unique ID, which is the source's ID, so
    /// for a camera identity plus name is the whole comparison; a screen
    /// compares its record too, so a renamed display, a re-chosen window or
    /// a cursor toggle publishes a new list.
    static func == (lhs: Source, rhs: Source) -> Bool {
        lhs.id == rhs.id && lhs.isAvailable == rhs.isAvailable && lhs.displayName == rhs.displayName
            && lhs.screen == rhs.screen
    }
}

// MARK: - Persistence

/// UserDefaults persistence for picked screen sources and the screen-only
/// keys around them. Immediate writes, unlike the effects store: these are
/// single deliberate acts, not slider drags. Main thread only.
final class ScreenSourceStore {

    private static let sourcesKey = "ScreenSources"
    private static let rotationKey = "ScreenSourcesInRotation"
    private static let requestedKey = "ScreenRecordingRequested"

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// One malformed record is dropped and the rest kept, so a record written
    /// by a later version cannot take the user's other windows with it.
    func load() -> [ScreenSource] {
        guard let data = defaults.data(forKey: Self.sourcesKey) else { return [] }
        do {
            return try decoder.decode([LenientRecord].self, from: data).compactMap(\.source)
        } catch {
            log.error("could not decode screen sources; using none: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// A display record is written only while it differs from the default —
    /// the cursor hidden — so an untouched display writes nothing.
    func save(_ sources: [ScreenSource]) {
        let kept = sources.filter { !$0.isDisplay || !$0.showsCursor }
        if kept.isEmpty {
            defaults.removeObject(forKey: Self.sourcesKey)
            return
        }
        do {
            defaults.set(try encoder.encode(kept), forKey: Self.sourcesKey)
        } catch {
            log.error("could not encode screen sources: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Screens are opt-in to the rotation, so this is an inclusion list — the
    /// opposite of the cameras' exclusion list, on purpose.
    var screensInRotation: Set<String> {
        Set(defaults.stringArray(forKey: Self.rotationKey) ?? [])
    }

    func saveScreensInRotation(_ included: Set<String>) {
        defaults.set(Array(included).sorted(), forKey: Self.rotationKey)
    }

    /// CoreGraphics has no "not determined" answer for Screen Recording, so
    /// the store remembers that a request was made in this or an earlier
    /// launch; before that, a refusal reads as "not yet asked".
    var screenRecordingRequested: Bool {
        defaults.bool(forKey: Self.requestedKey)
    }

    func markScreenRecordingRequested() {
        defaults.set(true, forKey: Self.requestedKey)
    }

    /// Decodes to nil rather than throwing, so the array decode survives one
    /// bad element.
    private struct LenientRecord: Decodable {
        let source: ScreenSource?

        init(from decoder: Decoder) throws {
            source = try? ScreenSource(from: decoder)
        }
    }
}
