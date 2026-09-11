import AVFoundation
import AppKit
import Combine
import Foundation
import ServiceManagement

/// The one object every piece of UI reads from and every action goes through.
///
/// The menu and the settings window show identical state because both observe
/// this and nothing else. Whatever the components underneath change lands in a
/// published property here, and anything the user can do is an intent method
/// here, so the two front ends cannot drift. Main thread only: every callback
/// wired below is delivered on main.
final class AppModel: ObservableObject {

    enum GameModeOutcome: Equatable {
        case enabled
        case disabled
        /// The system prompt has been raised; the user must grant access first.
        case needsAccessibilityPermission
        /// Permission is there but the event tap could not be created.
        case tapUnavailable
    }

    /// What the primary extension button should do right now.
    enum ExtensionAction: Equatable {
        case install
        case update(to: ExtensionVersion)
        case reinstall

        var title: String {
            switch self {
            case .install: return "Install Camera Extension…"
            case .update(let version): return "Update Camera Extension to \(version.short)…"
            case .reinstall: return "Reinstall Camera Extension…"
            }
        }
    }

    // MARK: Published state

    @Published private(set) var cameras: [AVCaptureDevice] = []
    @Published private(set) var selectedCamera: AVCaptureDevice?
    @Published private(set) var excludedFromRotation: Set<String> = []
    @Published private(set) var sinkState: VirtualCameraSink.State = .notFound
    @Published private(set) var extensionStatus: ExtensionStatusMonitor.Status = .unknown(nil)
    /// Why the last install or removal failed; cleared when the next one starts.
    @Published private(set) var lastExtensionRequestError: String?

    /// Authoritative. The capture engine applies it on its own queue, so the UI
    /// must never read the engine's copy back — it lags.
    @Published private(set) var isPaused = false
    @Published private(set) var isMirrored: Bool
    @Published private(set) var isAutoSwitching = false
    @Published private(set) var autoSwitchInterval: TimeInterval = 30
    @Published private(set) var isGameModeEnabled = false
    @Published private(set) var isOpenAtLoginEnabled = false
    @Published private(set) var cameraAuthorization: AVAuthorizationStatus
    @Published private(set) var hasAccessibilityPermission = false

    var cameraAccessGranted: Bool { cameraAuthorization == .authorized }
    var bundledExtensionVersion: ExtensionVersion? { extensionMonitor.bundledVersion }

    // MARK: Components

    private let catalog = CameraCatalog()
    private let sink = VirtualCameraSink()
    private let capture: CaptureEngine
    private let extensionManager = SystemExtensionManager()
    private let extensionMonitor: ExtensionStatusMonitor

    private lazy var autoSwitcher = AutoSwitcher { [weak self] in
        self?.catalog.selectNextInRotation()
    }
    private lazy var gameModeHotKeys = GameModeHotKeys { [weak self] action in
        self?.perform(action)
    }
    private var hotKeys: HotKeyManager?

    private var rotationWasRunningBeforePause = false
    private var cancellables: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []

    private static let mirrorDefaultsKey = "MirrorOutgoingImage"
    private static let gameModeDefaultsKey = "ShortcutsWorkInGames"

