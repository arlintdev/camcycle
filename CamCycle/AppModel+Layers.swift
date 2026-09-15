import AVFoundation
import Foundation

/// Source roles and overlay layers: which source is main, which are insets,
/// and everything a layer card or a drag on the preview can change. Every
/// write goes through `updateEffects`, which clamps and enforces the role
/// rules, so no intent here needs to know them.
extension AppModel {

    // MARK: Roles

    func role(of source: Source) -> SourceRole {
        if isSelected(source) { return .main }
        if let index = layerIndex(for: source) {
            return .overlay(index: index, enabled: effects.layers[index].enabled)
        }
        return .none
    }

    /// What the role control shows as chosen. A disabled layer reads as *Off*;
    /// the row's badge and note carry the rest.
    func roleChoice(of source: Source) -> RoleChoice {
        switch role(of: source) {
        case .main: return .main
        case .overlay(_, let enabled): return enabled ? .overlay : .off
        case .none: return .off
        }
    }

    func layerIndex(for source: Source) -> Int? {
        effects.layers.firstIndex { $0.sourceID == source.id }
    }

    /// Why a role option is unavailable for this source; nil when it can be
    /// chosen. Drives the control's `.disabled` and `.help`.
    func roleUnavailableReason(_ choice: RoleChoice, for source: Source) -> String? {
        let isMain = isSelected(source)
        switch choice {
        case .main:
            if isMain { return "Already the main source" }
            return source.isAvailable ? nil : "Choose the window again first"
        case .overlay:
            if isMain { return "Choose another main source first" }
            if !source.isAvailable { return "Choose the window again first" }
            if layerIndex(for: source) == nil, effects.layers.count >= OverlayLayer.maximumCount {
                return overlayLimitReason
            }
            return nil
        case .off:
            return isMain ? "There is always a main source" : nil
        }
    }

    /// Names a parked slot when there is one: a layer disabled by the
    /// main-source conflict still counts, and the row holding it is the main
    /// row, where "turn one off" cannot be followed — so the tooltip says
    /// where the slot is and that *Remove* frees it. Read by the picker row
    /// too, which has no source to ask `roleUnavailableReason` about.
    var overlayLimitReason: String {
        guard let parked = layers.first(where: { !$0.layer.enabled }) else {
            return "Three overlays are the limit. Turn one off first."
        }
        let location = parked.source.map { "on \($0.displayName)'s row" } ?? "and its source is not connected"
        return "Three overlays are the limit — remove one. Overlay \(parked.index + 1) is off \(location)."
    }

    /// *Main* selects the source with explicit-choice semantics; *Overlay*
    /// re-enables the source's layer or appends a new one in the next free
    /// slot, at the first corner no enabled layer already occupies; *Off*
    /// removes the layer. Disabled layers arise only from a main-source
    /// conflict, never from this. A screen asks for Screen Recording first;
    /// the role is assigned regardless and its feed starts when access arrives.
    func setRole(_ choice: RoleChoice, for source: Source) {
        if roleChoice(of: source) == choice, restartScreenFeedIfUserStopped(source) { return }
        guard !isSelected(source) else { return }
        switch choice {
        case .main:
            selectSource(source)
        case .overlay:
            if source.isScreen { ensureScreenRecordingAccess() }
            updateEffects { settings in
                if let index = settings.layers.firstIndex(where: { $0.sourceID == source.id }) {
                    settings.layers[index].enabled = true
                } else if settings.layers.count < OverlayLayer.maximumCount {
                    let taken = Set(settings.layers.compactMap { layer -> Corner? in
                        guard layer.enabled, case .corner(let corner) = layer.placement else { return nil }
                        return corner
                    })
                    let corner = OverlayLayer.defaultCorner(avoiding: taken)
                    settings.layers.append(OverlayLayer(sourceID: source.id, placement: .corner(corner)))
                }
            }
        case .off:
            updateEffects { $0.layers.removeAll { $0.sourceID == source.id } }
        }
    }

    // MARK: Layer settings

    func setLayerPlacement(_ placement: LayerPlacement, at index: Int) {
        updateLayer(at: index) { $0.placement = placement }
    }

    func setLayerSize(_ fraction: Double, at index: Int) {
        updateLayer(at: index) { $0.sizeFraction = fraction }
    }

    func setLayerRotation(_ rotation: Rotation, at index: Int) {
        updateLayer(at: index) { $0.rotation = rotation }
    }

    func setLayerMirror(_ mirrored: Bool, at index: Int) {
        updateLayer(at: index) { $0.isMirrored = mirrored }
    }

    func setLayerCornerRadius(_ radius: Double, at index: Int) {
        updateLayer(at: index) { $0.cornerRadius = radius }
    }

    func setLayerBorder(_ border: OverlayBorder, at index: Int) {
        updateLayer(at: index) { $0.border = border }
    }

