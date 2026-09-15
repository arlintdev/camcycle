import CoreMedia
import Foundation
import os

/// A one-second view of the pipeline for the UI and the degradation policy.
struct PipelineStats: Equatable {
    /// Frames emitted in the last second, over the sink and preview paths.
    var framesPerSecond = 0
    /// Exponential moving average of `FrameProcessor.render` wall time.
    var renderMilliseconds: Double = 0
    /// Nil until the segmenter has run once this session.
    var segmentationMilliseconds: Double?
    /// Frames dropped because every pooled buffer was still outstanding.
    var droppedByPool = 0
    /// Camera frames that arrived while neither the sink nor the preview was
    /// consuming, so nothing was rendered.
    var idleFrames = 0
    /// Age of the frame each layer slot contributed to the last render; nil
    /// where no frame was consulted.
    var overlayFrameAges = PipelineHealth.noOverlayAges
    /// Age of the mask used by the last render; nil when blur is off.
    var maskAge: TimeInterval?
    /// Seconds since the last emitted frame; infinite before the first one.
    var lastFrameAge: TimeInterval = .infinity
}

/// Counters written on the processing queue and read on main once a second.
///
/// Kept apart from the processor so the hot path records a handful of integers
/// under a lock that is never contended for more than a few instructions.
final class PipelineHealth {

    private struct Counters {
        var frames = 0
        var droppedByPool = 0
        var idle = 0
        var renderEMA: Double = 0
        var renderSamples = 0
        var segmentationEMA: Double?
        var lastOverlayAges = PipelineHealth.noOverlayAges
        var lastMaskAge: TimeInterval?
        var lastEmitNanoseconds: UInt64 = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: Counters())

    /// One nil per layer slot: what a frame that consulted no overlay reports.
    static let noOverlayAges: [TimeInterval?] = Array(repeating: nil, count: OverlayLayer.maximumCount)

    /// Weight of the newest sample; low enough to hide a single slow frame,
    /// high enough that a real slowdown shows within a second.
    private static let smoothing = 0.1

    /// `overlayAges` is built by the caller, so nothing is allocated under the lock.
    func recordFrame(renderNanoseconds: UInt64, overlayAges: [TimeInterval?], maskAge: CMTime?) {
        let renderMilliseconds = Double(renderNanoseconds) / 1_000_000
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let maskSeconds = maskAge.map(\.seconds)
        state.withLock { counters in
            counters.frames += 1
            counters.renderEMA =
                counters.renderSamples == 0
                ? renderMilliseconds
                : counters.renderEMA + Self.smoothing * (renderMilliseconds - counters.renderEMA)
            counters.renderSamples += 1
            counters.lastOverlayAges = overlayAges
            counters.lastMaskAge = maskSeconds
            counters.lastEmitNanoseconds = now
        }
    }

    func recordIdle() {
        state.withLock { $0.idle += 1 }
    }

    func recordPoolExhausted() {
        state.withLock { $0.droppedByPool += 1 }
    }

    func recordSegmentation(nanoseconds: UInt64) {
        let milliseconds = Double(nanoseconds) / 1_000_000
        state.withLock { counters in
            if let previous = counters.segmentationEMA {
                counters.segmentationEMA = previous + Self.smoothing * (milliseconds - previous)
            } else {
                counters.segmentationEMA = milliseconds
            }
        }
    }

    /// The last second's figures; resets the per-second counters so the next
    /// call describes the next second.
    func snapshot() -> PipelineStats {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        return state.withLock { counters in
            var stats = PipelineStats()
            stats.framesPerSecond = counters.frames
            stats.renderMilliseconds = (counters.renderEMA * 10).rounded() / 10
            stats.segmentationMilliseconds = counters.segmentationEMA.map { ($0 * 10).rounded() / 10 }
            stats.droppedByPool = counters.droppedByPool
            stats.idleFrames = counters.idle
            stats.overlayFrameAges = counters.lastOverlayAges
            stats.maskAge = counters.lastMaskAge
            if counters.lastEmitNanoseconds != 0 {
                stats.lastFrameAge = Double(now &- counters.lastEmitNanoseconds) / 1_000_000_000
            }
            counters.frames = 0
            counters.droppedByPool = 0
            counters.idle = 0
            return stats
        }
    }
}
