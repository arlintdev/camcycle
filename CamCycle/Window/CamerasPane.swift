import AVFoundation
import SwiftUI

/// Preview & Cameras: what needs doing first, then the shot — the main
/// camera, the overlay layers in the order they draw, and the cameras doing
/// nothing yet. Each row opens to that camera's own controls, so a shot is
/// built on one page.
struct CamerasPane: View {

    @ObservedObject var model: AppModel
    @ObservedObject var windowState: WindowState

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        banners
        Card(
            "Cameras",
            subtitle: "Pick the main camera, add up to three overlays, and open a row to frame it. Drag an overlay on the preview to place it."
        ) {
            if model.cameras.isEmpty {
                emptyState
            } else {
                let rows = self.rows
                VStack(spacing: 2) {
                    ForEach(rows) { row in
                        switch row {
                        case .camera(let device, let position):
                            CameraCard(model: model, windowState: windowState, device: device, position: position)
                        case .missingLayer(let resolved):
                            missingLayerRow(resolved)
                        }
                    }
                }
                .animation(Theme.motion(reduce: reduceMotion), value: rows.map(\.id))
                Footnote(
                    "Overlays draw in badge order — higher numbers on top. Auto-Switch and the cycle shortcut skip overlay cameras; selecting an overlay's camera as main turns that overlay off until you choose Overlay for it again.")
            }
        }
    }

    // MARK: Rows

    /// The shot in reading order: the main camera, then each layer slot in
    /// z-order — its camera, or a placeholder when that camera is unplugged —
    /// then every camera without a role. A camera appears once whatever its
    /// role, so the row IDs (camera unique IDs) stay unique and a reorder
    /// animates the row that moved.
    private enum Row: Identifiable {
        case camera(AVCaptureDevice, position: Int)
        case missingLayer(ResolvedLayer)

        var id: String {
            switch self {
            case .camera(let device, _): return device.uniqueID
            case .missingLayer(let resolved): return resolved.id
            }
        }
    }

    private var rows: [Row] {
        var rows: [Row] = []
        var listed: Set<String> = []
        func add(_ device: AVCaptureDevice) {
            guard listed.insert(device.uniqueID).inserted else { return }
            rows.append(.camera(device, position: position(of: device)))
        }
        if let main = model.selectedCamera {
            add(main)
        }
        for resolved in model.layers {
            if let device = resolved.device {
                // The main camera's own (disabled) layer is explained on the
                // main row; nothing is listed twice.
                add(device)
            } else {
                rows.append(.missingLayer(resolved))
            }
        }
        model.cameras.forEach(add)
        return rows
    }

    /// 1-based catalog position, matching `⌃⌘1` … `⌃⌘9`; 0 for a camera the
    /// catalog no longer lists, which then shows no shortcut.
    private func position(of device: AVCaptureDevice) -> Int {
        (model.cameras.firstIndex { $0.uniqueID == device.uniqueID } ?? -1) + 1
    }

    /// A layer whose camera is unplugged keeps its slot and settings and
    /// re-attaches when the camera returns; this row is where the slot can be
    /// freed in the meantime.
    private func missingLayerRow(_ resolved: ResolvedLayer) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: "video.slash")
                .font(.system(size: 14))
                .foregroundStyle(palette.textMuted)
                .frame(width: 20)
                .padding(.leading, 16 + Theme.Spacing.m)
            Text("Overlay \(resolved.index + 1) — camera not connected")
                .font(Theme.Typography.body)
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
            PillBadge(text: "Not connected", tone: .warning, dot: true)
            Spacer(minLength: Theme.Spacing.m)
            Button("Remove") { model.removeLayer(at: resolved.index) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Free this overlay slot. Plug the camera back in instead to keep its settings.")
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Overlay \(resolved.index + 1), camera not connected")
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
