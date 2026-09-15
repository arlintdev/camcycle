import AVFoundation
import CoreImage
import CoreMedia
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "capture")

/// What a slot is asked to capture: a camera, or a screen with the filter
/// the catalog built for it.
enum FeedTarget {
    case camera(AVCaptureDevice)
    case screen(ScreenTarget)

    var sourceID: SourceID {
        switch self {
        case .camera(let device): return .camera(device.uniqueID)
        case .screen(let target): return target.sourceID
        }
    }

    /// What must differ for the model to hand the slot a new target: a
    /// camera's unique ID; a screen's raw ID plus the window, display or
    /// bundle its filter was built from, so a re-matched window restarts.
    var identity: String {
        switch self {
        case .camera(let device): return device.uniqueID
        case .screen(let target): return target.identity
        }
    }

    var isScreen: Bool {
        if case .screen = self { return true }
        return false
    }
}

enum FeedSlot: Hashable {
    case main
    case overlay(Int)
}

/// One role's feeds: a camera feed and a screen feed, of which at most one
/// runs. Switching kinds hands the other `nil` first, so a camera is released
/// before a stream starts and a stream is stopped before a camera opens. The
/// camera path is the one that was measured for 2.3; the slot only wraps it.
final class SourceSlot {

    private enum Kind {
        case none, camera, screen
    }

    private let camera: CameraFeed
    private let screen: ScreenSourceFeed
    /// Which feed was last given a target; the other is already idle, so
    /// only this one needs telling when the target goes away.
    private var active: Kind = .none

    /// Camera frames arrive on the delivery queue with `isHeld == false`;
    /// screen frames on the screen queue with `isHeld == true`. Set once
    /// before the first `use(_:)`.
    var onFrame: ((SourceFrame) -> Void)? {
        didSet {
            let onFrame = onFrame
            camera.onFrame = { buffer, uniqueID, captureTime in
                onFrame?(SourceFrame(buffer: buffer, sourceID: .camera(uniqueID), hostTime: captureTime, isHeld: false))
            }
            screen.onFrame = onFrame
        }
    }

    /// Main thread.
    var onScreenStateChange: ((ScreenSourceFeed.State) -> Void)? {
        didSet { screen.onStateChange = onScreenStateChange }
    }

    init(
        name: String, sessionQueueLabel: String, screenQueueLabel: String, role: FeedRole,
        deliveryQueue: DispatchQueue, preferredPreset: AVCaptureSession.Preset?
    ) {
        camera = CameraFeed(
            name: name, sessionQueueLabel: sessionQueueLabel, deliveryQueue: deliveryQueue,
            preferredPreset: preferredPreset)
        screen = ScreenSourceFeed(name: name, queueLabel: screenQueueLabel, role: role)
    }

    func use(_ target: FeedTarget?) {
        switch target {
        case .camera(let device):
            if active == .screen { screen.use(nil) }
            active = .camera
            camera.use(device)
        case .screen(let screenTarget):
            if active == .camera { camera.use(nil) }
            active = .screen
            screen.use(screenTarget)
        case nil:
            switch active {
            case .camera: camera.use(nil)
            case .screen: screen.use(nil)
            case .none: break
            }
            active = .none
        }
    }

    /// Both feeds; each ignores a value it already has.
    func setMinimumDimensions(_ dimensions: CMVideoDimensions) {
        camera.setMinimumDimensions(dimensions)
        screen.setMinimumDimensions(dimensions)
    }

    func setShowsCursor(_ shows: Bool) {
        screen.setShowsCursor(shows)
    }

    func setPaused(_ paused: Bool) {
        camera.setPaused(paused)
        screen.setPaused(paused)
    }

    func stop() {
        camera.stop()
        screen.stop()
    }
}

