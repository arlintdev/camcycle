import AVFoundation
import AppKit
import Combine
import Foundation
import ServiceManagement

/// The one role a camera holds: the main picture, one overlay layer, or none.
enum CameraRole: Equatable {
    case main
    /// `index` is the position in `effects.layers` / `AppModel.layers`;
    /// `enabled` is false while the layer's camera is the main camera.
    case overlay(index: Int, enabled: Bool)
    case none
}

/// What the role control offers.
enum RoleChoice: CaseIterable {
    case main, overlay, off
}

/// A layer with its camera resolved against the catalog; a nil device means
/// the camera is not connected right now. Identified by the camera because
/// the role rules make it unique and it survives a reorder, so a move
/// animates the right row.
struct ResolvedLayer: Identifiable, Equatable {
    let index: Int
    let layer: OverlayLayer
    let device: AVCaptureDevice?

    var id: String { layer.cameraUniqueID }

    static func == (lhs: ResolvedLayer, rhs: ResolvedLayer) -> Bool {
        lhs.index == rhs.index && lhs.layer == rhs.layer && lhs.device?.uniqueID == rhs.device?.uniqueID
    }
}

/// The one object every piece of UI reads from and every action goes through.
///
/// The menu and the window show identical state because both observe this
/// and nothing else. Whatever the components underneath change lands in a
/// published property here, and anything the user can do is an intent method
/// here, so the front ends cannot drift. Main thread only: every callback
/// wired below is delivered on main.
///
/// Effects, presets, Be Right Back and preview intents live in
/// `AppModel+Effects.swift`, camera roles and overlay layers in
/// `AppModel+Layers.swift`, shortcut recording and rebinding in
/// `AppModel+Shortcuts.swift`; the state they write is declared here.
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
    @Published private(set) var isAutoSwitching = false
    @Published private(set) var autoSwitchInterval: TimeInterval = 30
    @Published private(set) var nextAutoSwitchDate: Date?
    @Published private(set) var isGameModeEnabled = false
    @Published private(set) var isOpenAtLoginEnabled = false
    @Published private(set) var cameraAuthorization: AVAuthorizationStatus
    @Published private(set) var hasAccessibilityPermission = false

    // Written only by the intents in `AppModel+Effects.swift` and `AppModel+Layers.swift`.

    /// The composed value the pipeline runs: the selected camera's preset plus
    /// the global settings and this session's flags.
    @Published var effects: EffectSettings
    /// `effects.camera.isMirrored`, kept as its own property for the menu.
    @Published var isMirrored: Bool
    /// `effects.beRightBack.active`.
    @Published var isBeRightBack = false
    /// `effects.layers` in order, each with its camera resolved.
    @Published var layers: [ResolvedLayer] = []
    @Published var beRightBackImage: CGImage?
    /// The stored image could not be read at launch; the card shows the
    /// solid version until the user chooses again.
    @Published var beRightBackImageUnavailable = false
    @Published var pipelineStats = PipelineStats()
    /// The degradation policy stepped blur down to keep the frame rate.
    @Published var blurQualityReduced = false
    @Published var isPreviewActive = false
    @Published var startHidden: Bool
    @Published var followsSystemAppearance: Bool

    // Written only by the intents in `AppModel+Shortcuts.swift`.

    /// Mirrors `HotKeyManager.bindings.current`, the one shortcut table.
    @Published var shortcuts: ShortcutBindings
    /// Combinations another app registered first; empty in game mode, where
    /// the event tap sees every keystroke regardless.
    @Published var unavailableShortcuts: Set<ShortcutAction> = []
    /// The action whose recorder is open, while both delivery mechanisms are
    /// suspended so the keystroke is captured rather than acted on.
    @Published var recordingShortcut: ShortcutAction?

    var cameraAccessGranted: Bool { cameraAuthorization == .authorized }
    var bundledExtensionVersion: ExtensionVersion? { extensionMonitor.bundledVersion }

    /// The window hosts this; frames reach it only while the preview is active.
    var previewLayer: AVSampleBufferDisplayLayer { capture.previewLayer }

    // MARK: Components

    let catalog = CameraCatalog()
    let sink = VirtualCameraSink()
    let capture: CaptureEngine
    let effectsStore = EffectSettingsStore()
    private let extensionManager = SystemExtensionManager()
    private let extensionMonitor: ExtensionStatusMonitor

    /// Per-camera framing keyed by `AVCaptureDevice.uniqueID`; a camera is
    /// present only once the user has changed something for it.
    var presets: [String: CameraPreset]
    /// The camera the composed preset belongs to; the one camera whose layer
    /// the role rules keep disabled.
    var mainCameraID: String?
    /// The device each overlay slot was last given, to avoid reopening it.
    var overlayFeedDeviceIDs: [String?] = Array(repeating: nil, count: OverlayLayer.maximumCount)
    var statsTimer: Timer?
    var slowBlurSamples = 0

    private lazy var autoSwitcher = AutoSwitcher { [weak self] in
        guard let self else { return }
        self.catalog.selectNextInRotation(skipping: self.overlaySkipSet)
    }
    private lazy var gameModeHotKeys = GameModeHotKeys { [weak self] action in
        self?.perform(action)
    }
    /// Nil while game mode owns the combinations.
    private var hotKeys: HotKeyManager? {
        didSet { unavailableShortcuts = hotKeys?.unavailable ?? [] }
    }

    private var rotationWasRunningBeforePause = false
    private var cancellables: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []

    private static let gameModeDefaultsKey = "ShortcutsWorkInGames"
    static let startHiddenDefaultsKey = "StartHidden"
    static let followsSystemAppearanceDefaultsKey = "AppearanceFollowsSystem"

    init() {
        let defaults = UserDefaults.standard
        capture = CaptureEngine(sink: sink)
        extensionMonitor = ExtensionStatusMonitor(manager: extensionManager)
        cameraAuthorization = AVCaptureDevice.authorizationStatus(for: .video)
        startHidden = defaults.bool(forKey: Self.startHiddenDefaultsKey)
        followsSystemAppearance = defaults.bool(forKey: Self.followsSystemAppearanceDefaultsKey)
        shortcuts = HotKeyManager.bindings.current

        // Compose the first snapshot before anything runs, so the first frame
        // from the restored camera already has that camera's framing.
        let loadedPresets = effectsStore.loadPresets()
        presets = loadedPresets
        var composed = effectsStore.loadGlobal()
        composed.beRightBack.hasImage = effectsStore.loadBookmark() != nil
        let selectedID = catalog.selected?.uniqueID
        let defaultPreset = CameraPreset.initial(legacyMirror: effectsStore.legacyMirrorDefault)
        composed.camera = selectedID.flatMap { loadedPresets[$0] } ?? defaultPreset
        if composed.migratedLegacyOverlay {
            composed.migratedLegacyOverlay = false
            if let overlayID = composed.layers.first?.cameraUniqueID {
                // 2.2 framed its inset with the overlay camera's preset, so a
                // Desk View the user had turned upside down or mirrored
                // rendered that way. Rotation and mirror carry over one to one
                // (zoom and pan do not translate to a card). Persisted now, in
                // the new shape, so a later change to that camera's main-role
                // framing cannot reach the inset through a repeat of this.
                let preset = loadedPresets[overlayID] ?? defaultPreset
                composed.layers[0].rotation = preset.rotation
                composed.layers[0].isMirrored = preset.isMirrored
                effectsStore.saveGlobal(composed)
            }
        }
        // The static form: `self` is not usable yet, and the rules need only
        // the main camera's ID.
        Self.enforceRoles(&composed, mainCameraID: selectedID)
        effects = composed
        isMirrored = composed.camera.isMirrored
        mainCameraID = selectedID

        HotKeyManager.bindings.$current.assign(to: &$shortcuts)
        catalog.$cameras.assign(to: &$cameras)
        catalog.$selected.assign(to: &$selectedCamera)
        catalog.$excludedFromRotation.assign(to: &$excludedFromRotation)
        catalog.onSelectionChange = { [weak self] device in self?.mainCameraChanged(to: device) }
        // The main camera unplugging should not land on an overlay's camera
        // while a camera with no role is there to take over.
        catalog.fallbackSkipping = { [weak self] in self?.overlaySkipSet ?? [] }
        // A camera coming or going may be a layer's camera.
        catalog.$cameras
            .dropFirst()
            .sink { [weak self] _ in self?.syncOverlayFeeds() }
            .store(in: &cancellables)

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
            self.nextAutoSwitchDate = self.autoSwitcher.nextSwitchDate
        }
        autoSwitchInterval = autoSwitcher.interval

        capture.apply(effects)
        syncOverlayFeeds()
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: Lifecycle

    func start() {
        sink.start()

        hotKeys = makeHotKeyManager()
        if UserDefaults.standard.bool(forKey: Self.gameModeDefaultsKey) {
            setGameMode(true, prompting: false)
        }

        autoSwitcher.restoreIfPreviouslyRunning()
        refreshEnvironment()
        restoreBeRightBackImage()
        updateStatsSampling()

        capture.requestAccess { [weak self] granted in
            guard let self else { return }
            self.cameraAuthorization = AVCaptureDevice.authorizationStatus(for: .video)
            if granted {
                self.catalog.refresh()
                self.capture.use(self.catalog.selected)
                self.syncOverlayFeeds()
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
        statsTimer?.invalidate()
        statsTimer = nil
        capture.stop()
        sink.stop()
        effectsStore.flush()
    }

    /// Re-reads everything that lives outside the process.
    func refreshEnvironment() {
        let authorization = AVCaptureDevice.authorizationStatus(for: .video)
        if authorization != cameraAuthorization {
            cameraAuthorization = authorization
            if authorization == .authorized {
                catalog.refresh()
                capture.use(catalog.selected)
                syncOverlayFeeds()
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

    /// Skips every enabled overlay's camera: landing on one would only turn
    /// that overlay off.
    func cycle() {
        catalog.selectNext(skipping: overlaySkipSet)
    }

    func isSelected(_ device: AVCaptureDevice) -> Bool {
        device.uniqueID == selectedCamera?.uniqueID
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

    // MARK: Pause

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

    // MARK: Shortcuts

    /// Shared by both shortcut mechanisms so their behaviour cannot diverge.
    private func perform(_ action: ShortcutAction) {
        switch action {
        case .selectCamera(let position):
            selectCamera(at: position)
        case .cycleNext:
            cycle()
        case .toggleAutoSwitch:
            toggleAutoSwitch()
        case .togglePause:
            togglePause()
        case .toggleBeRightBack:
            toggleBeRightBack()
        }
    }

    /// A Carbon manager wired to this model. Its registration failures land in
    /// `unavailableShortcuts`, and it starts suspended if a recorder is open
    /// right now, so switching game mode mid-recording cannot steal the keys.
    private func makeHotKeyManager() -> HotKeyManager {
        let manager = HotKeyManager(perform: { [weak self] in self?.perform($0) })
        manager.onUnavailableChange = { [weak self] unavailable in self?.unavailableShortcuts = unavailable }
        if isRecordingShortcut { manager.suspend() }
        return manager
    }

    /// While a shortcut is being recorded neither mechanism may act on the
    /// keystroke. Called by `AppModel+Shortcuts.swift`.
    func setShortcutDeliverySuspended(_ suspended: Bool) {
        if suspended {
            hotKeys?.suspend()
        } else {
            hotKeys?.resume()
        }
        gameModeHotKeys.isSuspended = suspended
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
                hotKeys = makeHotKeyManager()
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

        // Releasing the manager unregisters its combinations so the tap can
        // own them; only one mechanism may at a time.
        hotKeys = nil

        guard gameModeHotKeys.start() else {
            hotKeys = makeHotKeyManager()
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

    /// The menu's top line and the window's summary.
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
            return notInstalledHeadline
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
            if isBeRightBack {
                return isPaused ? "Be Right Back — no camera in use" : "Be Right Back — sending your card"
            }
            if isPaused { return "Paused — no camera in use" }
            return "Feeding “CamCycle” from \(selectedCamera?.displayName ?? "no camera")"
        case .deviceOnly:
            return "Camera extension installed, but not receiving video"
        case .notFound:
            if case .installed = extensionStatus {
                return "Camera extension installed, but not receiving video"
            }
            return notInstalledHeadline
        }
    }

    /// With the window open the pipeline runs for the preview alone, and the
    /// top line should say that rather than imply nothing is happening.
    private var notInstalledHeadline: String {
        isPreviewActive ? "Preview only — camera extension not installed" : "Camera extension not installed"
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
            if isBeRightBack { return "Sending the Be Right Back card" }
            if isPaused { return "Paused" }
            return "Feeding from \(selectedCamera?.displayName ?? "no camera")"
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

    /// The app's own version, as the About card and diagnostics show it.
    var appVersionDescription: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    /// Everything a bug report needs, in one paste. No device identifiers
    /// beyond camera names, and nothing the window does not already show.
    var diagnosticSummary: String {
        let effectsOn = [
            effects.framing.safeArea == .widescreen
                ? nil
                : "safe area \(effects.framing.safeArea.title)"
                    + (effects.framing.isFitActive ? " fit, \(effects.framing.fill.rawValue) bands" : ""),
            effects.color.isIdentity ? nil : "colour",
            effects.blur.enabled ? "blur \(effects.blur.activeQuality.rawValue)" : nil,
            effects.nameTag.enabled ? "name tag" : nil,
            effects.camera.zoom > 1 ? "zoom \(ValueFormat.multiplier(effects.camera.zoom))" : nil,
            effects.camera.rotation == .degrees0 ? nil : "rotation \(effects.camera.rotation.rawValue)°",
            effects.camera.isMirrored ? "mirror" : nil,
        ].compactMap { $0 }
        let lines = [
            "CamCycle \(appVersionDescription)",
            "Bundled extension: \(bundledExtensionVersion.map(String.init(describing:)) ?? "missing")",
            "Extension: \(extensionDescription)",
            "Virtual camera: \(feedDescription)",
            "Camera access: \(cameraAccessDescription)",
            "Main camera: \(selectedCamera?.displayName ?? "none")",
            "Overlays: \(layers.isEmpty ? "none" : layers.map(layerDescription).joined(separator: "; "))",
            "Effects: \(effectsOn.isEmpty ? "none" : effectsOn.joined(separator: ", "))",
            "Paused: \(isPaused)  Be Right Back: \(isBeRightBack)  Auto-Switch: \(isAutoSwitching)",
            "Shortcuts in games: \(isGameModeEnabled)  Shortcut table: \(shortcutsAreDefault ? "defaults" : "customised")"
                + (unavailableShortcuts.isEmpty
                    ? "" : "  Unavailable: \(unavailableShortcuts.map(\.identifier).sorted().joined(separator: ", "))"),
            "Pipeline: \(pipelineStats.framesPerSecond) fps, render \(pipelineStats.renderMilliseconds) ms"
                + " (graph \(pipelineStats.graphMilliseconds), draw \(pipelineStats.drawMilliseconds))"
                + ", capture wait \(pipelineStats.captureWaitMilliseconds) ms, emit \(pipelineStats.emitMilliseconds) ms"
                + (pipelineStats.segmentationMilliseconds.map { ", segmentation \($0) ms" } ?? "")
                + ", dropped by pool \(pipelineStats.droppedByPool)",
        ]
        return lines.joined(separator: "\n")
    }

    /// One layer for the diagnostics: `1 Desk View · bottom right · 25 %`, or
    /// with a free position `· custom (0.62, 0.31)`, and when disabled
    /// `· off (main camera)` — or plain `· off` once the main camera has moved
    /// on or the layer arrived switched off from a 2.2 blob.
    private func layerDescription(_ resolved: ResolvedLayer) -> String {
        let layer = resolved.layer
        let placement: String
        switch layer.placement {
        case .corner(let corner):
            placement = corner.title.lowercased()
        case .free(let x, let y):
            placement = String(format: "custom (%.2f, %.2f)", x, y)
        }
        var parts = [
            "\(resolved.index + 1) \(resolved.device?.displayName ?? "not connected")",
            placement,
            ValueFormat.percent(layer.sizeFraction),
        ]
        if !layer.enabled {
            parts.append(layer.cameraUniqueID == mainCameraID ? "off (main camera)" : "off")
        }
        return parts.joined(separator: " · ")
    }
}