    /// List order is z-order, so this is also what "Send backward" and "Bring
    /// forward" do. The engine's slots follow the indices, so the two slots
    /// involved reopen their sources.
    func moveLayer(from source: Int, to destination: Int) {
        guard source != destination, effects.layers.indices.contains(source),
            effects.layers.indices.contains(destination)
        else { return }
        updateEffects { settings in
            let layer = settings.layers.remove(at: source)
            settings.layers.insert(layer, at: destination)
        }
    }

    /// Placement, size, rotation, mirror, radius and border back to their
    /// defaults; the source and `enabled` are kept.
    func resetLayer(at index: Int) {
        updateLayer(at: index) { layer in
            var reset = OverlayLayer(sourceID: layer.sourceID)
            reset.enabled = layer.enabled
            layer = reset
        }
    }

    /// The unavailable row's *Remove*, and what `setRole(.off)` does.
    func removeLayer(at index: Int) {
        guard effects.layers.indices.contains(index) else { return }
        updateEffects { $0.layers.remove(at: index) }
    }

    /// Moves the inset's centre by `(dx, dy)` in normalised units — a corner
    /// becomes a free position first. The clamp in `updateEffects` keeps the
    /// result inside the safe rectangle.
    func nudgeLayer(at index: Int, dx: Double, dy: Double) {
        guard effects.layers.indices.contains(index) else { return }
        let center = layerCenter(at: index)
        setLayerPlacement(.free(x: Double(center.x) + dx, y: Double(center.y) + dy), at: index)
    }

    /// The normalised top-down centre a layer occupies now — the corner's, or
    /// the free value — for the nudge and the drag start.
    func layerCenter(at index: Int) -> CGPoint {
        guard effects.layers.indices.contains(index) else { return CGPoint(x: 0.5, y: 0.5) }
        let layer = effects.layers[index]
        switch layer.placement {
        case .free(let x, let y):
            return CGPoint(x: x, y: y)
        case .corner(let corner):
            return FrameGeometry.normalizedCenter(
                of: corner, sizeFraction: layer.sizeFraction, safeArea: safeAreaRect, output: EffectSettings.outputRect)
        }
    }

    /// The safe rectangle in output pixels — the space every placement is
    /// expressed in, shared with the processor and the preview's hit-testing.
    var safeAreaRect: CGRect {
        effects.framing.safeArea.rect(in: EffectSettings.outputRect)
    }

    /// Only judged while live frames are flowing: a paused pipeline or the Be
    /// Right Back card has nothing to say about an overlay source. A camera
    /// layer is judged by its frame age; a screen layer by its stream state,
    /// since a held frame has no age.
    func layerNotDelivering(at index: Int) -> Bool {
        guard layers.indices.contains(index), layers[index].layer.enabled, let source = layers[index].source,
            source.isAvailable, isPreviewActive, !isPaused, !isBeRightBack, pipelineStats.framesPerSecond > 0
        else { return false }
        if source.isScreen {
            return screenFeedNotDelivering(at: .overlay(index))
        }
        let ages = pipelineStats.overlayFrameAges
        let age = ages.indices.contains(index) ? ages[index] : nil
        return (age ?? .infinity) > 1
    }

    private func updateLayer(at index: Int, _ change: (inout OverlayLayer) -> Void) {
        guard effects.layers.indices.contains(index) else { return }
        updateEffects { change(&$0.layers[index]) }
    }

    // MARK: Rules

    /// Sources that cycling and the rotation must not land on: every enabled
    /// layer's. A disabled layer's source is back in the rotation.
    var overlaySkipSet: Set<SourceID> {
        Set(effects.layers.filter(\.enabled).map(\.sourceID))
    }

    /// The one place the role rules live: a source appears at most once, there
    /// are at most three layers, and the main source's layer is disabled.
    func enforceRoles(_ settings: inout EffectSettings) {
        Self.enforceRoles(&settings, mainSourceID: mainSourceID)
    }

    /// The static form exists for `init`, where `self` is not yet usable.
    static func enforceRoles(_ settings: inout EffectSettings, mainSourceID: SourceID?) {
        var seen: Set<SourceID> = []
        var layers: [OverlayLayer] = []
        for var layer in settings.layers where layers.count < OverlayLayer.maximumCount {
            guard seen.insert(layer.sourceID).inserted else { continue }
            if layer.sourceID == mainSourceID {
                layer.enabled = false
            }
            layers.append(layer)
        }
        settings.layers = layers
    }

    // MARK: Feeds

    /// What the engine should capture for a source right now: a camera once
    /// camera access is granted; a screen once it is available and Screen
    /// Recording is granted — the catalog builds the filter or answers nil.
    /// Nil releases the slot; the next refresh that makes the source usable
    /// hands it back. Because a screen's identity includes its window ID, a
    /// window re-matched after a relaunch, or re-chosen by the user, restarts
    /// its stream without the model knowing why.
    func feedTarget(for source: Source?) -> FeedTarget? {
        guard let source else { return nil }
        switch source.kind {
        case .camera(let device):
            return cameraAccessGranted ? .camera(device) : nil
        case .screen:
            return catalog.screenTarget(for: source.id).map(FeedTarget.screen)
        }
    }

