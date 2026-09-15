import CoreMedia
import Foundation
import os
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "pipeline")

/// A one-second view of the pipeline for the UI and the degradation policy.
struct PipelineStats: Equatable {
    /// Frames emitted in the last second, over the sink and preview paths.
    var framesPerSecond = 0
    /// Exponential moving average of `FrameProcessor.render` wall time: the
    /// graph and the draw together, as the degradation policy has always
    /// judged it.
    var renderMilliseconds: Double = 0
    /// The part of `renderMilliseconds` spent building the CoreImage graph on
    /// the CPU, before anything is drawn.
    var graphMilliseconds: Double = 0
    /// The part spent in `CIContext.render`: the GPU work and the wait for it.
    var drawMilliseconds: Double = 0
    /// From the camera's timestamp to the delegate running: what AVFoundation
    /// and the queue cost before the frame was ours. Zero until a frame whose
    /// timestamp is on the host clock has been seen.
    var captureWaitMilliseconds: Double = 0
    /// Wrapping and handing the frame to the sink and the preview.
    var emitMilliseconds: Double = 0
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

/// Where one frame's time went, in nanoseconds, measured on the processing
/// queue. Zero everywhere for a Be Right Back tick, which renders nothing.
struct FrameTimings {
    /// Camera timestamp → delegate entry; nil when the timestamp is not on the
    /// host clock, so a foreign clock cannot masquerade as latency.
    var captureWait: UInt64?
    /// `FrameProcessor.render` from call to return.
    var render: UInt64 = 0
    /// The graph-building part of `render`; the rest is the draw.
    var graph: UInt64 = 0
    /// `emit`: the sink wrapper and send, and the preview enqueue.
    var emit: UInt64 = 0

    var draw: UInt64 { render > graph ? render - graph : 0 }
}

/// Counters written on the processing queue and read on main once a second.
///
/// Kept apart from the processor so the hot path records a handful of numbers
/// under a lock that is never contended for more than a few instructions.
/// Once a second it also writes the stage breakdown to the log at debug level,
/// so a frame-rate problem can be placed — before the frame, in the graph, in
/// the draw, or after — without the window open or Instruments attached.
final class PipelineHealth {

    private struct Counters {
        var frames = 0
        var droppedByPool = 0
        var idle = 0
        var renderEMA: Double = 0
        var renderSamples = 0
        var graphEMA: Double = 0
        var drawEMA: Double = 0
        var captureWaitEMA: Double = 0
        var captureWaitSamples = 0
        var emitEMA: Double = 0
        var segmentationEMA: Double?
        var lastOverlayAges = PipelineHealth.noOverlayAges
        var lastMaskAge: TimeInterval?
        var lastEmitNanoseconds: UInt64 = 0
        /// The debug line's own second, independent of when the UI samples.
        var reportFrames = 0
        var reportDroppedByPool = 0
        var lastReportNanoseconds: UInt64 = 0
    }

    /// What one debug line says; copied out under the lock, formatted outside it.
    private struct Report {
        var frames: Int
        var render: Double
        var graph: Double
        var draw: Double
        var captureWait: Double
        var emit: Double
        var segmentation: Double?
        var droppedByPool: Int
        var overlayAges: [TimeInterval?]
    }

    private let state = OSAllocatedUnfairLock(initialState: Counters())

    /// One nil per layer slot: what a frame that consulted no overlay reports.
    static let noOverlayAges: [TimeInterval?] = Array(repeating: nil, count: OverlayLayer.maximumCount)

    /// Weight of the newest sample; low enough to hide a single slow frame,
    /// high enough that a real slowdown shows within a second.
    private static let smoothing = 0.1

    private static let reportInterval: UInt64 = 1_000_000_000

