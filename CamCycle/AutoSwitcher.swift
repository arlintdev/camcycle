import Foundation

/// Rotates through the sources in the rotation on a fixed interval.
///
/// Kept separate from `SourceCatalog` so the catalog stays a plain model of
/// what is available and chosen, with no notion of time.
final class AutoSwitcher {

    /// Intervals offered in the menu.
    static let intervals: [TimeInterval] = [5, 10, 15, 30, 60, 120, 300]

    private static let intervalKey = "AutoSwitchInterval"
    private static let enabledKey = "AutoSwitchEnabled"

    private var timer: DispatchSourceTimer?
    private let advance: () -> Void

    private(set) var interval: TimeInterval {
        didSet { UserDefaults.standard.set(interval, forKey: Self.intervalKey) }
    }

    private(set) var isRunning = false {
        didSet { UserDefaults.standard.set(isRunning, forKey: Self.enabledKey) }
    }

    /// When the next switch is due, for a countdown; nil while stopped.
    private(set) var nextSwitchDate: Date?

    var onChange: (() -> Void)?

    init(advance: @escaping () -> Void) {
        self.advance = advance
        let saved = UserDefaults.standard.double(forKey: Self.intervalKey)
        interval = Self.intervals.contains(saved) ? saved : 30
    }

    /// Resumes a rotation that was running when the app last quit.
    func restoreIfPreviouslyRunning() {
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }
        start()
    }

    func start() {
        stopTimer()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
        nextSwitchDate = Date().addingTimeInterval(interval)
        isRunning = true
        onChange?()
    }

    func stop() {
        stopTimer()
        nextSwitchDate = nil
        isRunning = false
        onChange?()
    }

    private func tick() {
        advance()
        nextSwitchDate = Date().addingTimeInterval(interval)
        onChange?()
    }

    func toggle() {
        isRunning ? stop() : start()
    }

    /// Changing the interval restarts the countdown rather than letting the
    /// current one finish, so the new setting takes effect immediately.
    func setInterval(_ newValue: TimeInterval) {
        interval = newValue
        if isRunning { start() } else { onChange?() }
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    static func label(for interval: TimeInterval) -> String {
        switch interval {
        case ..<60:
            return "Every \(Int(interval)) seconds"
        case 60:
            return "Every minute"
        default:
            return "Every \(Int(interval / 60)) minutes"
        }
    }
}
