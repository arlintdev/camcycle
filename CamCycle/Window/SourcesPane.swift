import SwiftUI

/// Preview & Sources: what needs doing first, then the shot — the main
/// source, the overlay layers in the order they draw, the sources doing
/// nothing yet, and the way to add a window or an app. Each row opens to that
/// source's own controls, so a shot is built on one page whether it is made
/// of cameras, displays or windows.
struct SourcesPane: View {

    @ObservedObject var model: AppModel
    @ObservedObject var windowState: WindowState

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        banners
        Card(
            "Sources",
            subtitle: "Pick the main source, add up to three overlays, and open a row to frame it. Drag an overlay on the preview to place it."
        ) {
            if model.sources.isEmpty {
                emptyState
            }
            let rows = self.rows
            VStack(spacing: 2) {
                ForEach(rows) { row in
                    switch row {
                    case .source(let source, let position):
                        SourceCard(model: model, windowState: windowState, source: source, position: position)
                    case .unavailableLayer(let resolved):
                        UnavailableRow(model: model, layer: resolved, source: resolved.source, id: resolved.layer.sourceID)
                    case .unavailableSource(let source):
                        UnavailableRow(model: model, layer: nil, source: source, id: source.id)
                    case .picker:
                        pickerRow
                    }
                }
            }
            .animation(Theme.motion(reduce: reduceMotion), value: rows.map(\.id))
            if !model.sources.isEmpty {
                Footnote(
                    "Overlays draw in badge order — higher numbers on top. Auto-Switch and the cycle shortcut skip overlay sources; selecting an overlay's source as main turns that overlay off until you choose Overlay for it again. Screens join Auto-Switch only when you tick them.")
            }
        }
    }

    // MARK: Rows

    /// The shot in reading order: the main source, then each layer slot in
    /// z-order — its source, or an unavailable row when that source is gone
    /// or cannot be found — then every other listed source, then the picker.
    /// A source appears once whatever its role, so the row IDs stay unique
    /// and a reorder animates the row that moved.
    private enum Row: Identifiable {
        case source(Source, position: Int)
        case unavailableLayer(ResolvedLayer)
        /// A picked window or app with no role that cannot be found: listed
        /// so it can be chosen again or removed, which is otherwise
        /// impossible.
        case unavailableSource(Source)
        case picker

        var id: String {
            switch self {
            case .source(let source, _): return source.id.rawValue
            case .unavailableLayer(let resolved): return resolved.id
            case .unavailableSource(let source): return source.id.rawValue
            case .picker: return "picker"
            }
        }
    }

    private var rows: [Row] {
        var rows: [Row] = []
        var listed: Set<SourceID> = []
        func add(_ source: Source) {
            guard listed.insert(source.id).inserted else { return }
            // The main source is always a full row: the catalog hands the
            // main role to a camera the moment a picked source vanishes, so
            // this is at most a frame of transition.
            if source.isAvailable || model.isSelected(source) {
                rows.append(.source(source, position: position(of: source)))
            } else {
                rows.append(.unavailableSource(source))
            }
        }
        if let main = model.selectedSource {
            add(main)
        }
        for resolved in model.layers {
            if let source = resolved.source, source.isAvailable {
                // The main source's own (disabled) layer is explained on the
                // main row; nothing is listed twice.
                add(source)
            } else if listed.insert(resolved.layer.sourceID).inserted {
                rows.append(.unavailableLayer(resolved))
            }
        }
        model.sources.forEach(add)
        rows.append(.picker)
        return rows
    }

    /// 1-based catalog position, matching `⌃⌘1` … `⌃⌘9`; 0 for a source the
    /// catalog no longer lists, which then shows no shortcut.
    private func position(of source: Source) -> Int {
        (model.sources.firstIndex { $0.id == source.id } ?? -1) + 1
    }

    // MARK: Picker row

    /// Where a window or an app joins the list. The row itself adds the pick
    /// with no role; the chips give it one straight away, so "share this
    /// window as an overlay" is one trip through the picker. Below it, the
    /// one sentence that explains why the picker is not available, when it
    /// is not.
    private var pickerRow: some View {
        let overlayReason = model.effects.layers.count >= OverlayLayer.maximumCount ? model.overlayLimitReason : nil
        return VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(spacing: Theme.Spacing.m) {
                Button {
                    model.presentSourcePicker(role: nil)
                } label: {
                    HStack(spacing: Theme.Spacing.m) {
                        Image(systemName: "plus.rectangle.on.rectangle")
                            .font(.system(size: 14))
                            .foregroundStyle(palette.textMuted)
                            .frame(width: 20)
                            .padding(.leading, 16 + Theme.Spacing.m)
                        Text("Choose a window or app…")
                            .font(Theme.Typography.body)
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Choose a window or app")
                .accessibilityHint("Opens the system picker; the choice is listed with no role")
                ChoiceChip(title: "Main…", isSelected: false) { model.presentSourcePicker(role: .main) }
                    .help("Choose a window or app and make it the main picture")
                ChoiceChip(title: "Overlay…", isSelected: false) { model.presentSourcePicker(role: .overlay) }
                    .disabled(overlayReason != nil)
                    .opacity(overlayReason == nil ? 1 : 0.45)
                    .help(overlayReason ?? "Choose a window or app and add it as an overlay")
            }
            .disabled(!model.supportsWindowSources)
            .opacity(model.supportsWindowSources ? 1 : 0.6)
            pickerNotes
                .padding(.leading, SourceCard.noteInset)
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var pickerNotes: some View {
        if !model.supportsWindowSources {
            Footnote("Window and app sources need macOS 15.2 or later. Displays are listed above.")
        } else if model.screenRecordingAccess != .granted {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                Footnote("Sharing a window needs Screen Recording access.")
                Button("Open Privacy Settings…") { SystemSettingsPane.openScreenRecordingPrivacy() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        if let error = model.sourcePickerError {
            Text(error)
                .font(Theme.Typography.secondary)
                .foregroundStyle(palette.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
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

    /// Reachable only with no camera and no display, which a Mac with its
    /// lid closed and no monitor can manage; the picker row still follows.
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("No sources found")
                .font(Theme.Typography.body)
                .foregroundStyle(palette.textPrimary)
            Footnote(
                model.cameraAccessGranted
                    ? "Plug in a camera or a display, or bring an iPhone nearby with Continuity Camera turned on."
                    : "Allow camera access to see your cameras here.")
        }
    }
}

/// A source that holds a slot without a picture: a camera or display that is
/// not connected, or a picked window or app that cannot be found. The slot,
/// its settings and its place in the z-order are kept, and this row is where
/// the source can be chosen again or the slot freed in the meantime. Also
/// lists a picked source with no role that cannot be found, because a source
/// with no row could be neither re-chosen nor removed.
private struct UnavailableRow: View {

    @Environment(\.palette) private var palette

    @ObservedObject var model: AppModel
    /// The layer the source holds, if any.
    let layer: ResolvedLayer?
    /// The listed record for a picked source; nil for a camera or display
    /// the catalog no longer lists.
    let source: Source?
    let id: SourceID

    /// A picked source has a record to re-target; an unplugged camera or a
    /// disconnected display comes back on its own.
    private var canChooseAgain: Bool {
        guard let screen = source?.screen else { return false }
        return !screen.isDisplay
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(palette.textMuted)
                .frame(width: 20)
                .padding(.leading, 16 + Theme.Spacing.m)
            Text(title)
                .font(Theme.Typography.body)
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
            PillBadge(text: badge, tone: .warning, dot: true)
            Spacer(minLength: Theme.Spacing.m)
            if canChooseAgain {
                Button("Choose again…") { model.rechooseSource(id) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Pick the window or app again. The slot, its placement and its framing are kept.")
            }
            if let layer {
                Button("Remove") { model.removeLayer(at: layer.index) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(removeHelp)
            } else {
                Button("Remove source") { model.removeScreenSource(id) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Forget this window or app. Its framing is forgotten too.")
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }

    private var symbol: String {
        switch id.kind {
        case .camera: return "video.slash"
        case .display: return "display.trianglebadge.exclamationmark"
        case .window, .application: return "macwindow.badge.plus"
        }
    }

    /// "Overlay 2 — Apple — Safari" beside a pill that says why; the problem
    /// is stated once, by the pill, and a source name that already carries a
    /// dash is not given a second. For a source the catalog no longer lists,
    /// whose name is gone with it, the problem is the title: "Overlay 2 —
    /// camera not connected".
    private var title: String {
        let subject = source?.displayName ?? problem.prefix(1).uppercased() + problem.dropFirst()
        guard let layer else { return subject }
        return "Overlay \(layer.index + 1) — \(subject)"
    }

    private var problem: String {
        switch id.kind {
        case .camera: return "camera not connected"
        case .display: return "display not connected"
        case .window: return "window not found"
        case .application: return "app not running"
        }
    }

    private var badge: String {
        if let source, let note = model.availabilityNote(for: source) { return note }
        switch id.kind {
        case .camera, .display: return "Not connected"
        case .window: return "Not found"
        case .application: return "Not running"
        }
    }

    private var removeHelp: String {
        switch id.kind {
        case .camera: return "Free this overlay slot. Plug the camera back in instead to keep its settings."
        case .display: return "Free this overlay slot. Connect the display again instead to keep its settings."
        case .window, .application: return "Free this overlay slot. Choose again instead to keep its settings."
        }
    }

    private var accessibilityLabel: String {
        let kind: String
        switch id.kind {
        case .camera: kind = "Camera"
        case .display: kind = "Display"
        case .window: kind = "Window"
        case .application: kind = "App"
        }
        var parts = [kind]
        if let source { parts.append(source.displayName) }
        if let layer { parts.append("overlay \(layer.index + 1)") }
        parts.append(problem)
        return parts.joined(separator: ", ")
    }
}
