import AVFoundation
import AppKit
import Combine
import Foundation
import ServiceManagement

/// The one role a source holds: the main picture, one overlay layer, or none.
enum SourceRole: Equatable {
    case main
    /// `index` is the position in `effects.layers` / `AppModel.layers`;
    /// `enabled` is false while the layer's source is the main source.
    case overlay(index: Int, enabled: Bool)
    case none
}

/// What the role control offers.
enum RoleChoice: CaseIterable {
    case main, overlay, off
}

/// A layer with its source resolved against the catalog. A nil source is
/// one the catalog does not list — a camera unplugged, a display
/// disconnected; a listed source that is not available is a picked window
/// or app that cannot be found. Both read as "not delivering" to the feeds
/// and as an unavailable row to the UI. Identified by the source because the
/// role rules make it unique and it survives a reorder, so a move animates
/// the right row.
struct ResolvedLayer: Identifiable, Equatable {
    let index: Int
    let layer: OverlayLayer
    let source: Source?

    var id: String { layer.sourceID.rawValue }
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
/// `AppModel+Effects.swift`, source roles and overlay layers in
/// `AppModel+Layers.swift`, screen sources, the picker and Screen Recording
/// in `AppModel+Screens.swift`, shortcut recording and rebinding in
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

    @Published private(set) var sources: [Source] = []
    @Published private(set) var selectedSource: Source?
    @Published private(set) var excludedFromRotation: Set<String> = []
    @Published private(set) var screensInRotation: Set<String> = []
    @Published private(set) var screenRecordingAccess: ScreenRecordingAccess
    @Published private(set) var sinkState: VirtualCameraSink.State = .notFound
    @Published private(set) var extensionStatus: ExtensionStatusMonitor.Status = .unknown(nil)
    /// Why the last install or removal failed; cleared when the next one starts.
    @Published private(set) var lastExtensionRequestError: String?

    /// Authoritative. The capture engine applies it on its own queue, so the UI
    /// must never read the engine's copy back — it lags.
    @Published private(set) var isPaused = false
    /// The sources are released because nothing is looking at the output: no
    /// app is reading the virtual camera and the preview is not on screen.
    /// Starts true so a launch with nobody watching never opens a camera; the
    /// first look at the sink and the window settles it.
    @Published private(set) var isStandingBy = true
    /// Readers of the virtual camera as the extension reports them; nil when
    /// unknown — not connected, or an extension older than 1.8.
    @Published private(set) var virtualCameraConsumers: Int?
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
    /// `effects.layers` in order, each with its source resolved.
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

    // Written only by `AppModel+Screens.swift` and the engine's state callback.

    /// Per feed slot, the screen feed's state; absent while the slot runs a
    /// camera or nothing.
    @Published var screenFeedStates: [FeedSlot: ScreenSourceFeed.State] = [:]
    /// The last picker failure, for the picker row; cleared on the next attempt.
    @Published var sourcePickerError: String?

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

    let catalog = SourceCatalog()
    let sink = VirtualCameraSink()
    let capture: CaptureEngine
    let effectsStore = EffectSettingsStore()
    private let extensionManager = SystemExtensionManager()
    private let extensionMonitor: ExtensionStatusMonitor
    /// The system's window and application picker; created on first use.
    lazy var sourcePicker = ScreenSourcePicker()

    /// Per-source framing keyed by `SourceID.rawValue` — a camera's bare
    /// unique ID, as 2.3 wrote it; a source is present only once the user
    /// has changed something for it.
    var presets: [String: CameraPreset]
    /// The source the composed preset belongs to; the one source whose layer
    /// the role rules keep disabled.
    var mainSourceID: SourceID?
    /// `FeedTarget.identity` of what each overlay slot was last given, to
    /// avoid reopening it.
    var overlayFeedIdentities: [String?] = Array(repeating: nil, count: OverlayLayer.maximumCount)
    /// The same for the main slot.
    var mainFeedIdentity: String?
    /// What the open picker is for: the role its choice gets, and the picked
    /// source it replaces when the user chose again. Nil when it is closed.
    var pendingPick: (role: RoleChoice?, replacing: SourceID?)?
    /// When each screen feed entered `.starting`, so a start that never
    /// finishes is reported after a moment rather than never.
    var screenFeedStartingSince: [FeedSlot: Date] = [:]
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
    private var standbyTimer: Timer?
    /// How long the output must go unwatched before the sources are released,
    /// so an app that restarts its stream — Zoom does when its settings open —
    /// does not flash the camera light off and on.
    private static let standbyGrace: TimeInterval = 3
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
        screenRecordingAccess = catalog.screenRecordingAccess
        startHidden = defaults.bool(forKey: Self.startHiddenDefaultsKey)
        followsSystemAppearance = defaults.bool(forKey: Self.followsSystemAppearanceDefaultsKey)
        shortcuts = HotKeyManager.bindings.current

