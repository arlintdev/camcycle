import AVFoundation
import Combine
import Foundation

/// Tracks the physical cameras available for cycling, and which one is active.
///
/// The CamCycle virtual camera is filtered out — feeding it back into itself
/// would be an infinite loop.
final class CameraCatalog: ObservableObject {

    @Published private(set) var cameras: [AVCaptureDevice] = []

    /// Names to show for devices whose `localizedName` collides with another's
    /// — two iPhones both called "Austin's iPhone Camera", say. The model
    /// identifier is appended because it is the one stable, honest way to tell
    /// them apart. Rebuilt on every refresh; read from the main thread.
    private(set) static var displayNames: [String: String] = [:]
    @Published private(set) var selected: AVCaptureDevice?
    @Published private(set) var excludedFromRotation: Set<String> = []

    /// Remembers the last choice across launches, keyed by device unique ID.
    private static let selectionDefaultsKey = "SelectedCameraUniqueID"

    /// Cameras the user has taken out of the auto-switch rotation. Stored as
    /// exclusions so a newly plugged-in camera joins the rotation by default.
    private static let excludedDefaultsKey = "ExcludedFromRotation"

    private let discoverySession: AVCaptureDevice.DiscoverySession
    private var observers: [NSObjectProtocol] = []

    var onSelectionChange: ((AVCaptureDevice?) -> Void)?

    /// Cameras a disconnect fallback passes over when it can — the enabled
    /// overlays', supplied by the model the way `selectNext(skipping:)` gets
    /// them — so losing the main camera does not turn an overlay off while a
    /// camera with no role is available.
    var fallbackSkipping: (() -> Set<String>)?

    init() {
        var deviceTypes: [AVCaptureDevice.DeviceType] = [
            .builtInWideAngleCamera,
            .external,
            .continuityCamera,
        ]
        if #available(macOS 13.0, *) {
            deviceTypes.append(.deskViewCamera)
        }
        discoverySession = AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes, mediaType: .video, position: .unspecified)

        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.refresh()
                })
        }

        excludedFromRotation = Set(
            UserDefaults.standard.stringArray(forKey: Self.excludedDefaultsKey) ?? [])

        refresh()
        restoreSelection()
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: Enumeration

    func refresh() {
        let discovered = discoverySession.devices.filter { device in
            device.localizedName != CamCycleConstants.deviceLocalizedName
                && device.uniqueID != CamCycleConstants.deviceUID
        }
        guard discovered.map(\.uniqueID) != cameras.map(\.uniqueID) else { return }

        var counts: [String: Int] = [:]
        for device in discovered { counts[device.localizedName, default: 0] += 1 }
        Self.displayNames = Dictionary(uniqueKeysWithValues: discovered.map { device in
            let name = counts[device.localizedName, default: 0] > 1
                ? "\(device.localizedName) (\(device.modelID))"
                : device.localizedName
            return (device.uniqueID, name)
        })

        cameras = discovered

        // A disconnected camera should not leave the virtual camera stranded.
        if selected == nil || !cameras.contains(where: { $0.uniqueID == selected?.uniqueID }) {
            select(fallbackCamera)
        }
    }

    /// The first camera without a role; an overlay's camera only when
    /// nothing else is connected, because a main camera matters more than an
    /// inset.
    private var fallbackCamera: AVCaptureDevice? {
        let skipping = fallbackSkipping?() ?? []
        return cameras.first { !skipping.contains($0.uniqueID) } ?? cameras.first
    }

    // MARK: Selection

    func select(_ device: AVCaptureDevice?) {
        guard selected?.uniqueID != device?.uniqueID else { return }
        selected = device
        UserDefaults.standard.set(device?.uniqueID, forKey: Self.selectionDefaultsKey)
        onSelectionChange?(device)
    }

    /// Selects by 1-based position, matching the `⌃⌘1` … `⌃⌘9` hotkeys.
    func select(index: Int) {
        guard cameras.indices.contains(index - 1) else { return }
        select(cameras[index - 1])
    }

    /// Cycles to the next camera, leaving out `skipping` — the overlay camera,
    /// which landing on would only swap the two.
    func selectNext(skipping: Set<String> = []) {
        advance(through: cameras, skipping: skipping)
    }

    // MARK: Auto-switch rotation

    /// The cameras auto-switch moves between. Falls back to every camera if the
    /// user has excluded them all, so the rotation can never strand itself.
    var rotationCameras: [AVCaptureDevice] {
        let included = cameras.filter { !excludedFromRotation.contains($0.uniqueID) }
        return included.isEmpty ? cameras : included
    }

    func isInRotation(_ device: AVCaptureDevice) -> Bool {
        !excludedFromRotation.contains(device.uniqueID)
    }

    func setRotation(_ included: Bool, for device: AVCaptureDevice) {
        if included {
            excludedFromRotation.remove(device.uniqueID)
        } else {
            excludedFromRotation.insert(device.uniqueID)
        }
        UserDefaults.standard.set(
            Array(excludedFromRotation), forKey: Self.excludedDefaultsKey)
    }

    func selectNextInRotation(skipping: Set<String> = []) {
        advance(through: rotationCameras, skipping: skipping)
    }

    private func advance(through candidates: [AVCaptureDevice], skipping: Set<String>) {
        let list = candidates.filter { !skipping.contains($0.uniqueID) }
        guard !list.isEmpty else { return }
        guard let selected,
            let current = list.firstIndex(where: { $0.uniqueID == selected.uniqueID })
        else {
            select(list[0])
            return
        }
        select(list[(current + 1) % list.count])
    }

    private func restoreSelection() {
        guard let savedID = UserDefaults.standard.string(forKey: Self.selectionDefaultsKey),
            let saved = cameras.first(where: { $0.uniqueID == savedID })
        else { return }
        select(saved)
    }
}


extension AVCaptureDevice {
    /// `localizedName`, made unique among the currently attached cameras.
    var displayName: String {
        CameraCatalog.displayNames[uniqueID] ?? localizedName
    }
}
