import AVFoundation
import CoreImage
import CoreMedia
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "capture")

/// Coordinates the frame pipeline: the main camera feed, one feed per overlay
/// layer slot, the effects chain, the segmenter, the preview relay and the Be
/// Right Back clock, all meeting on one processing queue.
///
/// There is still exactly one hop between a camera frame and the sink. Every
/// stage runs synchronously on the processing queue or hands its result over
/// through a latest-wins slot; nothing is queued between stages, so latency is
/// bounded at one render and a slow render makes AVFoundation drop the next
/// frame rather than letting a backlog build.
///
/// Main-thread API. Everything that touches the processor is dispatched onto
/// the processing queue, which is what lets the processor stay lock-free.
final class CaptureEngine {

    private let sink: VirtualCameraSink

    private let processingQueue = DispatchQueue(label: "dev.arlint.CamCycle.frames", qos: .userInitiated)
    private let overlayFrameQueue = DispatchQueue(label: "dev.arlint.CamCycle.frames.overlay", qos: .userInitiated)

    private let mainFeed: CameraFeed
    /// One per layer slot, created up front: three idle sessions cost nothing,
    /// and keying by slot means reordering layers hands devices to different
    /// slots rather than shuffling feeds around.
    private let overlayFeeds: [CameraFeed]
    private let processor = FrameProcessor()
    private let health = PipelineHealth()
    private let segmenter: PersonSegmenter
    private let relay = PreviewRelay()
    private var ticker: FrameTicker?

    private let settingsSlot = LatestValue(EffectSettings())
    /// The latest frame from each slot's camera; the slots are never
    /// synchronised with one another.
    private let overlaySlots: [LatestValue<OverlayFrame?>]

    /// Sent with every frame. Built from the same constants as the format the
    /// extension advertises, so the two are identical rather than merely
    /// compatible; deriving it from a buffer would add a bytes-per-row
    /// extension the advertised description does not have.
    private lazy var formatDescription = CamCycleConstants.makeFormatDescription()

    // Confined to the processing queue.
    private var applied = EffectSettings()
    private var isPaused = false

    init(sink: VirtualCameraSink) {
        self.sink = sink
        segmenter = PersonSegmenter(health: health)
        mainFeed = CameraFeed(
            name: "main", sessionQueueLabel: "dev.arlint.CamCycle.session",
            deliveryQueue: processingQueue, preferredPreset: nil)
        // Each overlay feed is told its inset's size by `apply` and runs the
        // smallest 16:9 format that covers it; 720p is the fallback for a
        // camera with no such format, because VGA would crop the field of view.
        let slots = (0..<OverlayLayer.maximumCount).map { _ in LatestValue<OverlayFrame?>(nil) }
        overlaySlots = slots
        // Read outside the closure: capturing `self` is not allowed until
        // every stored property is set.
        let deliveryQueue = overlayFrameQueue
        overlayFeeds = (0..<OverlayLayer.maximumCount).map { slot in
            CameraFeed(
                name: "overlay \(slot + 1)", sessionQueueLabel: "dev.arlint.CamCycle.session.overlay.\(slot)",
                deliveryQueue: deliveryQueue, preferredPreset: .hd1280x720)
        }

        mainFeed.onFrame = { [weak self] buffer, _, captureTime in self?.handleMainFrame(buffer, capturedAt: captureTime) }
        // Each delegate does nothing but store into its own slot, which is
        // why one delivery queue for all three is enough. The frame carries
        // its camera so the processor can tell a late frame from the slot's
        // previous camera apart from the layer's.
        for (feed, slot) in zip(overlayFeeds, slots) {
            feed.onFrame = { [slot] buffer, cameraUniqueID, _ in
                slot.store(
                    OverlayFrame(
                        buffer: buffer, cameraUniqueID: cameraUniqueID,
                        hostTime: CMClockGetTime(CMClockGetHostTimeClock())))
            }
        }
        ticker = FrameTicker(queue: processingQueue, frameRate: CamCycleConstants.frameRate) { [weak self] in
            self?.emitBeRightBackFrame()
        }
    }

    /// The layer the window hosts. Frames reach it only while
    /// `setPreviewActive(true)` holds.
    var previewLayer: AVSampleBufferDisplayLayer { relay.layer }

    // MARK: Permission

