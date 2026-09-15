import AppKit
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "screen")

// MARK: - Permission

/// Screen Recording, as System Settings ▸ Privacy & Security reports it.
enum ScreenRecordingAccess: Equatable {
    case granted, denied, notDetermined

    /// `CGPreflightScreenCaptureAccess()`. CoreGraphics answers only yes or
    /// no; a no is `.denied` once a request has been made in this or an
    /// earlier launch and `.notDetermined` before, which is why the caller
    /// passes what the store remembers.
    static func current(requested: Bool) -> ScreenRecordingAccess {
        if CGPreflightScreenCaptureAccess() { return .granted }
        return requested ? .denied : .notDetermined
    }

    /// `CGRequestScreenCaptureAccess()`: shows the system prompt the first
    /// time and returns the state as of now. The prompt's answer arrives
    /// later, through `current(requested:)` on the next refresh — and, on
    /// some releases, only after a relaunch (§24.4 of the architecture).
    static func request() -> ScreenRecordingAccess {
        CGRequestScreenCaptureAccess() ? .granted : .denied
    }

    var title: String {
        switch self {
        case .granted: return "Allowed"
        case .denied: return "Denied"
        case .notDetermined: return "Not yet requested"
        }
    }
}

// MARK: - What a feed captures

/// Which slot a feed serves; the stream is sized for it.
enum FeedRole: Equatable {
    case main, overlay
}

/// What a feed needs to capture one screen source: the filter, the source's
/// own pixel size (to bound the stream size) and the flags that shape the
/// configuration. Built by the catalog on the main thread.
struct ScreenTarget {
    let sourceID: SourceID
    let filter: SCContentFilter
    /// Display: its size in pixels. Window: its frame at its screen's scale.
    /// App: its display's.
    let pixelSize: CGSize
    /// The last known `CGWindowID` for a window filter, so a resize can be
    /// measured against the real window rather than guessed from the frame.
    let windowID: CGWindowID?
    /// `scalesToFit` and the opaque background apply to window filters.
    let isWindow: Bool
    let showsCursor: Bool
    /// What must differ for the engine to restart the stream rather than
    /// reconfigure it: the raw ID plus the window ID / display ID / bundle
    /// ID the filter was built from.
    let identity: String
}

/// The stream's output size for a role. Pure, so the model can ask the same
/// question the feed did and `panTravel` agrees with the render.
enum ScreenStreamPlanner {

    static let mainBox = CMVideoDimensions(width: 1280, height: 720)
    /// Three size classes for an inset rather than the exact pixel count: a
    /// slider drag then reconfigures the stream at most twice.
    static let overlayWidths: [Int32] = [320, 480, 640]

    /// Main: the source fitted inside `mainBox`, never upscaled. Overlay: the
    /// first ladder width at or above what covers `minimum` in both
    /// dimensions, else 640, height by the source's aspect, both capped at
    /// the source's own size. Always even, as 4:2:0 output and most encoders
    /// expect.
    static func size(for role: FeedRole, minimum: CMVideoDimensions?, sourcePixelSize: CGSize) -> CMVideoDimensions {
        let sourceWidth = max(sourcePixelSize.width, 2)
        let sourceHeight = max(sourcePixelSize.height, 2)
        let aspect = sourceWidth / sourceHeight
        switch role {
        case .main:
            let scale = min(
                CGFloat(mainBox.width) / sourceWidth, CGFloat(mainBox.height) / sourceHeight, 1)
            return CMVideoDimensions(width: even(sourceWidth * scale), height: even(sourceHeight * scale))
        case .overlay:
            // Before the engine has said how big the inset is, the smallest
            // 16:9 step; `apply` corrects it before the first frame matters.
            let needed = minimum ?? CMVideoDimensions(width: overlayWidths[0], height: overlayWidths[0] * 9 / 16)
            let coverage = max(CGFloat(needed.width) / sourceWidth, CGFloat(needed.height) / sourceHeight)
            let neededWidth = sourceWidth * coverage
            let ladderWidth = CGFloat(overlayWidths.first { CGFloat($0) >= neededWidth } ?? overlayWidths[overlayWidths.count - 1])
            let width = min(ladderWidth, sourceWidth)
            return CMVideoDimensions(width: even(width), height: even(width / aspect))
        }
    }

    private static func even(_ value: CGFloat) -> Int32 {
        max(2, Int32((value / 2).rounded()) * 2)
    }
}

// MARK: - The feed

