import Foundation
import SystemExtensions
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "sysext")

/// Installs, replaces and removes the CamCycle camera extension.
final class SystemExtensionManager: NSObject, ObservableObject {

    enum Status: Equatable {
        case idle
        case working(String)
        case needsApproval
        case failed(String)
    }

    @Published private(set) var status: Status = .idle

    func install() {
        submit(
            OSSystemExtensionRequest.activationRequest(
                forExtensionWithIdentifier: CamCycleConstants.extensionBundleIdentifier,
                queue: .main),
            describedAs: "Installing the camera extension…")
    }

    func uninstall() {
        submit(
            OSSystemExtensionRequest.deactivationRequest(
                forExtensionWithIdentifier: CamCycleConstants.extensionBundleIdentifier,
                queue: .main),
            describedAs: "Removing the camera extension…")
    }

    private func submit(_ request: OSSystemExtensionRequest, describedAs description: String) {
        request.delegate = self
        status = .working(description)
        OSSystemExtensionManager.shared.submitRequest(request)
    }
}

extension SystemExtensionManager: OSSystemExtensionRequestDelegate {

    func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension replacement: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        log.info(
            "replacing extension \(existing.bundleShortVersion, privacy: .public) with \(replacement.bundleShortVersion, privacy: .public)"
        )
        return .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        log.info("extension request needs user approval in System Settings")
        status = .needsApproval
    }

    func request(
        _ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result
    ) {
        switch result {
        case .completed:
            // A no-op replacement also reports .completed, so say so rather
            // than silently returning to idle with no visible change.
            log.info("extension request completed")
            status = .idle
        case .willCompleteAfterReboot:
            // Not a failure: sysextd already records the copy as pending
            // removal or replacement, and the status monitor reads that back
            // in words the user can act on.
            log.info("extension request finishes after reboot")
            status = .idle
        @unknown default:
            status = .idle
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        log.error("extension request failed: \(error.localizedDescription, privacy: .public)")
        status = .failed(error.localizedDescription)
    }
}
