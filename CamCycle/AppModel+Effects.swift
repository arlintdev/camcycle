import AVFoundation
import AppKit
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "effects")

/// Effects, per-camera presets, the overlay camera, Be Right Back and the
/// preview — every intent that ends in `capture.apply`.
extension AppModel {

    // MARK: The one write path

    /// Applies `change` to a copy, clamps it, and if anything differs publishes
    /// it, persists it and hands it to the pipeline. Camera framing goes to
    /// the selected camera's preset; everything else to the global blob.
    func updateEffects(_ change: (inout EffectSettings) -> Void) {
        let previous = effects
        var next = previous
        change(&next)
        next = next.clamped()

        // Touching the blur controls is the user's say on quality; the
        // degradation policy starts over from what they chose.
        if next.blur.enabled != previous.blur.enabled || next.blur.quality != previous.blur.quality {
            next.blur.reducedTo = nil
        }
        guard next != previous else { return }

        effects = next
        isMirrored = next.camera.isMirrored
        isBeRightBack = next.beRightBack.active
        if next.blur.reducedTo == nil {
            blurQualityReduced = false
            slowBlurSamples = 0
        }

        if next.camera != previous.camera, let id = selectedCamera?.uniqueID {
            // A preset equal to the starting point is not worth keeping; it
            // would only stop the legacy mirror seed from applying later.
            presets[id] = next.camera == initialPreset ? nil : next.camera
            effectsStore.savePresets(presets)
        }
        effectsStore.saveGlobal(next)

        capture.apply(next, overlayCameraPreset: overlayCameraPreset)
        if next.overlay.enabled != previous.overlay.enabled
            || next.overlay.cameraUniqueID != previous.overlay.cameraUniqueID
        {
            syncOverlayFeed()
        }
        if next.blur.enabled != previous.blur.enabled {
            updateStatsSampling()
        }
    }

    // MARK: Mirror (existing names, now per camera)

    func setMirror(_ mirrored: Bool) {
        updateEffects { $0.camera.isMirrored = mirrored }
    }

    func toggleMirror() {
        setMirror(!isMirrored)
    }

    // MARK: Reset

    /// Colour, blur, the name tag and the current camera's framing. The
    /// overlay layout and the Be Right Back card are configuration rather than
    /// effects and have their own resets.
    func resetEffects() {
        updateEffects { settings in
            settings.color = ColorAdjustments()
            settings.blur = BackgroundBlur()
            settings.nameTag = NameTag()
            settings.camera = self.initialPreset
        }
    }

    func resetCameraPreset() {
        updateEffects { $0.camera = self.initialPreset }
    }

    // MARK: Safe area

    /// The menu's way in; the Effects pane writes the field directly.
    func setSafeArea(_ area: SafeArea) {
        updateEffects { $0.framing.safeArea = area }
    }

    /// The safe area describes the apps on the other end, not an effect, so
    /// like the overlay layout it has its own reset rather than riding on
    /// *Reset effects*.
    func resetFraming() {
        updateEffects { $0.framing = Framing() }
    }

    // MARK: Overlay camera

    /// The main camera is never offered, and never accepted.
    func setOverlayCamera(_ device: AVCaptureDevice?) {
        guard device?.uniqueID != selectedCamera?.uniqueID else { return }
        updateEffects { $0.overlay.cameraUniqueID = device?.uniqueID }
    }

    func resetOverlayLayout() {
        updateEffects { $0.overlay = OverlayLayout() }
    }

    // MARK: Be Right Back

    func setBeRightBack(_ active: Bool) {
        updateEffects { $0.beRightBack.active = active }
    }

    func toggleBeRightBack() {
        setBeRightBack(!isBeRightBack)
    }

