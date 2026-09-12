import AppKit
import SwiftUI

/// Captures one key combination from the keyboard.
///
/// Local `NSEvent` monitors rather than a key-view override: they see the
/// keystroke before the menu's key equivalents and before any text field, so
/// pressing `⌘W` while recording records it instead of closing the window.
/// While a session is active the model has suspended the global hot keys and
/// the game-mode tap, so the same keystroke cannot also switch a camera.
final class ShortcutRecordingSession: ObservableObject {

    enum Outcome {
        case combo(KeyCombo)
        /// Escape.
        case cancel
        /// Delete with no modifiers: back to the default.
        case reset
        /// A bare key, or Shift alone; the session stays open.
        case needsModifier
    }

    /// The modifiers held right now, so the chip can show `⌃⌘…` as the user
    /// builds the combination.
    @Published private(set) var liveModifiers: Modifiers = []

    private var monitors: [Any] = []

    var isActive: Bool { !monitors.isEmpty }

    func start(_ handler: @escaping (Outcome) -> Void) {
        guard !isActive else { return }
        liveModifiers = []
        if let flags = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            self?.liveModifiers = Modifiers(nsFlags: event.modifierFlags)
            return event
        }) {
            monitors.append(flags)
        }
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            handler(Self.classify(event))
            // Swallowed: the keystroke was for the recorder, not the window.
            return nil
        }) {
            monitors.append(keys)
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        liveModifiers = []
    }

    deinit { stop() }

    private static func classify(_ event: NSEvent) -> Outcome {
        let modifiers = Modifiers(nsFlags: event.modifierFlags)
        let keyCode = UInt32(event.keyCode)
        if modifiers.isEmpty {
            switch keyCode {
            case 53: return .cancel
            case 51, 117: return .reset
            default: break
            }
        }
        guard modifiers.hasPrimaryModifier else { return .needsModifier }
        return .combo(KeyCombo(keyCode: keyCode, modifiers: modifiers))
    }
}

/// A key-cap chip that records a new shortcut when pressed.
///
/// Click, Space or Return start recording; Escape cancels; Delete restores the
/// default. A combination that fails validation is explained under the chip
/// and nothing is committed, so the previous binding keeps working.
struct ShortcutRecorder: View {

    @ObservedObject var model: AppModel
    let action: ShortcutAction

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @StateObject private var session = ShortcutRecordingSession()
    @State private var message: String?
    @State private var hovering = false

    private var isRecording: Bool { model.recordingShortcut == action }
    private var isUnavailable: Bool { model.unavailableShortcuts.contains(action) }
    private var isDefault: Bool { model.shortcuts.isDefault(action) }

    var body: some View {
        VStack(alignment: .trailing, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.s) {
                if !isDefault, !isRecording {
                    IconButton(
                        symbol: "arrow.counterclockwise", label: "Reset shortcut for \(action.title)",
                        help: "Back to \(model.defaultShortcutLabel(for: action))",
                        size: 22
                    ) {
                        resetToDefault()
                    }
                }
                Button(action: toggleRecording) {
                    Text(chipText)
                        .font(Theme.Typography.kbd)
                        .foregroundStyle(isRecording ? palette.textPrimary : palette.textSecondary)
                        .lineLimit(1)
                        .frame(minWidth: 96)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(chipBackground, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(isRecording ? palette.accent : palette.cardBorder, lineWidth: isRecording ? 1.5 : 1))
                        .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .animation(Theme.motion(reduce: reduceMotion), value: hovering)
                .animation(Theme.motion(reduce: reduceMotion), value: isRecording)
                .help(isRecording ? "Type the new shortcut. Escape cancels, Delete restores the default." : "Click to record a new shortcut")
                .accessibilityLabel("Shortcut for \(action.title)")
                .accessibilityValue(isRecording ? "recording" : model.shortcutSpokenLabel(for: action))
                .accessibilityHint(isRecording ? "Type the new shortcut, or press Escape to cancel" : "Press to record a new shortcut")
            }
            if let message {
                Text(message)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Shortcut problem: \(message)")
            } else if isUnavailable, !isRecording {
                Text("In use by another app")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(palette.warning)
                    .help("Another app registered this combination first, so it cannot reach CamCycle. Record a different one.")
            }
        }
        .onChange(of: model.recordingShortcut) { _, recording in
            // Another recorder took over, or the model ended the session.
            if recording != action, session.isActive {
                session.stop()
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    // MARK: Presentation

    private var chipText: String {
        if isRecording {
            let held = KeyComboFormatter.modifierSymbols(session.liveModifiers)
            return held.isEmpty ? "Type shortcut…" : held + "…"
        }
        return model.shortcutLabel(for: action)
    }

    private var chipBackground: Color {
        if isRecording { return palette.accent.opacity(0.18) }
        return hovering ? palette.hover : palette.control
    }

    // MARK: Recording

    private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        message = nil
        model.beginShortcutRecording(for: action)
        session.start(handle(_:))
    }

    private func stopRecording() {
        session.stop()
        model.endShortcutRecording(for: action)
    }

    private func handle(_ outcome: ShortcutRecordingSession.Outcome) {
        switch outcome {
        case .combo(let combo):
            do {
                try model.rebind(action, to: combo)
                message = nil
                stopRecording()
            } catch let error as ShortcutValidationError {
                message = error.message
            } catch {
                message = error.localizedDescription
            }
        case .cancel:
            stopRecording()
        case .reset:
            stopRecording()
            resetToDefault()
        case .needsModifier:
            message = ShortcutValidationError.needsModifier.message
        }
    }

    private func resetToDefault() {
        do {
            try model.resetShortcut(action)
            message = nil
        } catch let error as ShortcutValidationError {
            message = error.message
        } catch {
            message = error.localizedDescription
        }
    }
}