    /// Publishes the layers resolved against the catalog and gives each slot
    /// — the main one and every overlay — the target it should be running:
    /// one only while its layer is enabled and the source is capturable, nil
    /// otherwise so the source is released. Also run when the source list,
    /// the shareable content or a permission changes. Pause is not
    /// consulted: a paused feed keeps its target and stops its capture, so
    /// resuming needs no reconfiguration.
    func syncSourceFeeds() {
        let resolved = effects.layers.enumerated().map { index, layer in
            ResolvedLayer(index: index, layer: layer, source: sources.first { $0.id == layer.sourceID })
        }
        if resolved != layers {
            layers = resolved
        }
        for slot in 0..<OverlayLayer.maximumCount {
            let desired: FeedTarget? =
                slot < resolved.count && resolved[slot].layer.enabled ? feedTarget(for: resolved[slot].source) : nil
            guard desired?.identity != overlayFeedIdentities[slot] || (desired != nil && screenFeedNeedsRetry(at: .overlay(slot)))
            else { continue }
            overlayFeedIdentities[slot] = desired?.identity
            if desired?.isScreen != true {
                clearScreenFeedState(at: .overlay(slot))
            }
            capture.useOverlay(desired, at: slot)
        }
        syncMainFeed()
    }

    /// The main slot's half of `syncSourceFeeds`: hands the engine the
    /// selected source's target when it differs from what the slot has.
    func syncMainFeed() {
        let target = feedTarget(for: catalog.selected)
        guard target?.identity != mainFeedIdentity || (target != nil && screenFeedNeedsRetry(at: .main)) else { return }
        mainFeedIdentity = target?.identity
        if target?.isScreen != true {
            clearScreenFeedState(at: .main)
        }
        capture.use(target)
    }

    // MARK: Screen feed state

    /// The engine's report for one slot, kept with the moment a start began
    /// so `screenFeedNotDelivering` can time it out. A released slot has no
    /// entry, so "absent" keeps meaning "no screen here". A window that
    /// closes under a running stream fires none of the catalog's refresh
    /// triggers — closing a Safari window while staying in Safari is no app
    /// switch — so the re-match is asked for here, which is what lets a
    /// window main fall back to a camera promptly rather than on the next
    /// app switch. Only from `.running`: a target that fails at start would
    /// otherwise refresh, retry and fail once a second.
    func screenFeedStateChanged(_ state: ScreenSourceFeed.State, at slot: FeedSlot) {
        let previous = screenFeedStates[slot]
        screenFeedStates[slot] = state == .stopped(.released) ? nil : state
        screenFeedStartingSince[slot] = state == .starting ? Date() : nil
        if previous == .running, state == .stopped(.contentGone) {
            catalog.refreshShareableContent()
        }
    }

    private func clearScreenFeedState(at slot: FeedSlot) {
        screenFeedStates[slot] = nil
        screenFeedStartingSince[slot] = nil
    }

    /// Stopped for a reason a refresh may have cured — a permission, a window
    /// that came back, a failure — so the next sync hands the target over
    /// again. That is the whole retry policy: bounded by the refresh
    /// triggers, never a timer. A stream the user stopped from the menu bar
    /// is not among them.
    private func screenFeedNeedsRetry(at slot: FeedSlot) -> Bool {
        switch screenFeedStates[slot] {
        case .stopped(.needsPermission), .stopped(.needsRelaunch), .stopped(.contentGone), .stopped(.failed):
            return true
        case .stopped(.released), .stopped(.paused), .stopped(.userStopped), .starting, .running, .idle, nil:
            return false
        }
    }

    /// Choosing a screen's current role again — or selecting the main source
    /// again — is how a stream the user stopped from the menu bar comes back.
    /// True when that is what happened.
    @discardableResult
    func restartScreenFeedIfUserStopped(_ source: Source) -> Bool {
        guard source.isScreen, let slot = feedSlot(for: source), screenFeedStates[slot] == .stopped(.userStopped),
            let target = feedTarget(for: source)
        else { return false }
        switch slot {
        case .main: capture.use(target)
        case .overlay(let index): capture.useOverlay(target, at: index)
        }
        return true
    }

    /// The slot a source's feed runs in, if it holds a role that is drawing.
    func feedSlot(for source: Source) -> FeedSlot? {
        switch role(of: source) {
        case .main: return .main
        case .overlay(let index, let enabled): return enabled ? .overlay(index) : nil
        case .none: return nil
        }
    }

    /// A start that has taken longer than this is reported rather than waited on.
    private static let startingPatience: TimeInterval = 2

    /// A stopped stream for any reason but ours, or a start that is taking
    /// too long.
    func screenFeedNotDelivering(at slot: FeedSlot) -> Bool {
        switch screenFeedStates[slot] {
        case .stopped(.released), .stopped(.paused), .running, .idle, nil:
            return false
        case .stopped:
            return true
        case .starting:
            guard let since = screenFeedStartingSince[slot] else { return false }
            return Date().timeIntervalSince(since) > Self.startingPatience
        }
    }
}