    func requestAccess(_ completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        case .denied, .restricted:
            completion(false)
        @unknown default:
            completion(false)
        }
    }

    // MARK: Cameras

    func use(_ device: AVCaptureDevice?) {
        // A mask of the previous camera's frame would cut a silhouette out of
        // the wrong picture.
        processingQueue.async { self.segmenter.clear() }
        mainFeed.use(device)
    }

    /// Gives layer slot `slot` a camera, or with nil releases the one it has
    /// and removes its inset. The slot is cleared synchronously — it is a
    /// lock, not queue-confined — but the old camera keeps delivering into it
    /// until its session has reconfigured on its own queue; those frames
    /// still name the old camera, which is why the processor draws a slot
    /// only when its frame's camera is the layer's.
    func useOverlay(_ device: AVCaptureDevice?, at slot: Int) {
        guard overlaySlots.indices.contains(slot) else { return }
        overlaySlots[slot].store(nil)
        overlayFeeds[slot].use(device)
    }

    /// Stops every session, which releases every camera. Be Right Back keeps
    /// emitting its card through the ticker regardless.
    func setPaused(_ paused: Bool) {
        mainFeed.setPaused(paused)
        overlayFeeds.forEach { $0.setPaused(paused) }
        processingQueue.async {
            self.isPaused = paused
            guard paused else { return }
            self.relay.flush()
            self.overlaySlots.forEach { $0.store(nil) }
        }
    }

    // MARK: Settings

    /// The frame after this call sees `settings`. Transitions that need more
    /// than a new snapshot — the Be Right Back clock, the segmenter's state —
    /// are worked out on the processing queue against the last applied value.
    /// Each enabled layer's inset size goes to its slot's feed, which runs the
    /// cheapest camera format that still covers the inset; the feed ignores a
    /// size it already has, so a slider drag reconfigures a camera only when
    /// it crosses a format boundary.
    func apply(_ settings: EffectSettings) {
        settingsSlot.store(settings)
        let safeArea = settings.framing.safeArea.rect(in: EffectSettings.outputRect)
        for (slot, layer) in settings.layers.enumerated() where layer.enabled && slot < overlayFeeds.count {
            let inset = FrameGeometry.insetRect(layer: layer, safeArea: safeArea, output: EffectSettings.outputRect)
            overlayFeeds[slot].setMinimumDimensions(
                CaptureFormatChooser.requiredDimensions(insetSize: inset.size, rotation: layer.rotation))
        }
        processingQueue.async {
            let previous = self.applied
            self.applied = settings

            if previous.beRightBack.active != settings.beRightBack.active {
                // Either way the preview must not keep the last frame of the
                // other mode looking current.
                self.relay.flush()
                if settings.beRightBack.active {
                    self.segmenter.clear()
                    self.ticker?.start()
                } else {
                    self.ticker?.stop()
                }
            }

            if previous.blur.enabled != settings.blur.enabled
                || previous.blur.activeQuality != settings.blur.activeQuality
            {
                self.segmenter.clear()
                self.segmenter.setQuality(settings.blur.activeQuality)
            }
        }
    }

    func setBeRightBackImage(_ image: CGImage?) {
        processingQueue.async { self.processor.beRightBackImage = image }
    }

    func setPreviewActive(_ active: Bool) {
        relay.setActive(active)
    }

    func snapshotStats() -> PipelineStats {
        health.snapshot()
    }

    func stop() {
        mainFeed.stop()
        overlayFeeds.forEach { $0.stop() }
        processingQueue.async { self.ticker?.stop() }
    }

    // MARK: Processing queue

    /// A capture timestamp further than this from now is not on the host
    /// clock, and would be reported as latency it is not.
    private static let plausibleCaptureWait: TimeInterval = 1

    private func handleMainFrame(_ source: CVPixelBuffer, capturedAt captureTime: CMTime) {
        let settings = settingsSlot.peek()
        guard !isPaused, !settings.beRightBack.active else { return }
        guard sink.state == .connected || relay.isActive else {
            health.recordIdle()
            return
        }

        let now = CMClockGetTime(CMClockGetHostTimeClock())
        if settings.blur.enabled {
            segmenter.submit(source, at: now)
        }

        var timings = FrameTimings()
        let waited = (now - captureTime).seconds
        if waited >= 0, waited <= Self.plausibleCaptureWait {
            timings.captureWait = UInt64(waited * 1_000_000_000)
        }
        let started = DispatchTime.now().uptimeNanoseconds
        let input = FrameInput(
            source: source, overlays: overlaySlots.map { $0.peek() }, mask: segmenter.latestMask(), now: now)
        guard let rendered = processor.render(input, settings: settings) else {
            health.recordPoolExhausted()
            return
        }
        let renderedAt = DispatchTime.now().uptimeNanoseconds
        emit(rendered.buffer, at: now)
        timings.render = renderedAt - started
        timings.graph = rendered.graphNanoseconds
        timings.emit = DispatchTime.now().uptimeNanoseconds - renderedAt
        health.recordFrame(
            timings: timings,
            overlayAges: input.overlays.map { $0.map { (now - $0.hostTime).seconds } },
            maskAge: input.mask.map { now - $0.capturedAt })
    }

    private func emitBeRightBackFrame() {
        let settings = settingsSlot.peek()
        guard settings.beRightBack.active, sink.state == .connected || relay.isActive else { return }
        guard let frame = processor.beRightBackFrame(settings.beRightBack) else { return }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        emit(frame, at: now)
        health.recordFrame(timings: FrameTimings(), overlayAges: PipelineHealth.noOverlayAges, maskAge: nil)
    }

    /// One processed frame to both consumers: the extension's sink, exactly
    /// as 1.8 sent it, and the preview relay, which ignores it when inactive.
    private func emit(_ buffer: CVPixelBuffer, at hostTime: CMTime) {
        guard let description = formatDescription else { return }

        if sink.state == .connected {
            var timing = CMSampleTimingInfo(
                duration: CamCycleConstants.frameDuration,
                presentationTimeStamp: hostTime,
                decodeTimeStamp: .invalid)
            var outgoing: CMSampleBuffer?
            let status = CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: buffer,
                formatDescription: description,
                sampleTiming: &timing,
                sampleBufferOut: &outgoing)
            if status == noErr, let outgoing {
                sink.send(outgoing)
            } else {
                log.error("could not wrap a frame for the sink: \(status)")
            }
        }

        relay.enqueue(buffer, hostTime: hostTime, formatDescription: description)
    }
}