/// Coordinates the frame pipeline: the main slot, one slot per overlay
/// layer, the effects chain, the segmenter, the preview relay and the clock
/// that stands in for a camera when the main picture has none — the Be Right
/// Back card, or a screen whose stream delivers only on change — all meeting
/// on one processing queue.
///
/// There is still exactly one hop between a frame and the sink. Every stage
/// runs synchronously on the processing queue or hands its result over
/// through a latest-wins slot; nothing is queued between stages, so latency
/// is bounded at one render and a slow render makes the producer drop the
/// next frame rather than letting a backlog build.
///
/// Main-thread API. Everything that touches the processor is dispatched onto
/// the processing queue, which is what lets the processor stay lock-free.
final class CaptureEngine {

    private let sink: VirtualCameraSink

    private let processingQueue = DispatchQueue(label: "dev.arlint.CamCycle.frames", qos: .userInitiated)
    private let overlayFrameQueue = DispatchQueue(label: "dev.arlint.CamCycle.frames.overlay", qos: .userInitiated)

    private let mainSlot: SourceSlot
    /// One per layer slot, created up front: three idle sessions cost nothing,
    /// and keying by slot means reordering layers hands sources to different
    /// slots rather than shuffling feeds around.
    private let overlaySlotFeeds: [SourceSlot]
    private let processor = FrameProcessor()
    private let health = PipelineHealth()
    private let segmenter: PersonSegmenter
    private let relay = PreviewRelay()
    private var ticker: FrameTicker?

    private let settingsSlot = LatestValue(EffectSettings())
    /// The latest frame from each slot's source; the slots are never
    /// synchronised with one another.
    private let overlaySlots: [LatestValue<SourceFrame?>]
    /// The main slot's last held frame, when the main source is a screen.
    /// A lock like the overlay slots: the screen queue writes, the ticker reads.
    private let heldMain = LatestValue<SourceFrame?>(nil)

    /// Sent with every frame. Built from the same constants as the format the
    /// extension advertises, so the two are identical rather than merely
    /// compatible; deriving it from a buffer would add a bytes-per-row
    /// extension the advertised description does not have.
    private lazy var formatDescription = CamCycleConstants.makeFormatDescription()

    /// Main thread; set once by the model.
    var onScreenFeedStateChange: ((FeedSlot, ScreenSourceFeed.State) -> Void)?

    /// Why the clock is running. It ticks while the set is non-empty.
    private enum ClockNeed: Hashable {
        case beRightBack, heldMain
    }

    // Confined to the processing queue.
    private var applied = EffectSettings()
    private var isPaused = false
    private var mainSourceID: SourceID?
    private var clockNeeds: Set<ClockNeed> = []