    init() {
        capture = CaptureEngine(sink: sink)
        extensionMonitor = ExtensionStatusMonitor(manager: extensionManager)
        isMirrored = UserDefaults.standard.bool(forKey: Self.mirrorDefaultsKey)
        cameraAuthorization = AVCaptureDevice.authorizationStatus(for: .video)
        capture.isMirrored = isMirrored

        catalog.$cameras.assign(to: &$cameras)
        catalog.$selected.assign(to: &$selectedCamera)
        catalog.$excludedFromRotation.assign(to: &$excludedFromRotation)
        catalog.onSelectionChange = { [weak self] device in self?.capture.use(device) }

        sink.onStateChange = { [weak self] state in
            self?.sinkState = state
            // The device appearing or vanishing is the strongest hint that
            // sysextd's answer has changed.
            self?.extensionMonitor.refresh()
        }

        extensionMonitor.$status.assign(to: &$extensionStatus)

        // A newly enabled extension is a new process with new streams. The old
        // sink connection may still look valid by device ID, so reconnect on
        // the version changing rather than trusting that check.
        extensionMonitor.$status
            .compactMap { status -> ExtensionVersion? in
                if case .installed(let version, _) = status { return version }
                return nil
            }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] version in
                self?.sink.forceReconnect(reason: "extension \(version) became active")
            }
            .store(in: &cancellables)
        extensionMonitor.$lastRequestError.assign(to: &$lastExtensionRequestError)

        autoSwitcher.onChange = { [weak self] in
            guard let self else { return }
            self.isAutoSwitching = self.autoSwitcher.isRunning
            self.autoSwitchInterval = self.autoSwitcher.interval
        }
        autoSwitchInterval = autoSwitcher.interval
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: Lifecycle

    func start() {
        sink.start()

        hotKeys = HotKeyManager(perform: { [weak self] in self?.perform($0) })
        if UserDefaults.standard.bool(forKey: Self.gameModeDefaultsKey) {
            setGameMode(true, prompting: false)
        }

        autoSwitcher.restoreIfPreviouslyRunning()
        refreshEnvironment()

        capture.requestAccess { [weak self] granted in
            guard let self else { return }
            self.cameraAuthorization = AVCaptureDevice.authorizationStatus(for: .video)
            if granted {
                self.catalog.refresh()
                self.capture.use(self.catalog.selected)
            }
        }

        // Permissions and sysextd are changed behind our back in System
        // Settings; coming back to the app is the moment to look again.
        observers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in self?.refreshEnvironment() })
    }

    func stop() {
        // The rotation is deliberately left as it is: stopping it would record
        // "off" and defeat restoring it at the next launch.
        capture.stop()
        sink.stop()
    }

    /// Re-reads everything that lives outside the process.
    func refreshEnvironment() {
        let authorization = AVCaptureDevice.authorizationStatus(for: .video)
        if authorization != cameraAuthorization {
            cameraAuthorization = authorization
            if authorization == .authorized {
                catalog.refresh()
                capture.use(catalog.selected)
            }
        }
        hasAccessibilityPermission = GameModeHotKeys.hasAccessibilityPermission
        isOpenAtLoginEnabled = SMAppService.mainApp.status == .enabled
        extensionMonitor.refresh()
    }

    // MARK: Cameras

    func selectCamera(_ device: AVCaptureDevice) {
        prepareForExplicitChoice()
        catalog.select(device)
    }

    /// 1-based, matching the `⌃⌘1` … `⌃⌘9` shortcuts and the menu order.
    func selectCamera(at position: Int) {
        prepareForExplicitChoice()
        catalog.select(index: position)
    }

    /// An explicit choice should stick, not be overwritten a moment later by
    /// the rotation. Choosing a camera while paused means you want that
    /// camera, so it also resumes — without bringing a suspended rotation back.
    private func prepareForExplicitChoice() {
        // Cleared first so resuming does not restart the rotation only for it
        // to be stopped again a line later.
        rotationWasRunningBeforePause = false
        if isPaused { setPaused(false) }
        if autoSwitcher.isRunning { autoSwitcher.stop() }
    }

    func cycle() {
        catalog.selectNext()
    }

    func isSelected(_ device: AVCaptureDevice) -> Bool {
        device.uniqueID == selectedCamera?.uniqueID
    }

    func shortcutLabel(forCameraAt position: Int) -> String? {
        position <= 9 ? HotKeyManager.selectShortcutLabel(position) : nil
    }

    // MARK: Rotation membership

    func isInRotation(_ device: AVCaptureDevice) -> Bool {
        catalog.isInRotation(device)
    }

    func setRotation(_ included: Bool, for device: AVCaptureDevice) {
        catalog.setRotation(included, for: device)
    }

    // MARK: Auto-switch

    func setAutoSwitch(enabled: Bool) {
        if enabled {
            autoSwitcher.start()
        } else {
            // Turning it off while paused must not have it spring back on resume.
            rotationWasRunningBeforePause = false
            autoSwitcher.stop()
        }
    }

    func toggleAutoSwitch() {
        setAutoSwitch(enabled: !autoSwitcher.isRunning)
    }

    func setAutoSwitchInterval(_ interval: TimeInterval) {
        autoSwitcher.setInterval(interval)
    }

    /// Picking an interval from the menu is also the way to start the rotation.
    func startAutoSwitch(every interval: TimeInterval) {
        autoSwitcher.setInterval(interval)
        if !autoSwitcher.isRunning { autoSwitcher.start() }
    }

    // MARK: Pause and mirror

    func togglePause() {
        setPaused(!isPaused)
    }

    /// Releases the cameras, or takes them back.
    ///
    /// A running rotation is suspended rather than cancelled, so resuming puts
    /// things back exactly as they were.
    func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }

        if paused {
            rotationWasRunningBeforePause = autoSwitcher.isRunning
            if autoSwitcher.isRunning { autoSwitcher.stop() }
        } else if rotationWasRunningBeforePause {
            autoSwitcher.start()
            rotationWasRunningBeforePause = false
        }

        isPaused = paused
        capture.setPaused(paused)
    }

    func setMirror(_ mirrored: Bool) {
        guard mirrored != isMirrored else { return }
        isMirrored = mirrored
        capture.isMirrored = mirrored
        UserDefaults.standard.set(mirrored, forKey: Self.mirrorDefaultsKey)
    }

    func toggleMirror() {
        setMirror(!isMirrored)
    }

    // MARK: Shortcuts

    /// Shared by both shortcut mechanisms so their behaviour cannot diverge.
    private func perform(_ action: HotKeyManager.Action) {
        switch action {
        case .select(let position):
            selectCamera(at: position)
        case .cycleNext:
            cycle()
        case .toggleAutoSwitch:
            toggleAutoSwitch()
        case .togglePause:
            togglePause()
        }
    }

    /// Full-screen games capture the keyboard, so the Carbon hot keys never
    /// reach us there. An event tap does, but needs Accessibility, so this
    /// stays off until the user asks for it. Only one mechanism may own the
    /// combinations at a time.
    ///
    /// `prompting` raises the system's Accessibility prompt when permission is
    /// missing. Off at launch, where the user asked for nothing just now.
    @discardableResult
    func setGameMode(_ enabled: Bool, prompting: Bool = true) -> GameModeOutcome {
        hasAccessibilityPermission = GameModeHotKeys.hasAccessibilityPermission

        guard enabled else {
            gameModeHotKeys.stop()
            if hotKeys == nil {
                hotKeys = HotKeyManager(perform: { [weak self] in self?.perform($0) })
            }
            UserDefaults.standard.set(false, forKey: Self.gameModeDefaultsKey)
            isGameModeEnabled = false
            return .disabled
        }

        guard hasAccessibilityPermission else {
            if prompting { GameModeHotKeys.requestAccessibilityPermission() }
            UserDefaults.standard.set(false, forKey: Self.gameModeDefaultsKey)
            isGameModeEnabled = false
            return .needsAccessibilityPermission
        }

        hotKeys?.unregisterAll()
        hotKeys = nil

        guard gameModeHotKeys.start() else {
            hotKeys = HotKeyManager(perform: { [weak self] in self?.perform($0) })
            UserDefaults.standard.set(false, forKey: Self.gameModeDefaultsKey)
            isGameModeEnabled = false
            return .tapUnavailable
        }

        UserDefaults.standard.set(true, forKey: Self.gameModeDefaultsKey)
        isGameModeEnabled = true
        return .enabled
    }

    // MARK: Extension

    func installExtension() {
        extensionManager.install()
    }

    func removeExtension() {
        extensionManager.uninstall()
    }

    func refreshExtensionStatus() {
        extensionMonitor.refresh()
    }

    var extensionAction: ExtensionAction {
        switch extensionStatus {
        case .notInstalled, .uninstalling:
            return .install
        case .installed(_, let updateAvailable):
            if updateAvailable, let bundled = bundledExtensionVersion {
                return .update(to: bundled)
            }
            return .reinstall
        case .disabled, .awaitingApproval, .working:
            return .reinstall
        case .unknown:
            return sinkState == .notFound ? .install : .reinstall
        }
    }

    /// True while an install or removal request is running, when a second one
    /// would only confuse sysextd.
    var isExtensionBusy: Bool {
        if case .working = extensionStatus { return true }
        return false
    }

    /// Removal is offered whenever sysextd holds anything at all — including a
    /// copy that is installed but not yet feeding, which is exactly when
    /// removing and reinstalling helps — but not when there is nothing to
    /// deactivate, where the request could only fail.
    var canRemoveExtension: Bool {
        !isExtensionBusy && extensionStatus != .notInstalled
    }

    // MARK: Login

    func setOpenAtLogin(_ enabled: Bool) throws {
        defer { isOpenAtLoginEnabled = SMAppService.mainApp.status == .enabled }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    // MARK: Wording

    /// The menu's top line and the settings window's summary.
    var statusHeadline: String {
        switch extensionStatus {
        case .working(let message):
            return message
        case .awaitingApproval:
            return "Approve CamCycle in System Settings ▸ General ▸ Login Items"
        case .notInstalled:
            // The one state where a failed request leaves nothing else to
            // show for it, so the reason goes on the top line.
            if let failure = extensionRequestFailureDescription {
                return "Camera extension not installed — \(failure)"
            }
            return "Camera extension not installed"
        case .uninstalling:
            return "Camera extension is removed when you restart the Mac"
        case .disabled:
            return "Camera extension turned off in System Settings"
        case .installed, .unknown:
            return feedHeadline
        }
    }

    private var feedHeadline: String {
        switch sinkState {
        case .connected:
            if isPaused { return "Paused — no camera in use" }
            return "Feeding “CamCycle” from \(selectedCamera?.localizedName ?? "no camera")"
        case .deviceOnly:
            return "Camera extension installed, but not receiving video"
        case .notFound:
            if case .installed = extensionStatus {
                return "Camera extension installed, but not receiving video"
            }
            return "Camera extension not installed"
        }
    }

    /// What sysextd holds, with versions.
    var extensionDescription: String {
        switch extensionStatus {
        case .unknown(nil):
            return "Checking…"
        case .unknown(let message?):
            return "Unavailable: \(message)"
        case .notInstalled:
            return "Not installed"
        case .awaitingApproval:
            return "Waiting for approval in System Settings"
        case .installed(let version, let updateAvailable):
            if updateAvailable, let bundled = bundledExtensionVersion {
                return "Version \(version) installed — version \(bundled) is available"
            }
            return "Version \(version) installed"
        case .disabled(let version):
            return "Version \(version) installed, but turned off in System Settings"
        case .uninstalling:
            return "Removal finishes when you restart the Mac"
        case .working(let message):
            return message
        }
    }

    /// The last install or removal's failure, worded for a secondary line
    /// beneath `extensionDescription`; nil once a new request starts.
    var extensionRequestFailureDescription: String? {
        lastExtensionRequestError.map { "Last attempt failed: \($0)" }
    }

    /// Whether frames are reaching the virtual camera.
    var feedDescription: String {
        switch sinkState {
        case .connected:
            if isPaused { return "Paused" }
            return "Feeding from \(selectedCamera?.localizedName ?? "no camera")"
        case .deviceOnly:
            return "Installed, but not receiving video"
        case .notFound:
            if case .installed = extensionStatus { return "Installed, but not receiving video" }
            return "Not installed"
        }
    }

    var cameraAccessDescription: String {
        switch cameraAuthorization {
        case .authorized: return "Allowed"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not yet requested"
        @unknown default: return "Unknown"
        }
    }
}
