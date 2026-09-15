import AVFoundation
import Foundation

/// Camera roles and overlay layers: which camera is main, which are insets,
/// and everything a layer card or a drag on the preview can change. Every
/// write goes through `updateEffects`, which clamps and enforces the role
/// rules, so no intent here needs to know them.
extension AppModel {

    // MARK: Roles

    func role(of device: AVCaptureDevice) -> CameraRole {
        if isSelected(device) { return .main }
        if let index = layerIndex(for: device) {
            return .overlay(index: index, enabled: effects.layers[index].enabled)
        }
        return .none
    }

    /// What the role control shows as chosen. A disabled layer reads as *Off*;
    /// the row's badge and note carry the rest.
    func roleChoice(of device: AVCaptureDevice) -> RoleChoice {
        switch role(of: device) {
        case .main: return .main
        case .overlay(_, let enabled): return enabled ? .overlay : .off
        case .none: return .off
        }
    }

    func layerIndex(for device: AVCaptureDevice) -> Int? {
        effects.layers.firstIndex { $0.cameraUniqueID == device.uniqueID }
    }

    /// Why a role option is unavailable for this camera; nil when it can be
    /// chosen. Drives the control's `.disabled` and `.help`.
    func roleUnavailableReason(_ choice: RoleChoice, for device: AVCaptureDevice) -> String? {
        let isMain = isSelected(device)
        switch choice {
        case .main:
            return isMain ? "Already the main camera" : nil
        case .overlay:
            if isMain { return "Choose another main camera first" }
            if layerIndex(for: device) == nil, effects.layers.count >= OverlayLayer.maximumCount {
                return overlayLimitReason
            }
            return nil
        case .off:
            return isMain ? "There is always a main camera" : nil
        }
    }

    /// Names a parked slot when there is one: a layer disabled by the
    /// main-camera conflict still counts, and the row holding it is the main
    /// row, where "turn one off" cannot be followed — so the tooltip says
    /// where the slot is and that *Remove* frees it.
    private var overlayLimitReason: String {
        guard let parked = layers.first(where: { !$0.layer.enabled }) else {
            return "Three overlays are the limit. Turn one off first."
        }
        let location = parked.device.map { "on \($0.displayName)'s row" } ?? "and its camera is not connected"
        return "Three overlays are the limit — remove one. Overlay \(parked.index + 1) is off \(location)."
    }

    /// *Main* selects the camera with explicit-choice semantics; *Overlay*
    /// re-enables the camera's layer or appends a new one in the next free
    /// slot, at the first corner no enabled layer already occupies; *Off*
    /// removes the layer. Disabled layers arise only from a main-camera
    /// conflict, never from this.
    func setRole(_ choice: RoleChoice, for device: AVCaptureDevice) {
        guard !isSelected(device) else { return }
        switch choice {
        case .main:
            selectCamera(device)
        case .overlay:
            updateEffects { settings in
                if let index = settings.layers.firstIndex(where: { $0.cameraUniqueID == device.uniqueID }) {
                    settings.layers[index].enabled = true
                } else if settings.layers.count < OverlayLayer.maximumCount {
                    let taken = Set(settings.layers.compactMap { layer -> Corner? in
                        guard layer.enabled, case .corner(let corner) = layer.placement else { return nil }
                        return corner
                    })
                    let corner = OverlayLayer.defaultCorner(avoiding: taken)
                    settings.layers.append(OverlayLayer(cameraUniqueID: device.uniqueID, placement: .corner(corner)))
                }
            }
        case .off:
            updateEffects { $0.layers.removeAll { $0.cameraUniqueID == device.uniqueID } }
        }
    }

    // MARK: Layer settings

    func setLayerPlacement(_ placement: LayerPlacement, at index: Int) {
        updateLayer(at: index) { $0.placement = placement }
    }

    func setLayerSize(_ fraction: Double, at index: Int) {
        updateLayer(at: index) { $0.sizeFraction = fraction }
    }

    func setLayerRotation(_ rotation: Rotation, at index: Int) {
        updateLayer(at: index) { $0.rotation = rotation }
    }

    func setLayerMirror(_ mirrored: Bool, at index: Int) {
        updateLayer(at: index) { $0.isMirrored = mirrored }
    }

    func setLayerCornerRadius(_ radius: Double, at index: Int) {
        updateLayer(at: index) { $0.cornerRadius = radius }
    }

    func setLayerBorder(_ border: OverlayBorder, at index: Int) {
        updateLayer(at: index) { $0.border = border }
    }

    /// List order is z-order, so this is also what "Send backward" and "Bring
    /// forward" do. The engine's slots follow the indices, so the two slots
    /// involved reopen their cameras.
    func moveLayer(from source: Int, to destination: Int) {
        guard source != destination, effects.layers.indices.contains(source),
            effects.layers.indices.contains(destination)
        else { return }
        updateEffects { settings in
            let layer = settings.layers.remove(at: source)
            settings.layers.insert(layer, at: destination)
        }
    }