    init(sink: VirtualCameraSink) {
        self.sink = sink
        segmenter = PersonSegmenter(health: health)
        mainSlot = SourceSlot(
            name: "main", sessionQueueLabel: "dev.arlint.CamCycle.session",
            screenQueueLabel: "dev.arlint.CamCycle.screen.main", role: .main,
            deliveryQueue: processingQueue, preferredPreset: nil)
        // Each overlay feed is told its inset's size by `apply` and runs the
        // smallest 16:9 format that covers it; 720p is the fallback for a
        // camera with no such format, because VGA would crop the field of view.
        let slots = (0..<OverlayLayer.maximumCount).map { _ in LatestValue<SourceFrame?>(nil) }
        overlaySlots = slots
        // Read outside the closure: capturing `self` is not allowed until
        // every stored property is set.
        let deliveryQueue = overlayFrameQueue
        overlaySlotFeeds = (0..<OverlayLayer.maximumCount).map { slot in
            SourceSlot(
                name: "overlay \(slot + 1)", sessionQueueLabel: "dev.arlint.CamCycle.session.overlay.\(slot)",
                screenQueueLabel: "dev.arlint.CamCycle.screen.overlay.\(slot)", role: .overlay,
                deliveryQueue: deliveryQueue, preferredPreset: .hd1280x720)
        }

        // A camera frame is handled where it arrives, on the processing
        // queue; a held frame is stored for the ticker to draw.
        mainSlot.onFrame = { [weak self] frame in
            guard let self else { return }
            if frame.isHeld {
                self.heldMain.store(frame)
            } else {
                self.handleMainFrame(frame)
            }
        }
        // A stream that stops for any reason takes its held frame with it:
        // once macOS has told the user sharing stopped, or the window has
        // closed, the last picture must not keep going out. The feed has
        // already cut the stream off before it reports, so no later frame of
        // that stream can land after the clear; the slots are locks, so
        // storing from the main thread is safe.
        mainSlot.onScreenStateChange = { [weak self] state in
            guard let self else { return }
            if case .stopped = state { self.heldMain.store(nil) }
            self.onScreenFeedStateChange?(.main, state)
        }
        // Each delegate does nothing but store into its own slot, which is
        // why one delivery queue for all three cameras is enough. The frame
        // carries its source so the processor can tell a late frame from the
        // slot's previous source apart from the layer's.
        for (index, (feed, slot)) in zip(overlaySlotFeeds, slots).enumerated() {
            feed.onFrame = { [slot] frame in slot.store(frame) }
            feed.onScreenStateChange = { [weak self, slot] state in
                if case .stopped = state { slot.store(nil) }
                self?.onScreenFeedStateChange?(.overlay(index), state)
            }
        }
        ticker = FrameTicker(queue: processingQueue, frameRate: CamCycleConstants.frameRate) { [weak self] in
            self?.emitClockedFrame()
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

    // MARK: Sources

    /// Gives the main slot a source, or with nil releases what it has. A
    /// screen main source is clocked by the ticker, since its stream
    /// delivers only on change; a camera clocks itself.
    func use(_ target: FeedTarget?) {
        let sourceID = target?.sourceID
        let isScreen = target?.isScreen == true
        processingQueue.async {
            // A mask of the previous source's frame would cut a silhouette
            // out of the wrong picture.
            self.segmenter.clear()
            self.mainSourceID = sourceID
            if isScreen {
                self.clockNeeds.insert(.heldMain)
            } else {
                self.clockNeeds.remove(.heldMain)
                self.heldMain.store(nil)
            }
            self.updateClock()
        }
        mainSlot.use(target)
    }

    /// Gives layer slot `slot` a source, or with nil releases the one it has
    /// and removes its inset. The slot is cleared synchronously — it is a
    /// lock, not queue-confined — but the old source keeps delivering into it
    /// until its session has reconfigured on its own queue; those frames
    /// still name the old source, which is why the processor draws a slot
    /// only when its frame's source is the layer's.
    func useOverlay(_ target: FeedTarget?, at slot: Int) {
        guard overlaySlots.indices.contains(slot) else { return }
        overlaySlots[slot].store(nil)
        overlaySlotFeeds[slot].use(target)
    }

    func setShowsCursor(_ shows: Bool, at slot: FeedSlot) {
        switch slot {
        case .main:
            mainSlot.setShowsCursor(shows)
        case .overlay(let index):
            guard overlaySlotFeeds.indices.contains(index) else { return }
            overlaySlotFeeds[index].setShowsCursor(shows)
        }
    }

    /// Stops every session and every stream, which releases every camera and
    /// turns the recording indicator off. Be Right Back keeps emitting its
    /// card through the ticker regardless; a held screen frame is dropped,
    /// because a paused screen must not keep going out.
    func setPaused(_ paused: Bool) {
        mainSlot.setPaused(paused)
        overlaySlotFeeds.forEach { $0.setPaused(paused) }
        processingQueue.async {
            self.isPaused = paused
            guard paused else { return }
            self.relay.flush()
            self.overlaySlots.forEach { $0.store(nil) }
            self.heldMain.store(nil)
        }
    }

    // MARK: Settings

    /// The frame after this call sees `settings`. Transitions that need more
    /// than a new snapshot — the Be Right Back clock, the segmenter's state —
    /// are worked out on the processing queue against the last applied value.
    /// Each enabled layer's inset size goes to its slot's feeds: the camera
    /// feed runs the cheapest format that still covers the inset, the screen
    /// feed the smallest size class; both ignore a size they already have, so
    /// a slider drag reconfigures a source only when it crosses a boundary.
    func apply(_ settings: EffectSettings) {
        settingsSlot.store(settings)
        let safeArea = settings.framing.safeArea.rect(in: EffectSettings.outputRect)
        for (slot, layer) in settings.layers.enumerated() where layer.enabled && slot < overlaySlotFeeds.count {
            let inset = FrameGeometry.insetRect(layer: layer, safeArea: safeArea, output: EffectSettings.outputRect)
            overlaySlotFeeds[slot].setMinimumDimensions(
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
                    self.clockNeeds.insert(.beRightBack)
                } else {
                    self.clockNeeds.remove(.beRightBack)
                }
                self.updateClock()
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
        mainSlot.stop()
        overlaySlotFeeds.forEach { $0.stop() }
        processingQueue.async { self.ticker?.stop() }
    }

    // MARK: Processing queue

    /// A capture timestamp further than this from now is not on the host
    /// clock, and would be reported as latency it is not.
    private static let plausibleCaptureWait: TimeInterval = 1

    /// Processing queue. The one clock serves every need; it runs while any
    /// remains.
    private func updateClock() {
        if clockNeeds.isEmpty {
            ticker?.stop()
        } else {
            ticker?.start()
        }
    }

    private func handleMainFrame(_ frame: SourceFrame) {
        let settings = settingsSlot.peek()
        guard !isPaused, !settings.beRightBack.active else { return }
        // A camera frame can still be queued behind a switch to another
        // source; 2.3 tolerated that for camera→camera because the next
        // frame corrected it, but a held screen main has no next frame to
        // correct with.
        guard frame.sourceID == mainSourceID else { return }
        guard sink.state == .connected || relay.isActive else {
            health.recordIdle()
            return
        }

        let now = CMClockGetTime(CMClockGetHostTimeClock())
        if settings.blur.enabled {
            segmenter.submit(frame.buffer, at: now)
        }
        var captureWait: UInt64?
        let waited = (now - frame.hostTime).seconds
        if waited >= 0, waited <= Self.plausibleCaptureWait {
            captureWait = UInt64(waited * 1_000_000_000)
        }
        renderAndEmit(frame.buffer, captureWait: captureWait, settings: settings, now: now)
    }

    /// A tick: the Be Right Back card when it is on — paused or not, as
    /// before — else the held main frame while live. So a screen main source
    /// produces thirty output frames a second whether or not the screen
    /// changes, and the overlays keep compositing over it at their own pace.
    private func emitClockedFrame() {
        let settings = settingsSlot.peek()
        guard sink.state == .connected || relay.isActive else { return }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        if settings.beRightBack.active {
            guard let frame = processor.beRightBackFrame(settings.beRightBack) else { return }
            emit(frame, at: now)
            health.recordFrame(timings: FrameTimings(), overlayAges: PipelineHealth.noOverlayAges, maskAge: nil)
            return
        }
        guard !isPaused, clockNeeds.contains(.heldMain), let held = heldMain.peek(), held.sourceID == mainSourceID
        else { return }
        if settings.blur.enabled {
            segmenter.submit(held.buffer, at: now)
        }
        // No capture wait: there is no camera clock to measure against.
        renderAndEmit(held.buffer, captureWait: nil, settings: settings, now: now)
    }

    /// The render and emit half shared by a camera frame and a clocked one.
    /// A held overlay frame reports no age — it has no meaningful one — so
    /// the age-based staleness pill never fires for a screen layer.
    private func renderAndEmit(_ source: CVPixelBuffer, captureWait: UInt64?, settings: EffectSettings, now: CMTime) {
        var timings = FrameTimings()
        timings.captureWait = captureWait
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
            overlayAges: input.overlays.map { frame -> TimeInterval? in
                guard let frame, !frame.isHeld else { return nil }
                return (now - frame.hostTime).seconds
            },
            maskAge: input.mask.map { now - $0.capturedAt })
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
