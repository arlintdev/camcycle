import AVFoundation
import SwiftUI

/// Preview & Cameras: what needs doing first, the camera list, and the Be
/// Right Back card.
struct CamerasPane: View {

    @ObservedObject var model: AppModel
    @ObservedObject var windowState: WindowState

    @Environment(\.palette) private var palette

    var body: some View {
        banners
        Card(
            "Cameras",
            subtitle: "Click a camera to feed it to CamCycle. Cameras out of the rotation are skipped by Auto-Switch."
        ) {
            if model.cameras.isEmpty {
                emptyState
            } else {
                VStack(spacing: 2) {
                    ForEach(Array(model.cameras.enumerated()), id: \.element.uniqueID) { offset, device in
                        CameraRow(model: model, device: device, position: offset + 1)
                    }
                }
            }
        }
        BeRightBackEditor(model: model)
    }

    // MARK: Banners

    @ViewBuilder private var banners: some View {
        if !model.cameraAccessGranted, model.cameraAuthorization != .notDetermined {
            Banner(
                tone: .danger, symbol: "video.slash.fill",
                message: "CamCycle cannot see your cameras without camera access.",
                actionTitle: "Open Privacy Settings…", action: { SystemSettingsPane.openCameraPrivacy() })
        }
        switch model.extensionStatus {
        case .notInstalled:
            installBanner
        case .unknown where model.sinkState == .notFound:
            installBanner
        case .awaitingApproval:
            Banner(
                tone: .warning, symbol: "checkmark.shield",
                message: "Approve CamCycle in System Settings to finish installing the camera extension.",
                actionTitle: "Open Settings…", action: { SystemSettingsPane.openCameraExtensions() })
        case .disabled:
            Banner(
                tone: .warning, symbol: "puzzlepiece.extension",
                message: "The camera extension is turned off in System Settings, so other apps cannot see CamCycle.",
                actionTitle: "Open Settings…", action: { SystemSettingsPane.openCameraExtensions() })
        case .installed(_, let updateAvailable) where updateAvailable:
            Banner(
                tone: .accent, symbol: "arrow.down.circle",
                message: "A newer camera extension is bundled with this version of CamCycle.",
                actionTitle: model.isExtensionBusy ? nil : "Update…", action: { model.installExtension() })
        default:
            EmptyView()
        }
    }

    private var installBanner: some View {
        Banner(
            tone: .accent, symbol: "puzzlepiece.extension",
            message: "Install the camera extension so Zoom, Meet and other apps can pick “CamCycle” as a camera.",
            actionTitle: model.isExtensionBusy ? nil : "Install…", action: { model.installExtension() })
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("No cameras found")
                .font(Theme.Typography.body)
                .foregroundStyle(palette.textPrimary)
            Footnote(
                model.cameraAccessGranted
                    ? "Plug in a camera, or bring an iPhone nearby with Continuity Camera turned on."
                    : "Allow camera access to see your cameras here.")
        }
    }
}

/// One camera: selection, type, tags, rotation membership and shortcut.
private struct CameraRow: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ObservedObject var model: AppModel
    let device: AVCaptureDevice
    let position: Int

    @State private var hovering = false

    private var isSelected: Bool { model.isSelected(device) }
    private var isOverlay: Bool {
        model.effects.overlay.enabled && model.effects.overlay.cameraUniqueID == device.uniqueID
    }
    private var hasCustomFraming: Bool { model.presets[device.uniqueID] != nil }

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            Button {
                model.selectCamera(device)
            } label: {
                HStack(spacing: Theme.Spacing.m) {
                    selectionDot
                    Image(systemName: typeSymbol)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.textMuted)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.displayName)
                            .font(Theme.Typography.body.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        HStack(spacing: Theme.Spacing.xs) {
                            if isSelected { PillBadge(text: "main", tone: .accent) }
                            if isOverlay { PillBadge(text: "overlay", tone: .neutral) }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint(isSelected ? "" : "Select this camera")
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            if hasCustomFraming {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textMuted)
                    .help("Custom zoom, rotation or mirror")
                    .accessibilityLabel("Has custom framing")
            }

            Toggle("In rotation", isOn: rotationBinding)
                .toggleStyle(.checkbox)
                .font(Theme.Typography.secondary)
                .foregroundStyle(palette.textSecondary)

            Group {
                if let shortcut = model.shortcutLabel(forCameraAt: position) {
                    KbdChip(shortcut)
                } else {
                    Color.clear.frame(width: 1, height: 1)
                }
            }
            .frame(width: 48, alignment: .trailing)
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s)
        .background(
            rowBackground,
            in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .onHover { hovering = $0 }
        .animation(Theme.motion(reduce: reduceMotion), value: hovering)
    }

    private var rowBackground: Color {
        if isSelected { return palette.selected.opacity(0.7) }
        return hovering ? palette.hover : .clear
    }

    private var selectionDot: some View {
        ZStack {
            Circle()
                .strokeBorder(isSelected ? palette.accent : palette.textMuted, lineWidth: 1.5)
                .frame(width: 14, height: 14)
            if isSelected {
                Circle()
                    .fill(palette.accent)
                    .frame(width: 8, height: 8)
            }
        }
        .accessibilityHidden(true)
    }

    private var typeSymbol: String {
        switch device.deviceType {
        case .builtInWideAngleCamera: return "laptopcomputer"
        case .continuityCamera: return "iphone"
        case .deskViewCamera: return "iphone.landscape"
        case .external: return "web.camera"
        default: return "video"
        }
    }

    private var accessibilityLabel: String {
        var parts = ["Camera \(position), \(device.displayName)"]
        if isSelected { parts.append("main camera") }
        if isOverlay { parts.append("overlay camera") }
        return parts.joined(separator: ", ")
    }

    private var rotationBinding: Binding<Bool> {
        Binding(
            get: { model.isInRotation(device) },
            set: { model.setRotation($0, for: device) })
    }
}
