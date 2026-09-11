import AVFoundation
import SwiftUI

/// Everything the menu offers, laid out where it can be read at leisure.
///
/// Reads and writes `AppModel` only, so it can never disagree with the menu.
struct SettingsView: View {

    @ObservedObject var model: AppModel
    @State private var showingAccessibilityAlert = false

    var body: some View {
        Form {
            statusSection
            camerasSection
            autoSwitchSection
            sharingSection
            shortcutsSection
            generalSection
        }
        .formStyle(.grouped)
        .alert(Dialogs.accessibilityTitle, isPresented: $showingAccessibilityAlert) {
            Button("Open Accessibility Settings") { SystemSettingsPane.openAccessibility() }
            Button("OK", role: .cancel) {}
        } message: {
            Text(Dialogs.accessibilityExplanation)
        }
    }

    // MARK: Status

    private var statusSection: some View {
        Section("Status") {
            LabeledContent("Camera extension", value: model.extensionDescription)
            if let failure = model.extensionRequestFailureDescription {
                Text(failure)
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Virtual camera", value: model.feedDescription)

            HStack {
                Button(model.extensionAction.title) { model.installExtension() }
                    .disabled(model.isExtensionBusy)
                Button("Remove…", role: .destructive) {
                    if Dialogs.confirmRemovingExtension() { model.removeExtension() }
                }
                .disabled(!model.canRemoveExtension)
                Spacer()
                Button("Open Camera Extensions Settings…") {
                    SystemSettingsPane.openCameraExtensions()
                }
            }

            LabeledContent("Camera access") {
                HStack {
                    Text(model.cameraAccessDescription)
                    if !model.cameraAccessGranted {
                        Button("Open Privacy Settings…") { SystemSettingsPane.openCameraPrivacy() }
                    }
                }
            }
        }
    }

    // MARK: Cameras

    private var camerasSection: some View {
        Section {
            if model.cameras.isEmpty {
                Text("No cameras found")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(model.cameras.enumerated()), id: \.element.uniqueID) { offset, device in
                    cameraRow(device, position: offset + 1)
                }
            }
        } header: {
            Text("Cameras")
        } footer: {
            Text(
                "Choose which camera feeds “CamCycle”. Cameras taken out of the rotation are skipped by Auto-Switch; a camera you plug in later joins it on its own."
            )
        }
    }

    private func cameraRow(_ device: AVCaptureDevice, position: Int) -> some View {
        HStack {
            Button {
                model.selectCamera(device)
            } label: {
                Label {
                    Text(device.localizedName)
                } icon: {
                    Image(systemName: model.isSelected(device) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(model.isSelected(device) ? Color.accentColor : Color.secondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(model.isSelected(device) ? .isSelected : [])

            Spacer()

            Toggle("In rotation", isOn: rotationBinding(for: device))
                .toggleStyle(.checkbox)

            Text(model.shortcutLabel(forCameraAt: position) ?? "")
                .monospaced()
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }

    // MARK: Auto-switch

    private var autoSwitchSection: some View {
        Section {
            Toggle("Auto-Switch", isOn: autoSwitchBinding)
            Picker("Interval", selection: intervalBinding) {
                ForEach(AutoSwitcher.intervals, id: \.self) { interval in
                    Text(AutoSwitcher.label(for: interval)).tag(interval)
                }
            }
        } header: {
            Text("Auto-Switch")
        } footer: {
            Text(
                "Rotates through the cameras in the rotation on a timer. Pressing \(HotKeyManager.autoSwitchShortcutLabel) starts or stops it; choosing a camera by shortcut stops it."
            )
        }
    }

    // MARK: Sharing

    private var sharingSection: some View {
        Section {
            Toggle(isOn: pauseBinding) {
                shortcutLabel("Pause Sharing", HotKeyManager.pauseShortcutLabel)
            }
            Toggle("Mirror Image", isOn: mirrorBinding)
        } header: {
            Text("Sharing")
        } footer: {
            Text(
                "Pausing releases every camera, so the indicator light goes out and other apps can use them. The virtual camera stays available and shows a placeholder card."
            )
        }
    }

    // MARK: Shortcuts

    private static let shortcutRows: [(action: String, keys: String)] = [
        ("Switch to camera 1 – 9", "\(HotKeyManager.selectShortcutLabel(1)) … \(HotKeyManager.selectShortcutLabel(9))"),
        ("Cycle to the next camera", HotKeyManager.cycleShortcutLabel),
        ("Start or stop Auto-Switch", HotKeyManager.autoSwitchShortcutLabel),
        ("Pause or resume sharing", HotKeyManager.pauseShortcutLabel),
        ("CamCycle Settings", "⌘,"),
    ]

    private var shortcutsSection: some View {
        Section {
            ForEach(Self.shortcutRows, id: \.action) { row in
                LabeledContent(row.action) {
                    Text(row.keys).monospaced()
                }
            }

            Toggle("Shortcuts work in games", isOn: gameModeBinding)

            if model.isGameModeEnabled == false, !model.hasAccessibilityPermission {
                HStack {
                    Text("Needs Accessibility access")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Accessibility Settings…") { SystemSettingsPane.openAccessibility() }
                }
            }
        } header: {
            Text("Shortcuts")
        } footer: {
            Text(
                "Full-screen games capture the keyboard, so macOS never delivers the shortcuts to CamCycle. With this on, CamCycle watches for them itself using an event tap, which needs Accessibility access — a broad grant that lets an app see every keystroke. CamCycle acts only on its own combinations and passes everything else through, but the grant does not know that. Setting the game to borderless window mode makes the shortcuts work with no permission at all."
            )
        }
    }

    // MARK: General

    private var generalSection: some View {
        Section("General") {
            Toggle("Open at Login", isOn: openAtLoginBinding)
        }
    }

    // MARK: Pieces

    private func shortcutLabel(_ title: String, _ keys: String) -> some View {
        HStack {
            Text(title)
            Text(keys)
                .monospaced()
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Bindings

    private func rotationBinding(for device: AVCaptureDevice) -> Binding<Bool> {
        Binding(
            get: { model.isInRotation(device) },
            set: { model.setRotation($0, for: device) })
    }

    private var autoSwitchBinding: Binding<Bool> {
        Binding(
            get: { model.isAutoSwitching },
            set: { model.setAutoSwitch(enabled: $0) })
    }

    private var intervalBinding: Binding<TimeInterval> {
        Binding(
            get: { model.autoSwitchInterval },
            set: { model.setAutoSwitchInterval($0) })
    }

    private var pauseBinding: Binding<Bool> {
        Binding(
            get: { model.isPaused },
            set: { model.setPaused($0) })
    }

    private var mirrorBinding: Binding<Bool> {
        Binding(
            get: { model.isMirrored },
            set: { model.setMirror($0) })
    }

    /// Same flow as the menu: the system prompt first, then the explanation,
    /// and the switch stays off until permission exists.
    private var gameModeBinding: Binding<Bool> {
        Binding(
            get: { model.isGameModeEnabled },
            set: { enabled in
                if model.setGameMode(enabled) == .needsAccessibilityPermission {
                    showingAccessibilityAlert = true
                }
            })
    }

    private var openAtLoginBinding: Binding<Bool> {
        Binding(
            get: { model.isOpenAtLoginEnabled },
            set: { enabled in
                do {
                    try model.setOpenAtLogin(enabled)
                } catch {
                    Dialogs.show(error)
                }
            })
    }
}
