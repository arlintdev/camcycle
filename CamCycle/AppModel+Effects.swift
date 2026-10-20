import AVFoundation
import AppKit
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "effects")

/// Effects, per-source presets, Be Right Back and the preview — every intent
/// that ends in `capture.apply`. The layer intents in `AppModel+Layers.swift`
/// take the same write path.
extension AppModel {

    // MARK: The one write path

    /// Applies `change` to a copy, clamps it, enforces the role rules, and if
    /// anything differs publishes it, persists it and hands it to the
    /// pipeline. Framing goes to the selected source's preset; everything
    /// else to the global blob.
    func updateEffects(_ change: (inout EffectSettings) -> Void) {
        let previous = effects
        var next = previous
        change(&next)
        next = next.clamped()
        enforceRoles(&next)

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

        if next.camera != previous.camera, let id = selectedSource?.id.rawValue {
            // A preset equal to the starting point is not worth keeping; it
            // would only stop the legacy mirror seed from applying later.
            presets[id] = next.camera == initialPreset ? nil : next.camera
            effectsStore.savePresets(presets)
        }
        effectsStore.saveGlobal(next)

        capture.apply(next)
        if next.layers != previous.layers {
            syncSourceFeeds()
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

    /// Colour, blur, the name tag and the current source's framing. Overlay
    /// layers and the Be Right Back card are configuration rather than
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
    /// like an overlay layer it has its own reset rather than riding on
    /// *Reset effects*.
    func resetFraming() {
        updateEffects { $0.framing = Framing() }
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
        updateStandby()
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

    /// The framing a source starts with before the user changes anything.
    var initialPreset: CameraPreset {
        CameraPreset.initial(legacyMirror: effectsStore.legacyMirrorDefault)
    }

    func preset(for source: Source?) -> CameraPreset {
        source.flatMap { presets[$0.id.rawValue] } ?? initialPreset
    }

    /// The selected source's native frame size. Together with the preset it
    /// decides how much pan travel a zoom level gives; travel depends only on
    /// the aspect ratio, so the resolution a camera session eventually
    /// settles on cannot change the answer. A screen's is what the planner
    /// sizes its main stream to — the same function the feed used, so the
    /// sliders and the render agree.
    var selectedSourceExtent: CGRect {
        guard let source = selectedSource else { return FrameProcessor.output }
        switch source.kind {
        case .camera(let device):
            let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            return CGRect(x: 0, y: 0, width: CGFloat(dimensions.width), height: CGFloat(dimensions.height))
        case .screen:
            guard let pixelSize = catalog.screenPixelSize(for: source.id) else { return FrameProcessor.output }
            let planned = ScreenStreamPlanner.size(for: .main, minimum: nil, sourcePixelSize: pixelSize)
            return CGRect(x: 0, y: 0, width: CGFloat(planned.width), height: CGFloat(planned.height))
        }
    }

    /// Half the overflow per axis in output pixels at the current zoom; zero
    /// means that axis cannot pan. Drives the pan sliders and drag-to-pan.
    /// Measured against the rectangle the picture is actually framed into —
    /// the safe area in fit mode — so the sliders and the processor agree.
    var panTravel: CGSize {
        let frame = FrameGeometry.pictureFrame(framing: effects.framing, output: FrameProcessor.output)
        return FrameGeometry.panTravel(
            sourceExtent: selectedSourceExtent, preset: effects.camera, output: frame.rect, fitsWhole: frame.fitsWhole)
    }

    /// The selected source changed. Its preset is composed before the feed
    /// switches so the first frame is already framed; if the source was an
    /// overlay, that layer is disabled — kept in place with its settings —
    /// rather than swapped or reassigned, so a shot arranged by hand never
    /// moves by itself.
    func mainSourceChanged(to source: Source?) {
        mainSourceID = source?.id

        let previous = effects
        var next = previous
        next.camera = preset(for: source)
        enforceRoles(&next)

        if next != previous {
            effects = next
            isMirrored = next.camera.isMirrored
        }
        // The preset itself is not persisted here: it is already in
        // `presets`, and a camera without one must keep the legacy seed.
        if next.layers != previous.layers {
            effectsStore.saveGlobal(next)
        }
        capture.apply(next)
        // The displaced slot is told to let go before the main feed is asked
        // to open the source — `syncSourceFeeds` does the overlays first and
        // the main slot last. The two run on different queues, so this is an
        // order of requests, not of completion; macOS lets two sessions share
        // a camera, and the slot's last frames are dropped by the processor
        // because they no longer name the layer's source.
        syncSourceFeeds()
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
