import AVFoundation
import CoreImage
import CoreMedia
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "capture")

/// Coordinates the frame pipeline: two camera feeds, the effects chain, the
/// segmenter, the preview relay and the Be Right Back clock, all meeting on
/// one processing queue.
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
    private let overlayFeed: CameraFeed
    private let processor = FrameProcessor()
    private let health = PipelineHealth()
    private let segmenter: PersonSegmenter
    private let relay = PreviewRelay()
    private var ticker: FrameTicker?

    private let settingsSlot = LatestValue(EffectSettings())
    private let overlaySlot = LatestValue<OverlayFrame?>(nil)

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
        // 720p when the camera offers it: a 40 % inset is under 512 px wide
        // but must stay 16:9, and VGA would crop the field of view.
        overlayFeed = CameraFeed(
            name: "overlay", sessionQueueLabel: "dev.arlint.CamCycle.session.overlay",
            deliveryQueue: overlayFrameQueue, preferredPreset: .hd1280x720)

        mainFeed.onFrame = { [weak self] buffer, _ in self?.handleMainFrame(buffer) }
        overlayFeed.onFrame = { [overlaySlot] buffer, _ in
            overlaySlot.store(OverlayFrame(buffer: buffer, hostTime: CMClockGetTime(CMClockGetHostTimeClock())))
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

    /// Nil releases the overlay camera and removes the inset.
    func useOverlay(_ device: AVCaptureDevice?) {
        overlaySlot.store(nil)
        overlayFeed.use(device)
    }

    /// Stops both sessions, which releases every camera. Be Right Back keeps
    /// emitting its card through the ticker regardless.
    func setPaused(_ paused: Bool) {
        mainFeed.setPaused(paused)
        overlayFeed.setPaused(paused)
        processingQueue.async {
            self.isPaused = paused
            guard paused else { return }
            self.relay.flush()
            self.overlaySlot.store(nil)
        }
    }

    // MARK: Settings

    /// The frame after this call sees `settings`. Transitions that need more
    /// than a new snapshot — the Be Right Back clock, the segmenter's state —
    /// are worked out on the processing queue against the last applied value.
    func apply(_ settings: EffectSettings, overlayCameraPreset: CameraPreset) {
        settingsSlot.store(settings)
        processingQueue.async {
            let previous = self.applied
            self.applied = settings
            self.processor.overlayCameraPreset = overlayCameraPreset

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
        overlayFeed.stop()
        processingQueue.async { self.ticker?.stop() }
    }

    // MARK: Processing queue

    private func handleMainFrame(_ source: CVPixelBuffer) {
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

        let started = DispatchTime.now().uptimeNanoseconds
        let input = FrameInput(
            source: source, overlay: overlaySlot.peek(), mask: segmenter.latestMask(), now: now)
        guard let output = processor.render(input, settings: settings) else {
            health.recordPoolExhausted()
            return
        }
        emit(output, at: now)
        health.recordFrame(
            renderNanoseconds: DispatchTime.now().uptimeNanoseconds - started,
            overlayAge: input.overlay.map { now - $0.hostTime },
            maskAge: input.mask.map { now - $0.capturedAt })
    }

    private func emitBeRightBackFrame() {
        let settings = settingsSlot.peek()
        guard settings.beRightBack.active, sink.state == .connected || relay.isActive else { return }
        guard let frame = processor.beRightBackFrame(settings.beRightBack) else { return }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        emit(frame, at: now)
        health.recordFrame(renderNanoseconds: 0, overlayAge: nil, maskAge: nil)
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
