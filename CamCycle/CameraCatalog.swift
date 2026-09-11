import AVFoundation
import Combine
import Foundation

/// Tracks the physical cameras available for cycling, and which one is active.
///
/// The CamCycle virtual camera is filtered out — feeding it back into itself
/// would be an infinite loop.
final class CameraCatalog: ObservableObject {

    @Published private(set) var cameras: [AVCaptureDevice] = []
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
        cameras = discovered

        // A disconnected camera should not leave the virtual camera stranded.
        if let selected, !cameras.contains(where: { $0.uniqueID == selected.uniqueID }) {
            select(cameras.first)
        } else if selected == nil {
            select(cameras.first)
        }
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

    func selectNext() {
        advance(through: cameras)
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

    func selectNextInRotation() {
        advance(through: rotationCameras)
    }

    private func advance(through list: [AVCaptureDevice]) {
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
