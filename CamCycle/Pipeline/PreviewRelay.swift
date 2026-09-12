import AVFoundation
import CoreMedia
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "preview")

/// Shows the outgoing frame in the window without a second capture session
/// or a second render.
///
/// The display layer's renderer consumes the very `CVPixelBuffer` the extension
/// receives — zero-copy over its IOSurface, converted with the BT.709 tags the
/// buffer carries, presented on the display's own refresh. Each frame is
/// wrapped in a sample buffer marked *display immediately*, so no frame can be
/// judged late against a timebase and dropped. When nobody is looking the
/// relay does nothing at all: no wrapper, no enqueue.
final class PreviewRelay {

    let layer: AVSampleBufferDisplayLayer

    private let activeSlot = LatestValue(false)
    private var loggedFailure = false

    /// Main thread: the layer must be created where it will be hosted.
    init() {
        layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
    }

    var isActive: Bool { activeSlot.peek() }

    /// Any thread. The window sets this from occlusion, miniaturisation and
    /// hide notifications so a hidden window costs the pipeline nothing.
    func setActive(_ active: Bool) {
        activeSlot.store(active)
    }

    /// Processing queue.
    func enqueue(_ buffer: CVPixelBuffer, hostTime: CMTime, formatDescription: CMFormatDescription) {
        guard isActive else { return }
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed {
            if !loggedFailure {
                loggedFailure = true
                log.error("preview renderer failed: \(renderer.error?.localizedDescription ?? "unknown", privacy: .public); flushing")
            }
            renderer.flush()
        }
        guard renderer.isReadyForMoreMediaData else { return }

        var timing = CMSampleTimingInfo(
            duration: CamCycleConstants.frameDuration,
            presentationTimeStamp: hostTime,
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescription: formatDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sample)
        guard status == noErr, let sample else { return }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
            CFArrayGetCount(attachments) > 0
        {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                first,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        renderer.enqueue(sample)
    }

    /// Processing queue. Clears the displayed frame, so a paused or replaced
    /// feed never leaves a stale picture that looks live.
    func flush() {
        layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }
}
