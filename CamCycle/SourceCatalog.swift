import AVFoundation
import AppKit
import Combine
import Foundation
import ScreenCaptureKit
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "sources")

/// A picked source's live counterpart in the shareable content, when it has one.
enum ScreenMatch {
    case window(SCWindow)
    case application(SCRunningApplication)
}

/// Everything that can be a source, and which one is main.
///
/// One ordered list of three runs: the physical cameras (the CamCycle virtual
/// camera filtered out — feeding it back into itself would be an infinite
/// loop), one automatic source per connected display, and the windows and
/// applications the user has picked. One selection, one rotation membership
/// question, one 1-based position for `⌃⌘n`, for all of them alike. Main
/// thread only.
final class SourceCatalog: ObservableObject {

    @Published private(set) var sources: [Source] = []

    /// Names to show for devices whose `localizedName` collides with another's
    /// — two iPhones both called "Austin's iPhone Camera", say. The model
    /// identifier is appended because it is the one stable, honest way to tell
    /// them apart. Rebuilt on every refresh; read from the main thread.
    private(set) static var displayNames: [String: String] = [:]
    @Published private(set) var selected: Source?
    /// Cameras the user has taken out of the rotation. Stored as exclusions
    /// so a newly plugged-in camera joins the rotation by default.
    @Published private(set) var excludedFromRotation: Set<String> = []
    /// Screens the user has admitted to the rotation. An inclusion list,
    /// because a timer must never put a desktop on the air that nobody ticked.
    @Published private(set) var screensInRotation: Set<String> = []
    @Published private(set) var screenRecordingAccess: ScreenRecordingAccess

    /// Remembers the last choice across launches. The name predates screens;
    /// the value is a `SourceID` raw value, which for a camera is what 2.3 wrote.
    private static let selectionDefaultsKey = "SelectedCameraUniqueID"
    private static let excludedDefaultsKey = "ExcludedFromRotation"

    /// Shareable-content fetches closer together than this are merged into one.
    private static let shareableCoalescingInterval: TimeInterval = 1

    private let discoverySession: AVCaptureDevice.DiscoverySession
    private let store: ScreenSourceStore
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    var onSelectionChange: ((Source?) -> Void)?
    /// Fired after each successful shareable-content fetch, whether or not
    /// the list changed: a display filter can be built only once the fetch
    /// has run, so the model re-syncs its feeds here.
    var onShareableContentChange: (() -> Void)?
    /// Sources a disconnect fallback passes over when it can — the enabled
    /// overlays', supplied by the model the way `selectNext(skipping:)` gets
    /// them — so losing the main source does not turn an overlay off while a
    /// camera with no role is available.
    var fallbackSkipping: (() -> Set<SourceID>)?

    // MARK: Screen state

    /// One per connected display, in `NSScreen.screens` order.
    private struct DisplayInfo {
        let uuid: String
        let displayID: CGDirectDisplayID
        let scale: CGFloat
        let name: String
    }

    private var displays: [DisplayInfo] = []
    /// Display records that differ from the default (cursor hidden), by ID.
    private var displayRecords: [SourceID: ScreenSource] = [:]
    /// The user's windows and applications, in the order they were added.
    private var picked: [ScreenSource] = []
    private var matches: [SourceID: ScreenMatch] = [:]
    private var shareable: SCShareableContent?
    private var shareableFetchInFlight = false
    /// Set once the first shareable-content fetch has answered, with content or
    /// with an error; the pending grace for a restored picked source ends here.
    private var firstFetchAnswered = false
    private var lastShareableFetch: Date?
    private var pendingShareableFetch: DispatchWorkItem?
    private var loggedShareableFailure = false