    /// `overlayAges` is built by the caller, so nothing is allocated under the lock.
    func recordFrame(timings: FrameTimings, overlayAges: [TimeInterval?], maskAge: CMTime?) {
        let render = Self.milliseconds(timings.render)
        let graph = Self.milliseconds(timings.graph)
        let draw = Self.milliseconds(timings.draw)
        let emit = Self.milliseconds(timings.emit)
        let captureWait = timings.captureWait.map(Self.milliseconds)
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let maskSeconds = maskAge.map(\.seconds)
        let report: Report? = state.withLock { counters in
            counters.frames += 1
            counters.reportFrames += 1
            if counters.renderSamples == 0 {
                counters.renderEMA = render
                counters.graphEMA = graph
                counters.drawEMA = draw
                counters.emitEMA = emit
            } else {
                counters.renderEMA = Self.smoothed(counters.renderEMA, render)
                counters.graphEMA = Self.smoothed(counters.graphEMA, graph)
                counters.drawEMA = Self.smoothed(counters.drawEMA, draw)
                counters.emitEMA = Self.smoothed(counters.emitEMA, emit)
            }
            counters.renderSamples += 1
            if let captureWait {
                counters.captureWaitEMA =
                    counters.captureWaitSamples == 0
                    ? captureWait : Self.smoothed(counters.captureWaitEMA, captureWait)
                counters.captureWaitSamples += 1
            }
            counters.lastOverlayAges = overlayAges
            counters.lastMaskAge = maskSeconds
            counters.lastEmitNanoseconds = now

            if counters.lastReportNanoseconds == 0 {
                counters.lastReportNanoseconds = now
                return nil
            }
            guard now &- counters.lastReportNanoseconds >= Self.reportInterval else { return nil }
            let report = Report(
                frames: counters.reportFrames, render: counters.renderEMA, graph: counters.graphEMA,
                draw: counters.drawEMA, captureWait: counters.captureWaitEMA, emit: counters.emitEMA,
                segmentation: counters.segmentationEMA, droppedByPool: counters.reportDroppedByPool,
                overlayAges: overlayAges)
            counters.reportFrames = 0
            counters.reportDroppedByPool = 0
            counters.lastReportNanoseconds = now
            return report
        }
        if let report {
            log.debug("\(Self.describe(report), privacy: .public)")
        }
    }

    func recordIdle() {
        state.withLock { $0.idle += 1 }
    }

    func recordPoolExhausted() {
        state.withLock { counters in
            counters.droppedByPool += 1
            counters.reportDroppedByPool += 1
        }
    }

    func recordSegmentation(nanoseconds: UInt64) {
        let milliseconds = Self.milliseconds(nanoseconds)
        state.withLock { counters in
            if let previous = counters.segmentationEMA {
                counters.segmentationEMA = Self.smoothed(previous, milliseconds)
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
            stats.renderMilliseconds = Self.rounded(counters.renderEMA)
            stats.graphMilliseconds = Self.rounded(counters.graphEMA)
            stats.drawMilliseconds = Self.rounded(counters.drawEMA)
            stats.captureWaitMilliseconds = Self.rounded(counters.captureWaitEMA)
            stats.emitMilliseconds = Self.rounded(counters.emitEMA)
            stats.segmentationMilliseconds = counters.segmentationEMA.map(Self.rounded)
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

    // MARK: Arithmetic

    private static func milliseconds(_ nanoseconds: UInt64) -> Double {
        Double(nanoseconds) / 1_000_000
    }

    private static func smoothed(_ average: Double, _ sample: Double) -> Double {
        average + smoothing * (sample - average)
    }

    private static func rounded(_ milliseconds: Double) -> Double {
        (milliseconds * 10).rounded() / 10
    }

    /// One line, once a second, in the order the frame travels.
    private static func describe(_ report: Report) -> String {
        let ages = report.overlayAges.map { age in age.map { String(format: "%.2f s", $0) } ?? "–" }
        var line = String(
            format: "%d fps · capture wait %.1f ms · graph %.1f ms · draw %.1f ms · render %.1f ms · emit %.1f ms",
            report.frames, report.captureWait, report.graph, report.draw, report.render, report.emit)
        if let segmentation = report.segmentation {
            line += String(format: " · segmentation %.1f ms", segmentation)
        }
        line += " · overlays [\(ages.joined(separator: ", "))] · pool drops \(report.droppedByPool)"
        return line
    }
}