        // Compose the first snapshot before anything runs, so the first frame
        // from the restored source already has that source's framing.
        let loadedPresets = effectsStore.loadPresets()
        presets = loadedPresets
        var composed = effectsStore.loadGlobal()
        composed.beRightBack.hasImage = effectsStore.loadBookmark() != nil
        let selectedID = catalog.selected?.id
        let defaultPreset = CameraPreset.initial(legacyMirror: effectsStore.legacyMirrorDefault)
        composed.camera = selectedID.flatMap { loadedPresets[$0.rawValue] } ?? defaultPreset
        if composed.migratedLegacyOverlay {
            composed.migratedLegacyOverlay = false
            if let overlayID = composed.layers.first?.sourceID.rawValue {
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
        // the main source's ID.
        Self.enforceRoles(&composed, mainSourceID: selectedID)
        effects = composed
        isMirrored = composed.camera.isMirrored
        mainSourceID = selectedID

        HotKeyManager.bindings.$current.assign(to: &$shortcuts)
        catalog.$sources.assign(to: &$sources)
        catalog.$selected.assign(to: &$selectedSource)
        catalog.$excludedFromRotation.assign(to: &$excludedFromRotation)
        catalog.$screensInRotation.assign(to: &$screensInRotation)
        catalog.$screenRecordingAccess.assign(to: &$screenRecordingAccess)
        catalog.onSelectionChange = { [weak self] source in self?.mainSourceChanged(to: source) }
        // The main source going away should not land on an overlay's camera
        // while a camera with no role is there to take over.
        catalog.fallbackSkipping = { [weak self] in self?.overlaySkipSet ?? [] }
        // A source coming, going or becoming available may be a layer's; a
        // fresh shareable-content fetch is what lets a display feed start.
        catalog.$sources
            .dropFirst()
            .sink { [weak self] _ in self?.syncSourceFeeds() }
            .store(in: &cancellables)
        catalog.onShareableContentChange = { [weak self] in self?.syncSourceFeeds() }
        capture.onScreenFeedStateChange = { [weak self] slot, state in self?.screenFeedStateChanged(state, at: slot) }

        sink.onStateChange = { [weak self] state in
            self?.sinkState = state
            // The device appearing or vanishing is the strongest hint that
            // sysextd's answer has changed.
            self?.extensionMonitor.refresh()
            self?.updateStandby()
        }
        sink.onConsumerCountChange = { [weak self] count in
            self?.virtualCameraConsumers = count
            self?.updateStandby()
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
        // Before any feed is handed a source, so none opens until something
        // is watching.
        capture.setPaused(true)
        syncSourceFeeds()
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
                self.syncSourceFeeds()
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
        standbyTimer?.invalidate()
        standbyTimer = nil
        capture.stop()
        sink.stop()
        effectsStore.flush()
    }

    /// Re-reads everything that lives outside the process. Coming back from
    /// another app is also the moment a picked window may have appeared, and
    /// the moment a Screen Recording grant made in System Settings shows.
    func refreshEnvironment() {
        let authorization = AVCaptureDevice.authorizationStatus(for: .video)
        if authorization != cameraAuthorization {
            cameraAuthorization = authorization
            if authorization == .authorized {
                catalog.refresh()
                syncSourceFeeds()
            }
        }
        let screenAccess = catalog.screenRecordingAccess
        catalog.refreshScreenRecordingAccess()
        if screenAccess != catalog.screenRecordingAccess {
            syncSourceFeeds()
        }
        catalog.refreshShareableContent()
        hasAccessibilityPermission = GameModeHotKeys.hasAccessibilityPermission
        isOpenAtLoginEnabled = SMAppService.mainApp.status == .enabled
        extensionMonitor.refresh()
    }

    // MARK: Sources

    /// Making a screen main asks for Screen Recording first; the selection
    /// stands either way, and its feed starts when access arrives. Selecting
    /// the main source again restarts its stream if the user had stopped it
    /// from the menu bar. A picked window or app that cannot be found is
    /// refused here, before anything else moves — the hotkeys and menus
    /// reach this too, and a dead position must not resume from Pause or
    /// stop the rotation for a source with no picture.
    func selectSource(_ source: Source) {
        guard source.isAvailable else { return }
        if isSelected(source), restartScreenFeedIfUserStopped(source) { return }
        if source.isScreen { ensureScreenRecordingAccess() }
        prepareForExplicitChoice()
        catalog.select(source)
    }

    /// 1-based, matching the `⌃⌘1` … `⌃⌘9` shortcuts and the menu order.
    func selectSource(at position: Int) {
        guard sources.indices.contains(position - 1) else { return }
        selectSource(sources[position - 1])
    }

    /// An explicit choice should stick, not be overwritten a moment later by
    /// the rotation. Choosing a source while paused means you want that
    /// source, so it also resumes — without bringing a suspended rotation back.
    private func prepareForExplicitChoice() {
        // Cleared first so resuming does not restart the rotation only for it
        // to be stopped again a line later.
        rotationWasRunningBeforePause = false
        if isPaused { setPaused(false) }
        if autoSwitcher.isRunning { autoSwitcher.stop() }
    }

    /// Skips every enabled overlay's source: landing on one would only turn
    /// that overlay off. Screens outside the rotation are skipped too.
    func cycle() {
        catalog.selectNext(skipping: overlaySkipSet)
    }

    func isSelected(_ source: Source) -> Bool {
        source.id == selectedSource?.id
    }

    // MARK: Rotation membership

    func isInRotation(_ source: Source) -> Bool {
        catalog.isInRotation(source)
    }

    /// Ticking a screen into the rotation asks for Screen Recording at that
    /// moment, like giving it a role does: the timer must never be the first
    /// thing to discover the permission is missing. Until it is granted the
    /// catalog keeps the screen out of the rotation and the cycle, so the
    /// tick stands and takes effect when access arrives.
    func setRotation(_ included: Bool, for source: Source) {
        if included, source.isScreen { ensureScreenRecordingAccess() }
        catalog.setRotation(included, for: source)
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
        capture.setPaused(paused || isStandingBy)
    }

    // MARK: Standby

    /// Whether anything would see a frame: the preview on screen, or an app
    /// reading the virtual camera. An extension that does not report its
    /// readers is assumed to have one, which is how every release before this
    /// behaved.
    private var isOutputWatched: Bool {
        if isPreviewActive { return true }
        guard sinkState == .connected else { return false }
        return (virtualCameraConsumers ?? 1) > 0
    }

    /// Takes the sources back the moment something watches, and lets them go
    /// once nothing has for `standbyGrace`. Independent of Pause: either one
    /// keeps the sources released, and leaving standby never undoes a Pause.
    func updateStandby() {
        if isOutputWatched {
            standbyTimer?.invalidate()
            standbyTimer = nil
            setStandingBy(false)
        } else if !isStandingBy, standbyTimer == nil {
            standbyTimer = Timer.scheduledTimer(withTimeInterval: Self.standbyGrace, repeats: false) {
                [weak self] _ in
                guard let self else { return }
                self.standbyTimer = nil
                if !self.isOutputWatched { self.setStandingBy(true) }
            }
        }
    }

    private func setStandingBy(_ standingBy: Bool) {
        guard standingBy != isStandingBy else { return }
        isStandingBy = standingBy
        capture.setPaused(isPaused || standingBy)
    }

    // MARK: Shortcuts

    /// Shared by both shortcut mechanisms so their behaviour cannot diverge.
    private func perform(_ action: ShortcutAction) {
        switch action {
        case .selectCamera(let position):
            selectSource(at: position)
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
                return isPaused ? "Be Right Back — no source in use" : "Be Right Back — sending your card"
            }
            if isPaused { return "Paused — no source in use" }
            if isStandingBy { return "Standing by — no app is using “CamCycle”" }
            return "Feeding “CamCycle” from \(selectedSource?.displayName ?? "no source")"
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
            if isStandingBy { return "Standing by — no app is using it" }
            return "Feeding from \(selectedSource?.displayName ?? "no source")"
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
    /// beyond source names, and nothing the window does not already show.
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
            "Screen Recording: \(screenRecordingDescription)",
            "Main source: \(selectedSource.map(sourceDescription) ?? "none")",
            "Overlays: \(layers.isEmpty ? "none" : layers.map(layerDescription).joined(separator: "; "))",
            "Effects: \(effectsOn.isEmpty ? "none" : effectsOn.joined(separator: ", "))",
            "Standing by: \(isStandingBy)  Readers: \(virtualCameraConsumers.map(String.init) ?? "unknown")",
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

    /// "Desk View" for a camera, "Display 2 (Studio Display) [display]" for a
    /// screen, with `· not found` for a picked source that cannot be found.
    private func sourceDescription(_ source: Source) -> String {
        guard let screen = source.screen else { return source.displayName }
        let named = "\(source.displayName) [\(screen.kindTitle.lowercased())]"
        return source.isAvailable ? named : "\(named) · not found"
    }

    /// One layer for the diagnostics: `1 Desk View · bottom right · 25 %`, or
    /// with a free position `· custom (0.62, 0.31)`, and when disabled
    /// `· off (main source)` — or plain `· off` once the main source has moved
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
            "\(resolved.index + 1) \(resolved.source.map(sourceDescription) ?? "not connected")",
            placement,
            ValueFormat.percent(layer.sizeFraction),
        ]
        if !layer.enabled {
            parts.append(layer.sourceID == mainSourceID ? "off (main source)" : "off")
        }
        return parts.joined(separator: " · ")
    }
}