    init(store: ScreenSourceStore = ScreenSourceStore()) {
        self.store = store
        var deviceTypes: [AVCaptureDevice.DeviceType] = [
            .builtInWideAngleCamera,
            .external,
            .continuityCamera,
        ]
        if #available(macOS 13.0, *) {
            deviceTypes.append(.deskViewCamera)
        }
        discoverySession = AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes, mediaType: .video, position: .unspecified)
        screenRecordingAccess = ScreenRecordingAccess.current(requested: store.screenRecordingRequested)

        let center = NotificationCenter.default
        for name in [
            AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification,
            NSApplication.didChangeScreenParametersNotification,
        ] {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.refresh()
                })
        }
        // ScreenCaptureKit has no "content changed" notification; apps coming,
        // going and coming forward are the moments a picked window appears.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
        ] {
            workspaceObservers.append(
                workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.refreshShareableContent()
                })
        }

        excludedFromRotation = Set(UserDefaults.standard.stringArray(forKey: Self.excludedDefaultsKey) ?? [])
        screensInRotation = store.screensInRotation
        for record in store.load() {
            if record.isDisplay {
                displayRecords[record.id] = record
            } else {
                picked.append(record)
            }
        }

        // Read before the first refresh: its fallback selects a camera and
        // writes that under the same key, which would overwrite the choice
        // being restored.
        let savedSelection = UserDefaults.standard.string(forKey: Self.selectionDefaultsKey)
        refresh()
        restoreSelection(savedSelection)
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    // MARK: Enumeration

    /// Rebuilds the list from what is connected now; publishes only on a
    /// change. Also re-reads Screen Recording access and, when it is granted,
    /// re-matches the picked sources against the shareable content.
    func refresh() {
        refreshScreenRecordingAccess()
        let discovered = discoverySession.devices.filter { device in
            device.localizedName != CamCycleConstants.deviceLocalizedName
                && device.uniqueID != CamCycleConstants.deviceUID
        }
        var counts: [String: Int] = [:]
        for device in discovered { counts[device.localizedName, default: 0] += 1 }
        Self.displayNames = Dictionary(uniqueKeysWithValues: discovered.map { device in
            let name = counts[device.localizedName, default: 0] > 1
                ? "\(device.localizedName) (\(device.modelID))"
                : device.localizedName
            return (device.uniqueID, name)
        })
        displays = Self.connectedDisplays()
        rebuildSources(cameras: discovered)
        refreshShareableContent()
    }

    /// The three runs in their fixed order, then the 2.3 fallback rule: a
    /// selection that is gone or unavailable hands the main role to a camera
    /// — never to a screen, which can be main only by an explicit choice.
    /// The rule runs whether or not the list changed, because a picked
    /// selection's standing can change without it: the first content fetch
    /// that fails to find it leaves the list as it was.
    private func rebuildSources(cameras: [AVCaptureDevice]? = nil) {
        let cameraSources = (cameras ?? self.cameras).map(Source.init)
        let displaySources = displays.map { display -> Source in
            let id = SourceID.display(uuid: display.uuid)
            var record = displayRecords[id] ?? ScreenSource(display: display.uuid, name: display.name)
            record.name = display.name
            return Source(record, isAvailable: true)
        }
        let pickedSources = picked.map { Source($0, isAvailable: matches[$0.id] != nil) }
        let rebuilt = cameraSources + displaySources + pickedSources
        if rebuilt != sources {
            sources = rebuilt
            if let current = selected, let refreshed = rebuilt.first(where: { $0.id == current.id }),
                refreshed != current
            {
                // The same source, renamed or re-matched: not a selection change.
                selected = refreshed
            }
        }
        if selected == nil || !sources.contains(where: { $0.id == selected?.id && ($0.isAvailable || isPending($0)) }) {
            select(fallbackSource)
        }
    }

    /// A picked source whose availability is not known yet — no shareable
    /// content has been fetched — as opposed to one that was looked for and
    /// not found. Pending, not gone: a restored window main keeps its role
    /// until the first fetch either confirms it or hands main to a camera.
    /// Only while a fetch is coming, which needs Screen Recording: without
    /// it nothing would ever answer, and main would sit on a blank window
    /// for good instead of falling to a camera as before.
    private func isPending(_ source: Source) -> Bool {
        source.screen?.isDisplay == false && !firstFetchAnswered && screenRecordingAccess == .granted
    }

    /// Ends the pending grace once a fetch has answered. A restored picked
    /// main that was not found — or could not be looked for because the fetch
    /// failed — hands main to a camera rather than holding the slot with no
    /// picture. A main that was found, or any camera or display, is untouched.
    private func resolveSelectionAwaitingContent() {
        firstFetchAnswered = true
        guard let current = selected, current.screen?.isDisplay == false, !current.isAvailable else { return }
        select(fallbackSource)
    }

    /// Whether a timer or a cycle may land on the source: a camera always;
    /// a screen only with Screen Recording granted, since landing on one
    /// without it would release the main slot and blank the output for the
    /// whole interval with no prompt to explain it.
    private func canCapture(_ source: Source) -> Bool {
        !source.isScreen || screenRecordingAccess == .granted
    }

    /// The first camera without a role; an overlay's camera only when nothing
    /// else is connected, because a main picture matters more than an inset.
    private var fallbackSource: Source? {
        let skipping = fallbackSkipping?() ?? []
        let cameras = sources.filter { !$0.isScreen }
        return cameras.first { !skipping.contains($0.id) } ?? cameras.first
    }

    /// One per `NSScreen`, main display first as AppKit lists it. A display
    /// that vanishes between enumeration and the UUID call is skipped this
    /// time and picked up on the next refresh.
    private static func connectedDisplays() -> [DisplayInfo] {
        var result: [DisplayInfo] = []
        for (offset, screen) in NSScreen.screens.enumerated() {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                continue
            }
            let displayID = CGDirectDisplayID(number.uint32Value)
            guard let uuidRef = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { continue }
            let uuid = CFUUIDCreateString(nil, uuidRef) as String
            let position = offset + 1
            let name = CGDisplayIsBuiltin(displayID) != 0
                ? "Display \(position)"
                : "Display \(position) (\(screen.localizedName))"
            result.append(DisplayInfo(uuid: uuid, displayID: displayID, scale: screen.backingScaleFactor, name: name))
        }
        return result
    }

    /// The camera subset, for the places that still want devices.
    var cameras: [AVCaptureDevice] {
        sources.compactMap(\.device)
    }

    func source(withID id: SourceID) -> Source? {
        sources.first { $0.id == id }
    }

    /// The record behind a screen source: a picked one, or a display's,
    /// connected or not.
    func screenSource(withID id: SourceID) -> ScreenSource? {
        if let listed = source(withID: id)?.screen { return listed }
        if let record = displayRecords[id] { return record }
        return picked.first { $0.id == id }
    }

    // MARK: Screen Recording

    /// Re-reads the permission; when it has just been granted, the shareable
    /// content is fetched so waiting feeds can start.
    func refreshScreenRecordingAccess() {
        let access = ScreenRecordingAccess.current(requested: store.screenRecordingRequested)
        guard access != screenRecordingAccess else { return }
        screenRecordingAccess = access
        if access == .granted {
            refreshShareableContent()
        }
    }

    /// Raises the system prompt (the first time) and returns the state as of
    /// now; the store remembers the request so a refusal reads as denied.
    /// The call returns before the prompt is answered, so a first request
    /// comes back "no" while the dialog is still on screen: that is left as
    /// not determined — "waiting", not "denied" — and the answer is read on
    /// the next refresh, which `didBecomeActive` runs when the dialog closes.
    @discardableResult
    func requestScreenRecordingAccess() -> ScreenRecordingAccess {
        let firstRequest = screenRecordingAccess == .notDetermined
        store.markScreenRecordingRequested()
        var access = ScreenRecordingAccess.request()
        if access == .denied, firstRequest {
            access = .notDetermined
        }
        if access != screenRecordingAccess {
            screenRecordingAccess = access
        }
        if access == .granted {
            refreshShareableContent()
        }
        return access
    }

    // MARK: Shareable content

    /// Re-matches the picked sources against what can be shared right now.
    /// Made only with access granted — the first call otherwise raises the
    /// system prompt from a background refresh — and coalesced, because the
    /// triggers (app launches, activations, display changes, our own refresh)
    /// arrive in bursts.
    func refreshShareableContent() {
        guard screenRecordingAccess == .granted else { return }
        let now = Date()
        let tooSoon = lastShareableFetch.map { now.timeIntervalSince($0) < Self.shareableCoalescingInterval } ?? false
        if shareableFetchInFlight || tooSoon {
            guard pendingShareableFetch == nil else { return }
            let item = DispatchWorkItem { [weak self] in
                self?.pendingShareableFetch = nil
                self?.refreshShareableContent()
            }
            pendingShareableFetch = item
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.shareableCoalescingInterval, execute: item)
            return
        }
        shareableFetchInFlight = true
        lastShareableFetch = now
        Task { @MainActor in
            defer { self.shareableFetchInFlight = false }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                self.apply(content)
            } catch {
                if (error as? SCStreamError)?.code == .userDeclined {
                    self.screenRecordingAccess = .denied
                }
                // Availability is left as it was; one line, not one per burst.
                if !self.loggedShareableFailure {
                    self.loggedShareableFailure = true
                    log.info("shareable content unavailable: \(error.localizedDescription, privacy: .public)")
                }
                self.resolveSelectionAwaitingContent()
            }
        }
    }

    private func apply(_ content: SCShareableContent) {
        shareable = content
        loggedShareableFailure = false
        var newMatches: [SourceID: ScreenMatch] = [:]
        var recordsChanged = false
        for index in picked.indices {
            let record = picked[index]
            switch record.target {
            case .window(let bundleIdentifier, let title, let windowID):
                guard
                    let window = Self.match(
                        windows: content.windows, bundleIdentifier: bundleIdentifier, title: title, windowID: windowID)
                else { continue }
                newMatches[record.id] = .window(window)
                if window.windowID != windowID {
                    picked[index].target = .window(
                        bundleIdentifier: bundleIdentifier, title: title, windowID: window.windowID)
                    recordsChanged = true
                }
            case .application(let bundleIdentifier):
                if let application = content.applications.first(where: { $0.bundleIdentifier == bundleIdentifier }) {
                    newMatches[record.id] = .application(application)
                }
            case .display:
                continue
            }
        }
        matches = newMatches
        if recordsChanged { persistRecords() }
        rebuildSources()
        resolveSelectionAwaitingContent()
        onShareableContentChange?()
    }

    /// The window last seen by ID; failing that, the same app's window with
    /// the same title; failing that, the app's only window — a browser whose
    /// tab title changed is still the window the user meant.
    private static func match(
        windows: [SCWindow], bundleIdentifier: String, title: String, windowID: CGWindowID?
    ) -> SCWindow? {
        let ofApp = windows.filter { $0.owningApplication?.bundleIdentifier == bundleIdentifier }
        if let windowID, let byID = ofApp.first(where: { $0.windowID == windowID }) {
            return byID
        }
        let candidates = ofApp.filter { $0.isOnScreen && $0.windowLayer == 0 }
        if let byTitle = candidates.first(where: { ($0.title ?? "") == title }) {
            return byTitle
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    // MARK: Picked sources and per-source options

    /// Appends a picked source. `match` is what the picker handed over, so
    /// the source is available — and its filter buildable — before the next
    /// content fetch confirms it.
    func add(_ screen: ScreenSource, matching match: ScreenMatch?) {
        guard !screen.isDisplay, !picked.contains(where: { $0.id == screen.id }) else { return }
        picked.append(screen)
        matches[screen.id] = match
        persistRecords()
        rebuildSources()
    }

    /// "Choose again…": the source keeps its ID — and with it its layer,
    /// selection and preset — and takes the new target, name and match.
    func replaceTarget(of id: SourceID, with screen: ScreenSource, matching match: ScreenMatch?) {
        guard let index = picked.firstIndex(where: { $0.id == id }) else { return }
        picked[index].target = screen.target
        picked[index].name = screen.name
        matches[id] = match
        persistRecords()
        rebuildSources()
    }

    /// Picked sources only; a display cannot be removed. Its rotation entry
    /// goes with it, and the fallback rule hands a main role to a camera.
    func remove(screenID id: SourceID) {
        guard let index = picked.firstIndex(where: { $0.id == id }) else { return }
        picked.remove(at: index)
        matches[id] = nil
        if screensInRotation.remove(id.rawValue) != nil {
            store.saveScreensInRotation(screensInRotation)
        }
        persistRecords()
        rebuildSources()
    }

    func setShowsCursor(_ shows: Bool, for id: SourceID) {
        if let index = picked.firstIndex(where: { $0.id == id }) {
            guard picked[index].showsCursor != shows else { return }
            picked[index].showsCursor = shows
        } else if case .display(let uuid) = id.kind {
            var record = displayRecords[id]
                ?? ScreenSource(display: uuid, name: displays.first { $0.uuid == uuid }?.name ?? "Display")
            guard record.showsCursor != shows else { return }
            record.showsCursor = shows
            displayRecords[id] = record
        } else {
            return
        }
        persistRecords()
        rebuildSources()
    }

    private func persistRecords() {
        store.save(picked + displayRecords.values)
    }

    // MARK: What a feed needs

    /// The filter and sizing for a screen source, or nil while it cannot be
    /// captured: unavailable, disconnected, or the shareable content not yet
    /// fetched. CamCycle's own windows are left out of a display capture,
    /// because the preview showing the preview is a feedback loop.
    func screenTarget(for id: SourceID) -> ScreenTarget? {
        guard screenRecordingAccess == .granted, let shareable, let record = screenSource(withID: id) else { return nil }
        switch record.target {
        case .display(let uuid):
            guard let info = displays.first(where: { $0.uuid == uuid }),
                let display = shareable.displays.first(where: { $0.displayID == info.displayID })
            else { return nil }
            let own = shareable.applications.filter { $0.bundleIdentifier == CamCycleConstants.appBundleIdentifier }
            let pixelSize = CGSize(width: CGFloat(display.width) * info.scale, height: CGFloat(display.height) * info.scale)
            return ScreenTarget(
                sourceID: id,
                filter: SCContentFilter(display: display, excludingApplications: own, exceptingWindows: []),
                pixelSize: pixelSize, windowID: nil, isWindow: false, showsCursor: record.showsCursor,
                identity: Self.displayIdentity(id, displayID: info.displayID, pixelSize: pixelSize))
        case .window:
            guard case .window(let window)? = matches[id] else { return nil }
            let scale = NSScreen.backingScale(atWindowServerPoint: CGPoint(x: window.frame.midX, y: window.frame.midY))
            return ScreenTarget(
                sourceID: id,
                filter: SCContentFilter(desktopIndependentWindow: window),
                pixelSize: CGSize(width: window.frame.width * scale, height: window.frame.height * scale),
                windowID: window.windowID, isWindow: true, showsCursor: record.showsCursor,
                identity: "\(id.rawValue)#\(window.windowID)")
        case .application(let bundleIdentifier):
            guard case .application(let application)? = matches[id],
                let display = displayHolding(applicationWithBundleIdentifier: bundleIdentifier, in: shareable)
            else { return nil }
            let scale = displays.first { $0.displayID == display.displayID }?.scale ?? 1
            let pixelSize = CGSize(width: CGFloat(display.width) * scale, height: CGFloat(display.height) * scale)
            return ScreenTarget(
                sourceID: id,
                filter: SCContentFilter(display: display, including: [application], exceptingWindows: []),
                pixelSize: pixelSize, windowID: nil, isWindow: false, showsCursor: record.showsCursor,
                identity: Self.displayIdentity(id, displayID: display.displayID, pixelSize: pixelSize))
        }
    }

    /// A display-backed stream is sized from the display, so a resolution or
    /// scale change is a new identity and restarts it; a window's resizes are
    /// followed live by the feed instead.
    private static func displayIdentity(_ id: SourceID, displayID: CGDirectDisplayID, pixelSize: CGSize) -> String {
        "\(id.rawValue)#\(displayID)@\(Int(pixelSize.width))x\(Int(pixelSize.height))"
    }

    /// Application capture is per display; the app is where its frontmost
    /// window is, and on the main display when it has none showing.
    private func displayHolding(applicationWithBundleIdentifier bundleIdentifier: String, in content: SCShareableContent)
        -> SCDisplay?
    {
        let front = content.windows.first {
            $0.owningApplication?.bundleIdentifier == bundleIdentifier && $0.isOnScreen && $0.windowLayer == 0
        }
        if let front,
            let holding = content.displays.first(where: {
                $0.frame.contains(CGPoint(x: front.frame.midX, y: front.frame.midY))
            })
        {
            return holding
        }
        return content.displays.first { $0.displayID == CGMainDisplayID() } ?? content.displays.first
    }

    /// The source's own size in pixels — what the planner sizes a main stream
    /// from — so pan travel is computed against the frame the feed delivers.
    func screenPixelSize(for id: SourceID) -> CGSize? {
        guard let record = screenSource(withID: id) else { return nil }
        switch record.target {
        case .display(let uuid):
            guard let info = displays.first(where: { $0.uuid == uuid }) else { return nil }
            let bounds = CGDisplayBounds(info.displayID)
            return CGSize(width: bounds.width * info.scale, height: bounds.height * info.scale)
        case .window:
            guard case .window(let window)? = matches[id] else { return nil }
            let scale = NSScreen.backingScale(atWindowServerPoint: CGPoint(x: window.frame.midX, y: window.frame.midY))
            return CGSize(width: window.frame.width * scale, height: window.frame.height * scale)
        case .application(let bundleIdentifier):
            guard let shareable,
                let display = displayHolding(applicationWithBundleIdentifier: bundleIdentifier, in: shareable)
            else { return nil }
            let scale = displays.first { $0.displayID == display.displayID }?.scale ?? 1
            return CGSize(width: CGFloat(display.width) * scale, height: CGFloat(display.height) * scale)
        }
    }

    // MARK: Selection

    func select(_ source: Source?) {
        guard selected?.id != source?.id else { return }
        selected = source
        UserDefaults.standard.set(source?.id.rawValue, forKey: Self.selectionDefaultsKey)
        onSelectionChange?(source)
    }

    /// Cycles to the next source, leaving out `skipping` — the overlay
    /// sources, which landing on would only swap the two — every screen the
    /// user has not admitted to the rotation, and any screen that cannot be
    /// captured yet.
    func selectNext(skipping: Set<SourceID> = []) {
        advance(through: sources.filter { canCapture($0) && (!$0.isScreen || isInRotation($0)) }, skipping: skipping)
    }

    // MARK: Auto-switch rotation

    /// The sources auto-switch moves between: the ticked ones that can be
    /// captured right now. Falls back to every camera — not every source —
    /// if that leaves nothing, so the rotation can never strand itself and
    /// never lands on a screen by default.
    var rotationSources: [Source] {
        let included = sources.filter { isInRotation($0) && canCapture($0) }
        return included.isEmpty ? sources.filter { !$0.isScreen } : included
    }

    func isInRotation(_ source: Source) -> Bool {
        source.isScreen
            ? screensInRotation.contains(source.id.rawValue)
            : !excludedFromRotation.contains(source.id.rawValue)
    }

    func setRotation(_ included: Bool, for source: Source) {
        if source.isScreen {
            if included {
                screensInRotation.insert(source.id.rawValue)
            } else {
                screensInRotation.remove(source.id.rawValue)
            }
            store.saveScreensInRotation(screensInRotation)
        } else {
            if included {
                excludedFromRotation.remove(source.id.rawValue)
            } else {
                excludedFromRotation.insert(source.id.rawValue)
            }
            UserDefaults.standard.set(Array(excludedFromRotation), forKey: Self.excludedDefaultsKey)
        }
    }

    func selectNextInRotation(skipping: Set<SourceID> = []) {
        advance(through: rotationSources, skipping: skipping)
    }

    private func advance(through candidates: [Source], skipping: Set<SourceID>) {
        let list = candidates.filter { $0.isAvailable && !skipping.contains($0.id) }
        guard !list.isEmpty else { return }
        guard let selected, let current = list.firstIndex(where: { $0.id == selected.id }) else {
            select(list[0])
            return
        }
        select(list[(current + 1) % list.count])
    }

    /// The last choice, when it is listed and either available or a picked
    /// source still waiting for its first match — a window main survives a
    /// relaunch only because the wait is honoured here.
    private func restoreSelection(_ savedID: String?) {
        guard let savedID, let saved = sources.first(where: { $0.id.rawValue == savedID }),
            saved.isAvailable || isPending(saved)
        else { return }
        select(saved)
    }
}

extension AVCaptureDevice {
    /// `localizedName`, made unique among the currently attached cameras.
    var displayName: String {
        SourceCatalog.displayNames[uniqueID] ?? localizedName
    }
}

extension NSScreen {
    /// The backing scale of the screen holding a point given in the window
    /// server's coordinates — origin at the top-left of the primary display,
    /// as `SCWindow.frame` and `CGWindowListCopyWindowInfo` report — rather
    /// than AppKit's bottom-left. The main screen's scale stands in for a
    /// point on no screen.
    static func backingScale(atWindowServerPoint point: CGPoint) -> CGFloat {
        let primaryHeight = screens.first?.frame.height ?? 0
        let flipped = CGPoint(x: point.x, y: primaryHeight - point.y)
        return screens.first { $0.frame.contains(flipped) }?.backingScaleFactor ?? main?.backingScaleFactor ?? 1
    }
}
