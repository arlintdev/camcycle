import Combine
import Foundation
import SystemExtensions
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "sysext-status")

/// A marketing version plus build number, ordered the way `sysextd` orders them.
struct ExtensionVersion: Equatable, Comparable, CustomStringConvertible {

    let short: String
    let build: String

    init(short: String, build: String) {
        self.short = short
        self.build = build
    }

    init?(infoDictionary: [String: Any]?) {
        guard let short = infoDictionary?["CFBundleShortVersionString"] as? String,
            let build = infoDictionary?["CFBundleVersion"] as? String
        else { return nil }
        self.init(short: short, build: build)
    }

    static func < (lhs: ExtensionVersion, rhs: ExtensionVersion) -> Bool {
        switch lhs.short.compare(rhs.short, options: .numeric) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return lhs.build.compare(rhs.build, options: .numeric) == .orderedAscending
        }
    }

    var description: String { "\(short) (\(build))" }
}

/// Reports what `sysextd` actually holds for the camera extension.
///
/// Whether the CMIO device is visible says only that *some* copy is running. It
/// cannot tell a pending approval from a missing install, and it cannot notice
/// that the running copy is older than the one inside this app bundle — which
/// is exactly the situation after an upgrade. Asking `sysextd` for the
/// extension's properties can. An in-flight install or removal is folded in
/// here too, so every piece of UI reads a single value.
final class ExtensionStatusMonitor: NSObject, ObservableObject {

    enum Status: Equatable {
        /// Not asked yet, or `sysextd` refused to answer; the message says why.
        case unknown(String?)
        case notInstalled
        /// Staged, but the user has not yet allowed it in System Settings.
        case awaitingApproval
        case installed(version: ExtensionVersion, updateAvailable: Bool)
        /// Present but switched off by the user in System Settings.
        case disabled(version: ExtensionVersion)
        /// Only copies waiting to be removed at the next restart remain.
        case uninstalling
        /// An install or removal request is in flight.
        case working(String)
    }

    @Published private(set) var status: Status = .unknown(nil)

    /// Why the most recent install or removal failed, until the next one starts.
    ///
    /// Kept beside `status` rather than folded into it: a failed request says
    /// nothing about what `sysextd` holds now, and treating it as the status
    /// would hide every later answer for as long as the process lives.
    @Published private(set) var lastRequestError: String?

    /// The copy embedded in this app — what an install or update would activate.
    let bundledVersion: ExtensionVersion?

    private let manager: SystemExtensionManager
    private var managerStatus: SystemExtensionManager.Status = .idle
    private var installedStatus: Status = .unknown(nil)
    private var cancellables: Set<AnyCancellable> = []

    private var inFlightRequest: OSSystemExtensionRequest?
    private var refreshQueued = false
    private var approvalTimer: Timer?

    /// Approval happens in System Settings, where nothing tells us about it, so
    /// poll slowly while waiting. Slow enough to be free; quick enough that the
    /// menu is right by the time the user comes back to it.
    private static let approvalPollInterval: TimeInterval = 10

    init(manager: SystemExtensionManager) {
        self.manager = manager
        bundledVersion = Self.readBundledVersion()
        super.init()

        manager.$status
            .sink { [weak self] status in self?.managerStatusChanged(to: status) }
            .store(in: &cancellables)
    }

    deinit {
        approvalTimer?.invalidate()
    }

    // MARK: Refreshing