    /// Stores a bookmark to `url` and decodes the image once, off the main
    /// thread; the pipeline receives a ready `CGImage` and never reads a file.
    func chooseBeRightBackImage(url: URL) {
        let bookmark: Data
        do {
            bookmark = try FileBookmark.make(for: url)
        } catch {
            log.error("could not bookmark \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            beRightBackImageUnavailable = true
            return
        }
        effectsStore.saveBookmark(bookmark)
        updateEffects { settings in
            settings.beRightBack.hasImage = true
            settings.beRightBack.mode = .image
        }
        loadBeRightBackImage(from: bookmark)
    }

    func removeBeRightBackImage() {
        effectsStore.saveBookmark(nil)
        beRightBackImage = nil
        beRightBackImageUnavailable = false
        capture.setBeRightBackImage(nil)
        updateEffects { settings in
            settings.beRightBack.hasImage = false
            settings.beRightBack.mode = .solid
        }
    }

    /// At launch: the image the user chose last time, if it is still there.
    func restoreBeRightBackImage() {
        guard let bookmark = effectsStore.loadBookmark() else { return }
        loadBeRightBackImage(from: bookmark)
    }

    private func loadBeRightBackImage(from bookmark: Data) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let resolved = FileBookmark.resolve(bookmark)
            let image = resolved.flatMap { FileBookmark.loadImage(at: $0.url, maxPixelSize: Int(CamCycleConstants.frameWidth)) }
            DispatchQueue.main.async {
                guard let self else { return }
                if let refreshed = resolved?.refreshed {
                    self.effectsStore.saveBookmark(refreshed)
                }
                self.beRightBackImage = image
                self.beRightBackImageUnavailable = image == nil
                self.capture.setBeRightBackImage(image)
            }
        }
    }

    // MARK: Preview

    /// The window reports visibility; while false the pipeline does no preview
    /// work at all, and with no sink either it renders nothing.
    func setPreviewActive(_ active: Bool) {
        guard active != isPreviewActive else { return }
        isPreviewActive = active
        capture.setPreviewActive(active)
        updateStatsSampling()
    }

    func reconnectVirtualCamera() {
        sink.forceReconnect(reason: "user requested")
    }

    // MARK: Preferences

    func setStartHidden(_ hidden: Bool) {
        startHidden = hidden
        UserDefaults.standard.set(hidden, forKey: Self.startHiddenDefaultsKey)
    }

    func setFollowsSystemAppearance(_ follows: Bool) {
        followsSystemAppearance = follows
        UserDefaults.standard.set(follows, forKey: Self.followsSystemAppearanceDefaultsKey)
    }

    // MARK: Composition

    /// The framing a camera starts with before the user changes anything.
    var initialPreset: CameraPreset {
        CameraPreset.initial(legacyMirror: effectsStore.legacyMirrorDefault)
    }

    func preset(for device: AVCaptureDevice?) -> CameraPreset {
        device.flatMap { presets[$0.uniqueID] } ?? initialPreset
    }

    var overlayCameraPreset: CameraPreset {
        effects.overlay.cameraUniqueID.flatMap { presets[$0] } ?? initialPreset
    }

    /// The selected camera's native frame size. Together with the preset it
    /// decides how much pan travel a zoom level gives; travel depends only on
    /// the aspect ratio, so the resolution the session eventually settles on
    /// cannot change the answer.
    var selectedCameraExtent: CGRect {
        guard let device = selectedCamera else { return FrameProcessor.output }
        let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        return CGRect(x: 0, y: 0, width: CGFloat(dimensions.width), height: CGFloat(dimensions.height))
    }

    /// Half the overflow per axis in output pixels at the current zoom; zero
    /// means that axis cannot pan. Drives the pan sliders and drag-to-pan.
    /// Measured against the rectangle the picture is actually framed into —
    /// the safe area in fit mode — so the sliders and the processor agree.
    var panTravel: CGSize {
        let frame = FrameGeometry.pictureFrame(framing: effects.framing, output: FrameProcessor.output)
        return FrameGeometry.panTravel(
            sourceExtent: selectedCameraExtent, preset: effects.camera, output: frame.rect, fitsWhole: frame.fitsWhole)
    }

    /// Cameras that cycling and the rotation must not land on.
    var overlaySkipSet: Set<String> {
        guard effects.overlay.enabled, let id = effects.overlay.cameraUniqueID else { return [] }
        return [id]
    }

    /// The selected camera changed. Its preset is composed before the feed
    /// switches so the first frame is already framed; selecting the overlay
    /// camera swaps the two rather than showing one camera twice.
    func mainCameraChanged(to device: AVCaptureDevice?) {
        let previousID = mainCameraID
        mainCameraID = device?.uniqueID

        var next = effects
        let swapping = device != nil && effects.overlay.cameraUniqueID == device?.uniqueID
        if swapping {
            next.overlay.cameraUniqueID = previousID
        }
        next.camera = preset(for: device)

        if next != effects {
            effects = next
            isMirrored = next.camera.isMirrored
        }
        if swapping {
            effectsStore.saveGlobal(next)
        }
        capture.apply(next, overlayCameraPreset: overlayCameraPreset)
        // The main feed lets go of its old device before the overlay feed,
        // when swapping, is asked to open it.
        capture.use(device)
        syncOverlayFeed()
    }

    /// Resolves the overlay camera and gives the overlay feed what it should
    /// be running — a device only while the overlay is on and that camera is
    /// connected, nil otherwise so the camera is released.
    func syncOverlayFeed() {
        let resolved = effects.overlay.cameraUniqueID.flatMap { id in
            cameras.first { $0.uniqueID == id }
        }
        if resolved?.uniqueID != overlayCamera?.uniqueID {
            overlayCamera = resolved
        }
        let desired = effects.overlay.enabled ? resolved : nil
        guard desired?.uniqueID != overlayFeedDeviceID else { return }
        overlayFeedDeviceID = desired?.uniqueID
        capture.useOverlay(desired)
    }

    // MARK: Pipeline statistics and degradation

    /// Samples the pipeline once a second while something consumes the figures:
    /// the preview for its badge, or blur for the quality policy. Otherwise the
    /// timer does not run.
    func updateStatsSampling() {
        let wanted = isPreviewActive || effects.blur.enabled
        if wanted, statsTimer == nil {
            // The counters have been accumulating since launch; discard that
            // backlog so the first sample is a real one-second count rather
            // than "every frame so far".
            _ = capture.snapshotStats()
            let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.sampleStats()
            }
            timer.tolerance = 0.2
            statsTimer = timer
        } else if !wanted, let statsTimer {
            statsTimer.invalidate()
            self.statsTimer = nil
            slowBlurSamples = 0
        }
    }

    /// Render time above this for three consecutive seconds means blur cannot
    /// hold 30 fps at its current quality.
    private static let slowRenderMilliseconds: Double = 26

    private func sampleStats() {
        let stats = capture.snapshotStats()
        if stats != pipelineStats {
            pipelineStats = stats
        }

        guard effects.blur.enabled else {
            slowBlurSamples = 0
            return
        }
        guard stats.framesPerSecond > 0, stats.renderMilliseconds > Self.slowRenderMilliseconds else {
            slowBlurSamples = 0
            return
        }
        slowBlurSamples += 1
        guard slowBlurSamples >= 3 else { return }
        slowBlurSamples = 0
        guard let lower = effects.blur.activeQuality.lower else { return }
        log.info("blur render too slow; reducing segmentation quality to \(lower.rawValue, privacy: .public)")
        updateEffects { $0.blur.reducedTo = lower }
        blurQualityReduced = true
    }
}
