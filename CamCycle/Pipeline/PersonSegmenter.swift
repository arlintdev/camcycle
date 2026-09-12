import CoreMedia
import CoreVideo
import Foundation
import Vision
import os
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "segmenter")
private let signposter = OSSignposter(subsystem: CamCycleConstants.appBundleIdentifier, category: "segmenter")

/// Runs Vision's person segmentation off the frame path.
///
/// Inference takes longer than a frame at the higher quality levels, so it can
/// never sit between the camera and the sink. One request is in flight at a
/// time; a frame that arrives while it runs is rendered with the previous
/// mask, which is a few pixels stale and invisible at 30 fps. Vision itself
/// downsamples internally, so the raw camera buffer is submitted as is. On
/// device, in process: nothing leaves the Mac.
final class PersonSegmenter {

    private let queue = DispatchQueue(label: "dev.arlint.CamCycle.segmentation", qos: .userInitiated)
    private let health: PipelineHealth

    private let inFlight = OSAllocatedUnfairLock(initialState: false)
    private let maskSlot = LatestValue<MaskSample?>(nil)
    private let quality = LatestValue<SegmentationQuality>(.balanced)
    /// Bumped by `clear()`; a result from an older generation is discarded so
    /// a stale silhouette never reappears after a camera change.
    private let generation = LatestValue<Int>(0)

    // Confined to `queue`.
    private var request: VNGeneratePersonSegmentationRequest?
    private var lastMask: CVPixelBuffer?
    private var loggedFailures = 0

    init(health: PipelineHealth) {
        self.health = health
    }

    /// Applied to the next request; the current one finishes at its old level.
    func setQuality(_ quality: SegmentationQuality) {
        self.quality.store(quality)
    }

    /// Submits `buffer` unless a request is already running. Returns false
    /// when it was skipped — the caller then simply reuses the last mask.
    @discardableResult
    func submit(_ buffer: CVPixelBuffer, at time: CMTime) -> Bool {
        let claimed = inFlight.withLock { busy -> Bool in
            if busy { return false }
            busy = true
            return true
        }
        guard claimed else { return false }
        let generation = self.generation.peek()
        queue.async { [self] in
            defer { inFlight.withLock { $0 = false } }
            perform(on: buffer, at: time, generation: generation)
        }
        return true
    }

    func latestMask() -> MaskSample? {
        maskSlot.peek()
    }

    /// Forgets every mask, including one still being computed.
    func clear() {
        generation.update { $0 += 1 }
        maskSlot.store(nil)
        queue.async { [self] in lastMask = nil }
    }

    // MARK: Segmentation queue

    private func perform(on buffer: CVPixelBuffer, at time: CMTime, generation: Int) {
        let request = self.request ?? makeRequest()
        self.request = request
        request.qualityLevel = quality.peek().visionLevel

        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
        let started = DispatchTime.now().uptimeNanoseconds
        let interval = signposter.beginInterval("segment")
        do {
            try handler.perform([request])
        } catch {
            signposter.endInterval("segment", interval)
            // A transient Vision failure is not worth a log line per frame.
            loggedFailures += 1
            if loggedFailures <= 3 || loggedFailures % 300 == 0 {
                log.error("person segmentation failed: \(error.localizedDescription, privacy: .public)")
            }
            return
        }
        signposter.endInterval("segment", interval)
        health.recordSegmentation(nanoseconds: DispatchTime.now().uptimeNanoseconds - started)

        guard self.generation.peek() == generation,
            let observation = request.results?.first
        else { return }
        let mask = observation.pixelBuffer
        let size = CGSize(width: CVPixelBufferGetWidth(mask), height: CVPixelBufferGetHeight(mask))
        maskSlot.store(MaskSample(current: mask, previous: lastMask, capturedAt: time, size: size))
        lastMask = mask
    }

    private func makeRequest() -> VNGeneratePersonSegmentationRequest {
        let request = VNGeneratePersonSegmentationRequest()
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return request
    }
}

extension SegmentationQuality {
    fileprivate var visionLevel: VNGeneratePersonSegmentationRequest.QualityLevel {
        switch self {
        case .fast: return .fast
        case .balanced: return .balanced
        case .accurate: return .accurate
        }
    }
}