/// One screen source on a ScreenCaptureKit stream, the screen counterpart of
/// `CameraFeed`: frames land in the same latest-wins slot a camera's would,
/// stamped as held, because a screen that has not changed is still the
/// screen.
///
/// Stream control runs on the main thread, serialised through one task
/// chain so a start and the stop that follows it can never overtake each
/// other; the sample callback runs on the feed's own queue and does nothing
/// but hand the buffer on. The feed never retries by itself: a stopped feed
/// stays stopped until the engine hands it a target again, which the model
/// does on every refresh trigger.
final class ScreenSourceFeed: NSObject {

    enum StopReason: Equatable {
        case released, paused, needsPermission, needsRelaunch, contentGone, failed(String), userStopped
    }

    enum State: Equatable {
        case idle, starting, running, stopped(StopReason)
    }

    private let name: String
    private let queue: DispatchQueue
    private let role: FeedRole

    /// On the feed's queue; every frame is `isHeld == true`.
    var onFrame: ((SourceFrame) -> Void)?
    /// Main thread.
    var onStateChange: ((State) -> Void)?

    /// Main thread.
    private(set) var state: State = .idle {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    // Main-thread state.
    private var target: ScreenTarget?
    private var stream: SCStream?
    private var minimumDimensions: CMVideoDimensions?
    private var isPaused = false
    /// The content's size as the frames report it, once a window has been
    /// resized; nil means the target's own figure stands.
    private var measuredPixelSize: CGSize?
    /// Bumped by every change of intent; a start that completes for an older
    /// generation stops what it started instead of publishing it.
    private var generation = 0
    /// Serialises the asynchronous stream calls in the order they were asked.
    private var chain: Task<Void, Never>?

    /// What the sample callback needs, published by main and read on the
    /// feed's queue: the stream frames must come from, whom they are for,
    /// and the aspect they were configured at.
    private struct Context {
        let stream: SCStream
        let sourceID: SourceID
        let aspect: CGFloat
    }
    private let context = LatestValue<Context?>(nil)

    // Confined to `queue`.
    private var lastAspectCheck: UInt64 = 0

    /// A window whose content aspect drifts further than this from the stream's
    /// gets a re-planned stream; smaller drifts are letterboxed within a pixel
    /// or two and not worth a reconfiguration.
    private static let aspectTolerance: CGFloat = 0.02
    private static let aspectCheckInterval: UInt64 = 500_000_000

    init(name: String, queueLabel: String, role: FeedRole) {
        self.name = name
        queue = DispatchQueue(label: queueLabel, qos: .userInitiated)
        self.role = role
        super.init()
    }

    // MARK: Intents (any thread → main)

    /// Nil stops the stream, drops it and reports `.stopped(.released)`. A
    /// target with the identity already running only updates the cursor
    /// setting; one that differs, or one whose stream has stopped, restarts.
    func use(_ target: ScreenTarget?) {
        onMain {
            guard let target else {
                self.target = nil
                self.measuredPixelSize = nil
                self.stop(reason: .released)
                return
            }
            let previous = self.target
            self.target = target
            let sameStream = previous?.identity == target.identity && self.isLive
            if sameStream {
                if previous?.showsCursor != target.showsCursor { self.reconfigure() }
                return
            }
            if previous?.identity != target.identity { self.measuredPixelSize = nil }
            self.restart()
        }
    }

    /// Overlay only: the inset's rendered size, which picks the size class.
    /// Ignored when unchanged, so a slider drag reconfigures only at a
    /// ladder crossing.
    func setMinimumDimensions(_ dimensions: CMVideoDimensions) {
        onMain {
            if let current = self.minimumDimensions,
                current.width == dimensions.width, current.height == dimensions.height
            {
                return
            }
            self.minimumDimensions = dimensions
            self.reconfigure()
        }
    }

    func setShowsCursor(_ shows: Bool) {
        onMain {
            guard let target = self.target, target.showsCursor != shows else { return }
            self.target = ScreenTarget(
                sourceID: target.sourceID, filter: target.filter, pixelSize: target.pixelSize,
                windowID: target.windowID, isWindow: target.isWindow, showsCursor: shows, identity: target.identity)
            self.reconfigure()
        }
    }

    /// Pausing stops the capture, which turns the system's recording
    /// indicator off with the camera lights; resuming rebuilds the stream,
    /// because restarting a stopped `SCStream` is not something the API
    /// promises.
    func setPaused(_ paused: Bool) {
        onMain {
            guard self.isPaused != paused else { return }
            self.isPaused = paused
            log.info("\(self.name, privacy: .public): \(paused ? "paused" : "resumed", privacy: .public)")
            if paused {
                self.stop(reason: .paused)
            } else if self.target != nil {
                self.restart()
            }
        }
    }

    func stop() {
        onMain { self.stop(reason: .released) }
    }

    // MARK: Lifecycle (main thread)

    private var isLive: Bool {
        state == .starting || state == .running
    }

    private func onMain(_ body: @escaping () -> Void) {
        if Thread.isMainThread {
            body()
        } else {
            DispatchQueue.main.async(execute: body)
        }
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = chain
        chain = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    /// Builds a stream for the current target and starts it. Whatever stream
    /// was running is stopped first, in the same chain, so two never run at
    /// once for one slot.
    private func restart() {
        generation += 1
        let generation = generation
        guard let target, !isPaused else { return }
        let size = plannedSize(for: target)
        let configuration = makeConfiguration(target: target, size: size)
        let outgoing = stream
        stream = nil
        state = .starting
        enqueue { [self] in
            if let outgoing { await Self.quietlyStop(outgoing) }
            guard generation == self.generation else { return }
            let stream = SCStream(filter: target.filter, configuration: configuration, delegate: self)
            do {
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            } catch {
                self.state = .stopped(self.reason(for: error))
                return
            }
            context.store(Context(stream: stream, sourceID: target.sourceID, aspect: Self.aspect(of: size)))
            do {
                try await stream.startCapture()
            } catch {
                guard generation == self.generation else { return }
                context.store(nil)
                log.error(
                    "\(self.name, privacy: .public): could not start \(target.sourceID.description, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
                self.state = .stopped(self.reason(for: error))
                return
            }
            guard generation == self.generation else {
                // Superseded while starting: nothing else will stop it.
                await Self.quietlyStop(stream)
                if context.peek()?.stream === stream { context.store(nil) }
                return
            }
            self.stream = stream
            self.state = .running
            log.info(
                "\(self.name, privacy: .public): capturing \(target.sourceID.description, privacy: .public) at \(size.width)×\(size.height)"
            )
        }
    }

    private func stop(reason: StopReason) {
        generation += 1
        let outgoing = stream
        stream = nil
        context.store(nil)
        state = .stopped(reason)
        guard let outgoing else { return }
        enqueue { await Self.quietlyStop(outgoing) }
    }

    /// A configuration change on the running stream; the stream and the
    /// system's indicator stay where they are. Nothing to do without one.
    private func reconfigure() {
        guard let target, isLive else { return }
        let generation = generation
        let size = plannedSize(for: target)
        let configuration = makeConfiguration(target: target, size: size)
        enqueue { [self] in
            guard generation == self.generation, let stream = self.stream else { return }
            do {
                try await stream.updateConfiguration(configuration)
                if let current = context.peek(), current.stream === stream {
                    context.store(Context(stream: stream, sourceID: current.sourceID, aspect: Self.aspect(of: size)))
                }
            } catch {
                log.error(
                    "\(self.name, privacy: .public): could not reconfigure: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Errors from stopping a stream that has already stopped are expected
    /// and carry no information.
    private static func quietlyStop(_ stream: SCStream) async {
        try? await stream.stopCapture()
    }

    private func plannedSize(for target: ScreenTarget) -> CMVideoDimensions {
        ScreenStreamPlanner.size(
            for: role, minimum: minimumDimensions, sourcePixelSize: measuredPixelSize ?? target.pixelSize)
    }

    private static func aspect(of size: CMVideoDimensions) -> CGFloat {
        CGFloat(size.width) / CGFloat(max(size.height, 1))
    }

    // MARK: Configuration

    /// BGRA rather than 420v: ScreenCaptureKit's native surface is BGRA, and
    /// asking for 420v would subsample chroma once here and again at the
    /// output — two passes over text and UI edges. `CIImage(cvPixelBuffer:)`
    /// reads either, so the processor does not care. sRGB is what the screen
    /// is; the render into the 709-tagged output converts.
    private func makeConfiguration(target: ScreenTarget, size: CMVideoDimensions) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = Int(size.width)
        configuration.height = Int(size.height)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.minimumFrameInterval = CamCycleConstants.frameDuration
        // ScreenCaptureKit's floor is 3; the slot holds one frame and the
        // processor may be reading another while the slot is replaced.
        configuration.queueDepth = 5
        configuration.showsCursor = target.showsCursor
        // A window is scaled into the frame preserving its aspect; a display
        // already has the frame's aspect by construction. Transparent regions
        // and any letterbox arrive as black rather than as alpha the 420v
        // output would drop unpredictably.
        configuration.scalesToFit = target.isWindow
        configuration.shouldBeOpaque = true
        configuration.backgroundColor = .black
        configuration.capturesAudio = false
        return configuration
    }

    // MARK: Errors

    /// `userDeclined` with preflight still false is a denial; with preflight
    /// true it is the grant that has not reached this process yet (§24.4).
    private func reason(for error: Error) -> StopReason {
        guard let code = (error as? SCStreamError)?.code else {
            return .failed(error.localizedDescription)
        }
        switch code {
        case .userDeclined:
            return CGPreflightScreenCaptureAccess() ? .needsRelaunch : .needsPermission
        case .noWindowList, .noDisplayList, .noCaptureSource, .failedNoMatchingApplicationContext:
            return .contentGone
        case .userStopped:
            return .userStopped
        default:
            return .failed(error.localizedDescription)
        }
    }

    // MARK: Window resizes (feed queue → main)

    /// A window whose content no longer has the stream's aspect is measured
    /// again — from the window list, not the frame, so the answer is in the
    /// window's own pixels — and the stream re-planned. Throttled: a live
    /// resize produces a frame per step.
    private func noteContentAspect(_ contentAspect: CGFloat, configured: CGFloat) {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now &- lastAspectCheck >= Self.aspectCheckInterval else { return }
        lastAspectCheck = now
        guard abs(contentAspect - configured) / configured > Self.aspectTolerance else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let target = self.target, let windowID = target.windowID, self.isLive,
                let size = Self.windowPixelSize(windowID: windowID)
            else { return }
            let previous = self.measuredPixelSize ?? target.pixelSize
            guard abs(size.width / size.height - previous.width / previous.height) / (previous.width / previous.height)
                > Self.aspectTolerance
            else { return }
            self.measuredPixelSize = size
            self.reconfigure()
        }
    }

    /// The window's frame from the window server, in the pixels of the screen
    /// that holds most of it. Nil when the window is gone, which the stream
    /// reports on its own.
    private static func windowPixelSize(windowID: CGWindowID) -> CGSize? {
        guard let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]],
            let info = list.first,
            let boundsDictionary = info[kCGWindowBounds as String] as? NSDictionary,
            let bounds = CGRect(dictionaryRepresentation: boundsDictionary as CFDictionary),
            bounds.width > 0, bounds.height > 0
        else { return nil }
        let scale = NSScreen.backingScale(atWindowServerPoint: CGPoint(x: bounds.midX, y: bounds.midY))
        return CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }
}

// MARK: - SCStreamOutput

extension ScreenSourceFeed: SCStreamOutput {

    /// Only `.complete` frames carry new pixels. `.idle` is an unchanged
    /// screen and `.blank` a window that is minimised or fully covered; the
    /// slot keeps the last real frame in both cases, which is the honest
    /// picture. Frames from a stream that is no longer this feed's — one
    /// superseded a moment ago — are dropped.
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let context = context.peek(), context.stream === stream,
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let info = attachments.first,
            let statusValue = info[.status] as? Int,
            let status = SCFrameStatus(rawValue: statusValue),
            status == .complete,
            let buffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }

        if let rectDictionary = info[.contentRect] as? NSDictionary,
            let contentRect = CGRect(dictionaryRepresentation: rectDictionary as CFDictionary),
            contentRect.width > 0, contentRect.height > 0
        {
            noteContentAspect(contentRect.width / contentRect.height, configured: context.aspect)
        }

        onFrame?(
            SourceFrame(
                buffer: buffer, sourceID: context.sourceID,
                hostTime: CMClockGetTime(CMClockGetHostTimeClock()), isHeld: true))
    }
}

// MARK: - SCStreamDelegate

extension ScreenSourceFeed: SCStreamDelegate {

    /// The window closed, the display went away, the user chose *Stop
    /// sharing* in the menu bar, or the system ended the stream. Reported,
    /// dropped, and nothing scheduled: the model hands the target back on the
    /// next refresh if it is still there.
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.stream === stream else { return }
            let reason = self.reason(for: error)
            log.error(
                "\(self.name, privacy: .public): stream stopped for \(self.target?.sourceID.description ?? "no source", privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            self.stream = nil
            self.context.store(nil)
            self.state = .stopped(reason)
        }
    }
}
