import AppKit
import SwiftUI

/// Extension & Status: what sysextd holds, whether frames reach the virtual
/// camera, camera and Screen Recording access, and the figures a bug report
/// needs.
struct ExtensionStatusPane: View {

    @ObservedObject var model: AppModel

    @Environment(\.palette) private var palette

    var body: some View {
        extensionCard
        virtualCameraCard
        cameraAccessCard
        screenRecordingCard
        diagnosticsCard
    }

    // MARK: Extension

    private var extensionTone: BadgeTone {
        switch model.extensionStatus {
        case .installed(_, let updateAvailable):
            return updateAvailable ? .warning : .success
        case .awaitingApproval, .working, .uninstalling:
            return .warning
        case .notInstalled, .disabled:
            return .danger
        case .unknown(let message):
            return message == nil ? .neutral : .danger
        }
    }

    private var extensionCard: some View {
        Card("Camera extension", subtitle: "The system extension that publishes “CamCycle” to other apps.") {
            HStack(spacing: Theme.Spacing.s) {
                Circle().fill(extensionTone.color(in: palette)).frame(width: 8, height: 8)
                Text(model.statusHeadline)
                    .font(Theme.Typography.body.weight(.semibold))
                    .foregroundStyle(palette.textPrimary)
            }
            Text(model.extensionDescription)
                .font(Theme.Typography.secondary)
                .foregroundStyle(palette.textSecondary)
            if let failure = model.extensionRequestFailureDescription {
                Text(failure)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(palette.danger)
            }
            HStack(spacing: Theme.Spacing.s) {
                Button(model.extensionAction.title) { model.installExtension() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isExtensionBusy)
                Button("Remove…") {
                    Dialogs.confirmRemovingExtension(in: NSApp.keyWindow) { confirmed in
                        if confirmed { model.removeExtension() }
                    }
                }
                .buttonStyle(.bordered)
                .disabled(!model.canRemoveExtension)
                Spacer()
                Button("Open Camera Extensions Settings…") { SystemSettingsPane.openCameraExtensions() }
                    .buttonStyle(.bordered)
            }
            RowDivider()
            checklist
        }
    }

    private var installed: Bool {
        switch model.extensionStatus {
        case .installed, .disabled, .awaitingApproval: return true
        default: return false
        }
    }

