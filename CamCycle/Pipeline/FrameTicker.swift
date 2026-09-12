import Foundation

/// A fixed-rate clock for frames that have no camera behind them.
///
/// While Be Right Back is on, the outgoing card must keep flowing even if the
/// cameras are paused or absent — the extension falls back to its own
/// placeholder after a second and a half of silence. A camera-clocked card
/// would stop with the camera, so the card gets a clock of its own, on the
/// processing queue so it never races a live frame.
final class FrameTicker {

    private let queue: DispatchQueue
    private let interval: DispatchTimeInterval
    private let handler: () -> Void
    private var timer: DispatchSourceTimer?

    init(queue: DispatchQueue, frameRate: Int32, handler: @escaping () -> Void) {
        self.queue = queue
        interval = .nanoseconds(Int(1_000_000_000 / Int64(frameRate)))
        self.handler = handler
    }

    /// Call on `queue`. Idempotent.
    func start() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.handler() }
        timer.resume()
        self.timer = timer
    }

    /// Call on `queue`.
    func stop() {
        timer?.cancel()
        timer = nil
    }
}
