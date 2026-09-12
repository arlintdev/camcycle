import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "effects-store")

/// UserDefaults persistence for effect settings and per-camera presets.
///
/// Slider drags produce dozens of writes a second; encoding JSON for each one
/// is pointless, so writes are coalesced onto a short timer and flushed
/// explicitly at quit. Main thread only, like the model that owns it.
final class EffectSettingsStore {

    private static let globalKey = "GlobalEffectSettings"
    private static let presetsKey = "CameraPresets"
    private static let bookmarkKey = "BeRightBackImageBookmark"
    /// The 1.x mirror switch. Read as the seed for cameras without a preset,
    /// never written again — writing it on a toggle would silently flip every
    /// camera that has no preset of its own yet.
    private static let legacyMirrorKey = "MirrorOutgoingImage"

    private static let coalescingDelay: DispatchTimeInterval = .milliseconds(250)

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private var pendingGlobal: EffectSettings?
    private var pendingPresets: [String: CameraPreset]?
    private var flushWorkItem: DispatchWorkItem?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var legacyMirrorDefault: Bool {
        defaults.bool(forKey: Self.legacyMirrorKey)
    }

    // MARK: Global settings

    /// The persisted global settings with a default camera preset and every
    /// session flag off. A blob that fails to decode is logged and replaced by
    /// defaults rather than crashing or blocking the pipeline.
    func loadGlobal() -> EffectSettings {
        guard let data = defaults.data(forKey: Self.globalKey) else { return EffectSettings() }
        do {
            return try decoder.decode(EffectSettings.self, from: data).clamped()
        } catch {
            log.error("could not decode effect settings; using defaults: \(error.localizedDescription, privacy: .public)")
            return EffectSettings()
        }
    }

    func saveGlobal(_ settings: EffectSettings) {
        pendingGlobal = settings.clamped()
        scheduleFlush()
    }

    // MARK: Presets

    func loadPresets() -> [String: CameraPreset] {
        guard let data = defaults.data(forKey: Self.presetsKey) else { return [:] }
        do {
            return try decoder.decode([String: CameraPreset].self, from: data).mapValues { $0.clamped() }
        } catch {
            log.error("could not decode camera presets; using none: \(error.localizedDescription, privacy: .public)")
            return [:]
        }
    }

    func savePresets(_ presets: [String: CameraPreset]) {
        pendingPresets = presets.mapValues { $0.clamped() }
        scheduleFlush()
    }

    // MARK: Be Right Back image

    func loadBookmark() -> Data? {
        defaults.data(forKey: Self.bookmarkKey)
    }

    /// Immediate: choosing an image is a single deliberate act, and a bookmark
    /// lost to a crash a moment later would be confusing.
    func saveBookmark(_ data: Data?) {
        if let data {
            defaults.set(data, forKey: Self.bookmarkKey)
        } else {
            defaults.removeObject(forKey: Self.bookmarkKey)
        }
    }

    // MARK: Flushing

    /// Writes whatever is pending now. Called at quit so nothing is lost to
    /// the coalescing delay.
    func flush() {
        flushWorkItem?.cancel()
        flushWorkItem = nil
        if let pendingGlobal {
            write(pendingGlobal, key: Self.globalKey)
            self.pendingGlobal = nil
        }
        if let pendingPresets {
            write(pendingPresets, key: Self.presetsKey)
            self.pendingPresets = nil
        }
    }

    private func scheduleFlush() {
        guard flushWorkItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in self?.flush() }
        flushWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.coalescingDelay, execute: item)
    }

    private func write<Value: Encodable>(_ value: Value, key: String) {
        do {
            defaults.set(try encoder.encode(value), forKey: key)
        } catch {
            log.error("could not encode \(key, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