    /// Placement, size, rotation, mirror, radius and border back to their
    /// defaults; the camera and `enabled` are kept.
    func resetLayer(at index: Int) {
        updateLayer(at: index) { layer in
            var reset = OverlayLayer(cameraUniqueID: layer.cameraUniqueID)
            reset.enabled = layer.enabled
            layer = reset
        }
    }

    /// The not-connected row's *Remove*, and what `setRole(.off)` does.
    func removeLayer(at index: Int) {
        guard effects.layers.indices.contains(index) else { return }
        updateEffects { $0.layers.remove(at: index) }
    }

    /// Moves the inset's centre by `(dx, dy)` in normalised units — a corner
    /// becomes a free position first. The clamp in `updateEffects` keeps the
    /// result inside the safe rectangle.
    func nudgeLayer(at index: Int, dx: Double, dy: Double) {
        guard effects.layers.indices.contains(index) else { return }
        let center = layerCenter(at: index)
        setLayerPlacement(.free(x: Double(center.x) + dx, y: Double(center.y) + dy), at: index)
    }

    /// The normalised top-down centre a layer occupies now — the corner's, or
    /// the free value — for the nudge and the drag start.
    func layerCenter(at index: Int) -> CGPoint {
        guard effects.layers.indices.contains(index) else { return CGPoint(x: 0.5, y: 0.5) }
        let layer = effects.layers[index]
        switch layer.placement {
        case .free(let x, let y):
            return CGPoint(x: x, y: y)
        case .corner(let corner):
            return FrameGeometry.normalizedCenter(
                of: corner, sizeFraction: layer.sizeFraction, safeArea: safeAreaRect, output: EffectSettings.outputRect)
        }
    }

    /// The safe rectangle in output pixels — the space every placement is
    /// expressed in, shared with the processor and the preview's hit-testing.
    var safeAreaRect: CGRect {
        effects.framing.safeArea.rect(in: EffectSettings.outputRect)
    }

    /// Only judged while live frames are flowing: a paused pipeline or the Be
    /// Right Back card has nothing to say about an overlay camera.
    func layerNotDelivering(at index: Int) -> Bool {
        guard layers.indices.contains(index), layers[index].layer.enabled, layers[index].device != nil,
            isPreviewActive, !isPaused, !isBeRightBack, pipelineStats.framesPerSecond > 0
        else { return false }
        let ages = pipelineStats.overlayFrameAges
        let age = ages.indices.contains(index) ? ages[index] : nil
        return (age ?? .infinity) > 1
    }

    private func updateLayer(at index: Int, _ change: (inout OverlayLayer) -> Void) {
        guard effects.layers.indices.contains(index) else { return }
        updateEffects { change(&$0.layers[index]) }
    }

    // MARK: Rules

    /// Cameras that cycling and the rotation must not land on: every enabled
    /// layer's. A disabled layer's camera is back in the rotation.
    var overlaySkipSet: Set<String> {
        Set(effects.layers.filter(\.enabled).map(\.cameraUniqueID))
    }

    /// The one place the role rules live: a camera appears at most once, there
    /// are at most three layers, and the main camera's layer is disabled.
    func enforceRoles(_ settings: inout EffectSettings) {
        Self.enforceRoles(&settings, mainCameraID: mainCameraID)
    }

    /// The static form exists for `init`, where `self` is not yet usable.
    static func enforceRoles(_ settings: inout EffectSettings, mainCameraID: String?) {
        var seen: Set<String> = []
        var layers: [OverlayLayer] = []
        for var layer in settings.layers where layers.count < OverlayLayer.maximumCount {
            guard seen.insert(layer.cameraUniqueID).inserted else { continue }
            if layer.cameraUniqueID == mainCameraID {
                layer.enabled = false
            }
            layers.append(layer)
        }
        settings.layers = layers
    }

    // MARK: Sessions

    /// Publishes the layers resolved against the catalog and gives each
    /// overlay slot the device it should be running — one only while its
    /// layer is enabled and the camera is connected, nil otherwise so the
    /// camera is released. Also run when the camera list changes. Pause is
    /// not consulted: a paused feed keeps its input and stops its session, so
    /// resuming needs no reconfiguration.
    func syncOverlayFeeds() {
        let resolved = effects.layers.enumerated().map { index, layer in
            ResolvedLayer(index: index, layer: layer, device: cameras.first { $0.uniqueID == layer.cameraUniqueID })
        }
        if resolved != layers {
            layers = resolved
        }
        for slot in 0..<OverlayLayer.maximumCount {
            let desired: AVCaptureDevice? =
                slot < resolved.count && resolved[slot].layer.enabled ? resolved[slot].device : nil
            guard desired?.uniqueID != overlayFeedDeviceIDs[slot] else { continue }
            overlayFeedDeviceIDs[slot] = desired?.uniqueID
            capture.useOverlay(desired, at: slot)
        }
    }
}
