import AppKit
import Foundation

/// Screen sources: the picker, Screen Recording, the cursor toggle, removal,
/// and the words a row uses to say why a screen is not on the air.
extension AppModel {

    // MARK: Picker

    /// Window and app sources can be named only on macOS 15.2 and later;
    /// displays are unaffected.
    var supportsWindowSources: Bool {
        ScreenSourcePicker.supportsNamedContent
    }

    /// Opens the system picker; `role` is what the chosen source gets when
    /// the picker returns (nil: listed, no role). The picker needs Screen
    /// Recording — the system would otherwise present an empty one — so the
    /// permission is asked for first and the picker row's note says the rest.
    func presentSourcePicker(role: RoleChoice?) {
        present(pick: (role: role, replacing: nil))
    }

    /// Re-picks the target of an unavailable picked source; the ID, its
    /// layer, its selection and its preset are kept.
    func rechooseSource(_ id: SourceID) {
        guard catalog.screenSource(withID: id)?.isDisplay == false else { return }
        present(pick: (role: nil, replacing: id))
    }

    private func present(pick: (role: RoleChoice?, replacing: SourceID?)) {
        sourcePickerError = nil
        guard supportsWindowSources, ensureScreenRecordingAccess() == .granted else { return }
        pendingPick = pick
        sourcePicker.onOutcome = { [weak self] outcome in self?.handlePickerOutcome(outcome) }
        sourcePicker.present()
    }

    private func handlePickerOutcome(_ outcome: ScreenSourcePicker.Outcome) {
        guard let pick = pendingPick else { return }
        pendingPick = nil
        switch outcome {
        case .cancelled:
            return
        case .failed(let message):
            sourcePickerError = message
        case .picked(let screen, let match):
            let id: SourceID
            if let replacing = pick.replacing {
                catalog.replaceTarget(of: replacing, with: screen, matching: match)
                id = replacing
            } else {
                catalog.add(screen, matching: match)
                id = screen.id
            }
            if let role = pick.role, let source = catalog.source(withID: id) {
                setRole(role, for: source)
            }
            catalog.refreshShareableContent()
        }
    }

    // MARK: Removal and options

    /// Removes a picked source together with its layer, its preset and its
    /// rotation entry; if it was main, the catalog falls back to a camera.
    func removeScreenSource(_ id: SourceID) {
        updateEffects { $0.layers.removeAll { $0.sourceID == id } }
        if presets[id.rawValue] != nil {
            presets[id.rawValue] = nil
            effectsStore.savePresets(presets)
        }
        catalog.remove(screenID: id)
    }

    /// Persists the choice and applies it to whichever slot is running the
    /// source right now; the stream is reconfigured, not restarted.
    func setShowsCursor(_ shows: Bool, for source: Source) {
        guard source.isScreen else { return }
        catalog.setShowsCursor(shows, for: source.id)
        if let slot = feedSlot(for: source) {
            capture.setShowsCursor(shows, at: slot)
        }
    }

    // MARK: Screen Recording

    /// The Extension & Status button: raises the prompt and starts whatever
    /// was waiting if the answer is already yes.
    func requestScreenRecordingAccess() {
        if catalog.requestScreenRecordingAccess() == .granted {
            syncSourceFeeds()
        }
    }

    /// Returns immediately when granted; otherwise asks once and reports the
    /// state as of now. Nothing spins on a refusal: a feed asked to start
    /// without access fails once and waits for the next refresh.
    @discardableResult
    func ensureScreenRecordingAccess() -> ScreenRecordingAccess {
        if catalog.screenRecordingAccess == .granted { return .granted }
        let access = catalog.requestScreenRecordingAccess()
        if access == .granted {
            syncSourceFeeds()
        }
        return access
    }

    /// For the status card and diagnostics.
    var screenRecordingDescription: String {
        let title = screenRecordingAccess.title
        return needsRelaunchForScreenRecording ? "\(title), but a relaunch is needed to finish" : title
    }

    /// macOS applies a fresh Screen Recording grant to a running process
    /// inconsistently: the preflight may say yes while a stream still fails
    /// as declined. A feed that saw that says so here.
    var needsRelaunchForScreenRecording: Bool {
        screenFeedStates.values.contains(.stopped(.needsRelaunch))
    }

    // MARK: Wording

    /// The row copy for a source that is not delivering; nil when there is
    /// nothing to say. "Waiting" is the state between raising the Screen
    /// Recording prompt and its answer; "off" is a refusal.
    func availabilityNote(for source: Source) -> String? {
        guard let screen = source.screen else { return nil }
        if !source.isAvailable {
            switch screen.target {
            case .application: return "App not running — choose again"
            case .window: return "Window not found — choose again"
            case .display: return "Display not connected"
            }
        }
        guard let slot = feedSlot(for: source) else { return nil }
        switch screenRecordingAccess {
        case .notDetermined: return "Waiting for Screen Recording"
        case .denied: return "Screen Recording is off"
        case .granted: break
        }
        if screenFeedStates[slot] == .stopped(.needsRelaunch) {
            return "Relaunch CamCycle to finish turning on Screen Recording"
        }
        return nil
    }

    /// The pill for a screen feed that is not delivering: what the stream
    /// state says, or nil while it runs. A stream refused for permission
    /// after the preflight said yes is a refusal, not a wait — the same
    /// words `availabilityNote` uses once the catalog has caught up.
    func screenFeedDescription(for slot: FeedSlot) -> String? {
        switch screenFeedStates[slot] {
        case .stopped(.needsPermission): return "Screen Recording is off"
        case .stopped(.needsRelaunch): return "Relaunch to finish enabling"
        case .stopped(.contentGone): return "Window closed"
        case .stopped(.userStopped): return "Stopped from the menu bar"
        case .stopped(.failed): return "Not delivering video"
        case .starting: return screenFeedNotDelivering(at: slot) ? "Not delivering video" : nil
        case .stopped(.released), .stopped(.paused), .running, .idle, nil: return nil
        }
    }
}
