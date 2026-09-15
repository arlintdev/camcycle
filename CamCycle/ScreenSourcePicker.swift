import AppKit
import ScreenCaptureKit

/// The system's window and application picker, wrapped so the model sees a
/// `ScreenSource` and never a filter.
///
/// `SCContentSharingPicker` is the one way to let the user choose a window
/// without CamCycle enumerating window titles into its own UI. It exists on
/// macOS 14.0, but naming what was picked — `includedWindows` and
/// `includedApplications` on the returned filter — is annotated macOS 15.2
/// in the SDK; below that the picker is not offered, and displays, which
/// need no picker, still work. Main thread.
final class ScreenSourcePicker: NSObject, SCContentSharingPickerObserver {

    enum Outcome {
        case picked(ScreenSource, ScreenMatch)
        case cancelled
        case failed(String)
    }

    /// Main thread; one call per presentation.
    var onOutcome: ((Outcome) -> Void)?

    /// Whether a picked window or application can be named on this release.
    static var supportsNamedContent: Bool {
        if #available(macOS 15.2, *) { return true }
        return false
    }

    override init() {
        super.init()
        SCContentSharingPicker.shared.add(self)
    }

    deinit {
        SCContentSharingPicker.shared.remove(self)
    }

    /// Configures the shared picker for a single window or application and
    /// presents it. Displays are already in the sources list and multiple
    /// selections have no row to live in, so neither mode is offered;
    /// CamCycle's own windows are left out because sharing the preview into
    /// the preview is a feedback loop.
    func present() {
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow, .singleApplication]
        configuration.excludedBundleIDs = [CamCycleConstants.appBundleIdentifier]
        configuration.allowsChangingSelectedContent = false
        picker.configuration = configuration
        picker.isActive = true
        picker.present()
    }

    // MARK: SCContentSharingPickerObserver (any thread)

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        finish(with: Self.outcome(for: filter))
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        finish(with: .cancelled)
    }

    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        finish(with: .failed(error.localizedDescription))
    }

    /// A display, which the modes exclude, or an empty selection is a
    /// failure with a sentence rather than a source with nothing behind it.
    private static func outcome(for filter: SCContentFilter) -> Outcome {
        guard #available(macOS 15.2, *) else {
            return .failed("Window and app sources need macOS 15.2 or later.")
        }
        switch filter.style {
        case .window:
            if let window = filter.includedWindows.first {
                return .picked(ScreenSource(window: window), .window(window))
            }
        case .application:
            if let application = filter.includedApplications.first {
                return .picked(ScreenSource(application: application), .application(application))
            }
        default:
            break
        }
        return .failed("Nothing usable was chosen.")
    }

    /// Deactivated after every outcome, so the system's picker affordance
    /// does not linger while CamCycle is not asking.
    private func finish(with outcome: Outcome) {
        DispatchQueue.main.async { [weak self] in
            SCContentSharingPicker.shared.isActive = false
            self?.onOutcome?(outcome)
        }
    }
}