    private var approved: Bool {
        if case .installed = model.extensionStatus { return true }
        return false
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            checklistRow(1, "Install the camera extension", done: installed)
            checklistRow(2, "Approve it in System Settings ▸ General ▸ Login Items & Extensions", done: approved)
            checklistRow(3, "Pick “CamCycle” as the camera in your video app", done: model.sinkState == .connected)
        }
    }

    private func checklistRow(_ number: Int, _ text: String, done: Bool) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .font(.system(size: 15))
                .foregroundStyle(done ? palette.success : palette.textMuted)
            Text(text)
                .font(Theme.Typography.body)
                .foregroundStyle(done ? palette.textSecondary : palette.textPrimary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number), \(text), \(done ? "done" : "not yet")")
    }

    // MARK: Virtual camera

    private var virtualCameraCard: some View {
        Card("Virtual camera", subtitle: "Whether frames are reaching the extension's sink stream.") {
            HStack(spacing: Theme.Spacing.s) {
                Circle()
                    .fill((model.sinkState == .connected ? BadgeTone.success : .warning).color(in: palette))
                    .frame(width: 8, height: 8)
                Text(model.feedDescription)
                    .font(Theme.Typography.body.weight(.semibold))
                    .foregroundStyle(palette.textPrimary)
            }
            SettingRow("Installed extension") {
                Text(installedVersion)
                    .font(Theme.Typography.value)
                    .foregroundStyle(palette.textSecondary)
            }
            SettingRow("Bundled with this app") {
                Text(model.bundledExtensionVersion.map(String.init(describing:)) ?? "Missing")
                    .font(Theme.Typography.value)
                    .foregroundStyle(palette.textSecondary)
            }
            HStack {
                Footnote("Reconnect if the extension was just replaced and video has not come back on its own.")
                Spacer()
                Button("Reconnect") { model.reconnectVirtualCamera() }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var installedVersion: String {
        switch model.extensionStatus {
        case .installed(let version, _), .disabled(let version):
            return String(describing: version)
        case .notInstalled:
            return "None"
        case .awaitingApproval:
            return "Awaiting approval"
        case .uninstalling:
            return "Removing at restart"
        case .working, .unknown:
            return "—"
        }
    }

    // MARK: Camera access

    private var cameraAccessCard: some View {
        Card("Camera access", subtitle: "CamCycle reads your cameras only to feed the one you pick into the virtual camera.") {
            HStack(spacing: Theme.Spacing.m) {
                PillBadge(
                    text: model.cameraAccessDescription,
                    tone: model.cameraAccessGranted ? .success : .danger, dot: true)
                Spacer()
                if !model.cameraAccessGranted {
                    Button("Open Privacy Settings…") { SystemSettingsPane.openCameraPrivacy() }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    // MARK: Screen Recording

    /// Not attention-worthy on its own — a permission for a feature not in
    /// use — so no sidebar dot; a screen source that holds a role without it
    /// says so on its own row and on the preview. *Allow…* raises the system
    /// prompt while it still can; once refused, only System Settings can
    /// change the answer, so the deep link is what remains.
    private var screenRecordingCard: some View {
        Card(
            "Screen Recording",
            subtitle: "Needed only to share a display or window as a source. CamCycle captures it into the virtual camera and nowhere else."
        ) {
            HStack(spacing: Theme.Spacing.m) {
                PillBadge(text: model.screenRecordingAccess.title, tone: screenRecordingTone, dot: true)
                Spacer()
                if model.screenRecordingAccess == .notDetermined {
                    Button("Allow…") { model.requestScreenRecordingAccess() }
                        .buttonStyle(.borderedProminent)
                }
                if model.screenRecordingAccess != .granted {
                    Button("Open Privacy Settings…") { SystemSettingsPane.openScreenRecordingPrivacy() }
                        .buttonStyle(.bordered)
                }
            }
            if model.needsRelaunchForScreenRecording {
                Footnote(
                    "Screen Recording is allowed, but macOS applies a new grant to a running app only after a relaunch. Quit and reopen CamCycle to finish.")
            }
        }
    }

    private var screenRecordingTone: BadgeTone {
        switch model.screenRecordingAccess {
        case .granted: return .success
        case .denied: return .danger
        case .notDetermined: return .neutral
        }
    }

    // MARK: Diagnostics

    private var diagnosticsCard: some View {
        let stats = model.pipelineStats
        return Card("Diagnostics", subtitle: model.isPreviewActive || model.effects.blur.enabled
            ? "Updated once a second."
            : "Figures update while the preview is showing.") {
            Grid(alignment: .leading, horizontalSpacing: Theme.Spacing.xl, verticalSpacing: Theme.Spacing.s) {
                GridRow {
                    figure("Frames per second", "\(stats.framesPerSecond)")
                    figure("Render time", String(format: "%.1f ms", stats.renderMilliseconds))
                }
                GridRow {
                    figure("Segmentation", stats.segmentationMilliseconds.map { String(format: "%.1f ms", $0) } ?? "off")
                    figure("Dropped by pool", "\(stats.droppedByPool)")
                }
            }
            HStack {
                Footnote("Versions, extension state, permissions, sources and effects — everything a bug report needs.")
                Spacer()
                Button("Copy diagnostic summary") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(model.diagnosticSummary, forType: .string)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func figure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Theme.Typography.caption)
                .foregroundStyle(palette.textMuted)
            Text(value)
                .font(Theme.Typography.value.weight(.semibold))
                .foregroundStyle(palette.textPrimary)
        }
        .frame(minWidth: 140, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