    /// Asks `sysextd` again. Cheap, so callers refresh on every event that could
    /// have changed the answer rather than guessing which ones did.
    func refresh() {
        guard inFlightRequest == nil else {
            refreshQueued = true
            return
        }
        let request = OSSystemExtensionRequest.propertiesRequest(
            forExtensionWithIdentifier: CamCycleConstants.extensionBundleIdentifier, queue: .main)
        request.delegate = self
        inFlightRequest = request
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    /// One query delivers both `foundProperties` and `didFinishWithResult`, so
    /// only the request still on record may release the slot; otherwise the
    /// trailing callback of a finished query would free the one submitted
    /// after it and the coalescing would let requests pile up.
    private func finishQuery(_ request: OSSystemExtensionRequest) {
        guard request === inFlightRequest else { return }
        inFlightRequest = nil
        if refreshQueued {
            refreshQueued = false
            refresh()
        }
    }

    private func managerStatusChanged(to newStatus: SystemExtensionManager.Status) {
        let wasBusy = managerStatus != .idle
        switch newStatus {
        case .failed(let message):
            // The request is over; what sysextd holds is once again the truth,
            // with the failure noted alongside rather than in its place.
            lastRequestError = message
            managerStatus = .idle
        case .working:
            lastRequestError = nil
            managerStatus = newStatus
        case .idle, .needsApproval:
            managerStatus = newStatus
        }
        recompute()

        // An install or removal just ended, one way or the other; whatever
        // sysextd has now is the truth.
        if wasBusy, managerStatus == .idle {
            refresh()
        }
    }

    // MARK: Deriving the status

    private func recompute() {
        let folded: Status
        switch managerStatus {
        case .working(let message):
            folded = .working(message)
        case .needsApproval:
            folded = .awaitingApproval
        case .idle, .failed:
            folded = installedStatus
        }
        if folded != status {
            status = folded
        }
        updateApprovalPolling()
    }

    private func updateApprovalPolling() {
        if status == .awaitingApproval {
            guard approvalTimer == nil else { return }
            let timer = Timer.scheduledTimer(
                withTimeInterval: Self.approvalPollInterval, repeats: true
            ) { [weak self] _ in self?.refresh() }
            timer.tolerance = 2
            approvalTimer = timer
        } else {
            approvalTimer?.invalidate()
            approvalTimer = nil
        }
    }

    /// Several entries can come back at once — a copy staged for removal on
    /// reboot alongside its replacement, for instance — so the live one wins.
    private static func derive(
        from properties: [OSSystemExtensionProperties], bundled: ExtensionVersion?
    ) -> Status {
        guard !properties.isEmpty else { return .notInstalled }

        let live = properties.filter { !$0.isUninstalling }
        guard !live.isEmpty else { return .uninstalling }

        if let enabled = live.first(where: \.isEnabled) {
            let installed = version(of: enabled)
            return .installed(
                version: installed,
                updateAvailable: bundled.map { $0 > installed } ?? false)
        }
        if live.contains(where: \.isAwaitingUserApproval) {
            return .awaitingApproval
        }
        let newest = live.max { version(of: $0) < version(of: $1) }!
        return .disabled(version: version(of: newest))
    }

    private static func version(of properties: OSSystemExtensionProperties) -> ExtensionVersion {
        ExtensionVersion(short: properties.bundleShortVersion, build: properties.bundleVersion)
    }

    private static func readBundledVersion() -> ExtensionVersion? {
        let url = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/SystemExtensions", isDirectory: true)
            .appendingPathComponent(
                "\(CamCycleConstants.extensionBundleIdentifier).systemextension", isDirectory: true)
        guard let version = ExtensionVersion(infoDictionary: Bundle(url: url)?.infoDictionary) else {
            log.error("no embedded camera extension found at \(url.path, privacy: .public)")
            return nil
        }
        return version
    }
}

// MARK: - OSSystemExtensionRequestDelegate

extension ExtensionStatusMonitor: OSSystemExtensionRequestDelegate {

    func request(
        _ request: OSSystemExtensionRequest, foundProperties properties: [OSSystemExtensionProperties]
    ) {
        guard request === inFlightRequest else { return }
        for entry in properties {
            log.info(
                "extension \(entry.bundleShortVersion, privacy: .public) (\(entry.bundleVersion, privacy: .public)) enabled=\(entry.isEnabled) awaitingApproval=\(entry.isAwaitingUserApproval) uninstalling=\(entry.isUninstalling)"
            )
        }
        installedStatus = Self.derive(from: properties, bundled: bundledVersion)
        recompute()
        finishQuery(request)
    }

    func request(
        _ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result
    ) {
        finishQuery(request)
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        guard request === inFlightRequest else { return }
        log.error("properties request failed: \(error.localizedDescription, privacy: .public)")
        installedStatus = .unknown(error.localizedDescription)
        recompute()
        finishQuery(request)
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        // Reading properties never needs approval; only activation does.
    }

    func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension replacement: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        // A properties request replaces nothing; refuse if ever asked.
        .cancel
    }
}
