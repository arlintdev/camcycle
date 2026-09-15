import AppKit
import SwiftUI

/// One source on the shot page — a camera, a display or a picked window —
/// its role, its badges, and, opened, the controls that shape what it
/// contributes to the frame.
///
/// The row is the unit because a source holds one role: the main picture's
/// framing and an overlay's placement are both "how this source looks", so
/// both live under the source rather than on separate pages. One row is open
/// at a time — the open one is a single ID in `WindowState`, remembered
/// across launches — so the page never grows past what the user is working
/// on. Every control writes through the model's intents, which clamp and
/// enforce the role rules, so the row knows nothing about them, nor about
/// which kind of feed is behind the source.
struct SourceCard: View {

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ObservedObject var model: AppModel
    @ObservedObject var windowState: WindowState
    let source: Source
    /// 1-based catalog position, for the `⌃⌘n` chip.
    let position: Int

    @State private var hovering = false

    /// One arrow press moves an inset this far across the safe rectangle;
    /// with Shift held, five times as far.
    private static let nudgeStep = 0.01
    private static let largeNudgeStep = 0.05

    private var isMain: Bool { model.isSelected(source) }
    private var roleChoice: RoleChoice { model.roleChoice(of: source) }
    /// A window or app the user chose, as opposed to a camera or display the
    /// system lists: the one kind of source that can be forgotten.
    private var isPicked: Bool { source.screen?.isDisplay == false }

    /// The one sentence the unavailable row already uses for the same act.
    static let removeSourceHelp = "Forget this window or app. Its framing is forgotten too."

    private var layerIndex: Int? { model.layerIndex(for: source) }

    private var layer: OverlayLayer? {
        guard let index = layerIndex, model.effects.layers.indices.contains(index) else { return nil }
        return model.effects.layers[index]
    }

    /// The row an enabled overlay occupies: `layerIndex` only while the
    /// layer is actually drawn, so a disabled layer's controls stay closed.
    private var activeLayerIndex: Int? {
        guard let index = layerIndex, layer?.enabled == true else { return nil }
        return index
    }

    /// The slot a layer holds without drawing. Read from the layer rather
    /// than the role, because the main source's role is *main* even while it
    /// still owns a (disabled) layer, and that row must say so too.
    private var disabledLayerIndex: Int? {
        guard let index = layerIndex, layer?.enabled == false else { return nil }
        return index
    }

    /// Main and enabled overlays have something to frame; an *Off* row does not.
    private var canExpand: Bool { isMain || activeLayerIndex != nil }
    private var isExpanded: Bool { canExpand && windowState.expandedSourceID == source.id.rawValue }
    private var hasCustomFraming: Bool { model.presets[source.id.rawValue] != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let index = disabledLayerIndex {
                disabledLayerNote(index: index)
                    .padding(.leading, Self.noteInset)
                    .padding(.bottom, Theme.Spacing.s)
            }
            screenStatusNote
            if isExpanded {
                expandedArea
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s)
        .background(
            rowBackground,
            in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .onHover { hovering = $0 }
        .animation(Theme.motion(reduce: reduceMotion), value: hovering)
        .animation(Theme.motion(reduce: reduceMotion), value: windowState.expandedSourceID)
        .modifier(
            PickedSourceMenu(
                isPicked: isPicked,
                chooseAgain: { model.rechooseSource(source.id) },
                remove: { model.removeScreenSource(source.id) }))
    }

    /// Lines up notes and the expanded controls with the source name, past
    /// the chevron and the type glyph. The picker row borrows it so its note
    /// sits under its own text the same way.
    static let noteInset: CGFloat = 16 + 20 + Theme.Spacing.m * 2

    private var rowBackground: Color {
        if isMain { return palette.selected.opacity(0.7) }
        if isExpanded || hovering { return palette.hover }
        return .clear
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Theme.Spacing.m) {
            headerButton

            if hasCustomFraming {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textMuted)
                    .help("Custom zoom, rotation or mirror")
                    .accessibilityLabel("Has custom framing")
            }

            roleControl

            if let index = activeLayerIndex {
                reorderControls(index: index)
            }

            Toggle("In rotation", isOn: rotationBinding)
                .toggleStyle(.checkbox)
                .font(Theme.Typography.secondary)
                .foregroundStyle(palette.textSecondary)
                .help(source.isScreen ? "Screens stay out of the rotation until you tick this." : "")

            // A picked source doing nothing is where "forget this window"
            // is wanted, and an *Off* row has no reorder controls, so the
            // header has the room. Every role has it in the context menu.
            if isPicked, roleChoice == .off {
                IconButton(symbol: "trash", label: "Remove source", help: Self.removeSourceHelp, size: 24) {
                    model.removeScreenSource(source.id)
                }
            }

            Group {
                if position > 0, let shortcut = model.shortcutLabel(forSourceAt: position) {
                    KbdChip(shortcut)
                } else {
                    Color.clear.frame(width: 1, height: 1)
                }
            }
            .frame(width: 48, alignment: .trailing)
        }
    }

    /// A button only when there is something to open: an *Off* row is plain
    /// text, so it neither dims nor promises controls it does not have.
    @ViewBuilder private var headerButton: some View {
        if canExpand {
            Button {
                windowState.expandedSourceID = isExpanded ? nil : source.id.rawValue
            } label: {
                headerLabel
            }
            .buttonStyle(.plain)
            .focusable()
            .modifier(NudgeCommands(handler: nudgeHandler))
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint(isExpanded ? "Press to hide its controls" : "Press to show its controls")
            .accessibilityAddTraits(isExpanded ? .isSelected : [])
        } else {
            headerLabel
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel)
        }
    }

    private var headerLabel: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.textMuted)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 16)
                .opacity(canExpand ? 1 : 0)
            Image(systemName: source.symbolName)
                .font(.system(size: 14))
                .foregroundStyle(palette.textMuted)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(source.displayName)
                    .font(Theme.Typography.body.weight(isMain ? .semibold : .regular))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                badges
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var badges: some View {
        HStack(spacing: Theme.Spacing.xs) {
            if isMain {
                PillBadge(text: "main", tone: .accent)
            }
            if let index = layerIndex, let layer {
                LayerBadge(number: index + 1, enabled: layer.enabled)
            }
        }
        .accessibilityHidden(true)
    }

    /// The row's one sentence on why its layer is not showing, and the way
    /// to give the slot up. The main source's row explains the conflict; an
    /// *Off* row that still holds a layer says how to get it back. *Remove*
    /// is offered on both because the main row's *Off* chip is disabled —
    /// there is always a main source — so without it a parked slot could only
    /// be freed by making yet another source main first.
    private func disabledLayerNote(index: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
            Footnote(
                isMain
                    ? "Overlay \(index + 1) is off while this is the main source."
                    : "Overlay \(index + 1) is off — choose Overlay to turn it back on.")
            Button("Remove overlay \(index + 1)") { model.removeLayer(at: index) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Free this overlay slot. Its placement and appearance are forgotten.")
        }
    }

    /// Why a screen that holds a role is not on the air, always visible
    /// rather than tucked in the expanded controls, because the permission
    /// and the stream state are what the user has to act on. The permission
    /// comes first with its deep link; a stopped or slow stream is named
    /// after it. Nothing while the stream runs, or for a camera, whose "not
    /// delivering" pill stays with its frame age in the overlay controls.
    @ViewBuilder private var screenStatusNote: some View {
        if source.isScreen, let slot = model.feedSlot(for: source) {
            if let note = model.availabilityNote(for: source) {
                HStack(spacing: Theme.Spacing.m) {
                    PillBadge(text: note, tone: .warning, dot: true)
                    if model.screenRecordingAccess != .granted {
                        Button("Open Privacy Settings…") { SystemSettingsPane.openScreenRecordingPrivacy() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                .padding(.leading, Self.noteInset)
                .padding(.bottom, Theme.Spacing.s)
            } else if let state = model.screenFeedDescription(for: slot) {
                PillBadge(text: state, tone: .warning, dot: true)
                    .padding(.leading, Self.noteInset)
                    .padding(.bottom, Theme.Spacing.s)
            }
        }
    }

    // MARK: Role

    /// Three chips rather than a segmented picker: a segment cannot be
    /// disabled on its own or carry a tooltip, and "three overlays are the
    /// limit" needs both.
    private var roleControl: some View {
        HStack(spacing: Theme.Spacing.xs) {
            roleChip(.main, "Main")
            roleChip(.overlay, "Overlay")
            roleChip(.off, "Off")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Role")
    }

    private func roleChip(_ choice: RoleChoice, _ title: String) -> some View {
        let reason = model.roleUnavailableReason(choice, for: source)
        return ChoiceChip(title: title, isSelected: roleChoice == choice) {
            model.setRole(choice, for: source)
        }
        .disabled(reason != nil)
        .opacity(reason == nil ? 1 : 0.45)
        .help(reason ?? "")
    }

    /// List order is z-order: up in the list is further back in the picture.
    private func reorderControls(index: Int) -> some View {
        let count = model.effects.layers.count
        return HStack(spacing: Theme.Spacing.xs) {
            IconButton(symbol: "chevron.up", label: "Send backward", size: 24) {
                model.moveLayer(from: index, to: index - 1)
            }
            .disabled(index == 0)
            .opacity(index == 0 ? 0.45 : 1)
            IconButton(symbol: "chevron.down", label: "Bring forward", size: 24) {
                model.moveLayer(from: index, to: index + 1)
            }
            .disabled(index >= count - 1)
            .opacity(index >= count - 1 ? 0.45 : 1)
        }
    }

    // MARK: Expanded controls

    @ViewBuilder private var expandedArea: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            RowDivider()
            if isMain {
                mainControls
            } else if let index = activeLayerIndex {
                overlayControls(index: index)
            }
        }
        .padding(.top, Theme.Spacing.m)
        .padding(.leading, Self.noteInset)
    }

    /// The main source's framing — remembered per source and restored when
    /// it is selected again. A screen is framed by the same preset: zoom and
    /// pan on a shared display are exactly "the part of the screen that
    /// matters".
    private var mainControls: some View {
        let camera = model.effects.camera
        let travel = model.panTravel
        let canPanX = travel.width > 0.5
        let canPanY = travel.height > 0.5
        return VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            controlsTitle(
                "Framing — saved for this source",
                detail: "Zoom, pan, rotation and mirror come back whenever this is the main source."
            ) {
                Button("Reset this source") { model.resetCameraPreset() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(camera == model.initialPreset)
            }
            ValueSlider(
                title: "Zoom", value: model.effectsBinding(\.camera.zoom), range: CameraPreset.zoomRange,
                step: 0.05, defaultValue: 1, format: ValueFormat.multiplier, spoken: ValueFormat.spokenMultiplier)
            ValueSlider(
                title: "Pan H", value: model.effectsBinding(\.camera.panX), range: -1...1,
                isEnabled: canPanX, format: ValueFormat.signedPercent, spoken: ValueFormat.spokenSignedPercent)
            ValueSlider(
                title: "Pan V", value: model.effectsBinding(\.camera.panY), range: -1...1,
                isEnabled: canPanY, format: ValueFormat.signedPercent, spoken: ValueFormat.spokenSignedPercent)
            Footnote(canPanX || canPanY ? "You can also drag the preview to pan." : "Zoom in to pan.")
            RowDivider()
            SettingRow("Rotation", detail: rotationDetail) {
                rotationPicker(model.effectsBinding(\.camera.rotation))
            }
            if camera.rotation.isSideways {
                SettingRow(
                    "Sideways framing",
                    detail: "Fit shows the whole portrait frame with bars beside it; Fill crops the top and bottom."
                ) {
                    Picker("Sideways framing", selection: model.effectsBinding(\.camera.sidewaysFraming)) {
                        Text("Fit").tag(SidewaysFraming.fit)
                        Text("Fill").tag(SidewaysFraming.fill)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 140)
                }
            }
            SettingRow("Mirror image", detail: "Flip left and right, the way a mirror does.") {
                Toggle("Mirror image", isOn: Binding(get: { model.isMirrored }, set: { model.setMirror($0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            if source.isScreen {
                showCursorRow
            }
        }
    }

    /// An overlay's inset: where it sits, how big it is, and how it is framed
    /// and finished.
    private func overlayControls(index: Int) -> some View {
        let layer = model.effects.layers[index]
        return VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            controlsTitle(
                "Overlay \(index + 1)",
                detail: "Drawn over the main picture; higher numbers draw on top."
            ) {
                Button("Reset layer") { model.resetLayer(at: index) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(layer.hasDefaultAppearance)
            }
            SettingRow("Position") {
                placementPicker(layer: layer, index: index)
            }
            Footnote(
                "Drag the inset on the preview to place it anywhere. With this row focused, arrow keys nudge it by 1 % (Shift: 5 %). Positions are relative to the safe area when one is set in Effects.")
            ValueSlider(
                title: "Size", value: model.layerBinding(\.sizeFraction, at: index), range: OverlayLayer.sizeRange,
                step: 0.01, defaultValue: 0.25, format: ValueFormat.percent,
                spoken: { "\(Int(($0 * 100).rounded())) percent of the width" })
            SettingRow("Rotation", detail: rotationDetail) {
                rotationPicker(model.layerBinding(\.rotation, at: index))
            }
            SettingRow("Mirror image", detail: "Flip left and right, the way a mirror does.") {
                Toggle("Mirror image", isOn: model.layerBinding(\.isMirrored, at: index))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            if source.isScreen {
                showCursorRow
            }
            RowDivider()
            ValueSlider(
                title: "Corner radius", value: model.layerBinding(\.cornerRadius, at: index),
                range: OverlayLayer.cornerRadiusRange, step: 1, defaultValue: 12, format: ValueFormat.pixels)
            SettingRow("Border") {
                Toggle("Border", isOn: model.layerBinding(\.border.enabled, at: index))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            ValueSlider(
                title: "Width", value: model.layerBinding(\.border.width, at: index), range: OverlayBorder.widthRange,
                step: 0.5, defaultValue: 3, isEnabled: layer.border.enabled, format: ValueFormat.pixels)
            SettingRow("Colour") {
                ColorPicker("Border colour", selection: borderColorBinding(index: index), supportsOpacity: false)
                    .labelsHidden()
                    .disabled(!layer.border.enabled)
            }
            // A screen's stream state is on the header note; a camera's frame
            // age has no other home.
            if !source.isScreen, model.layerNotDelivering(at: index) {
                PillBadge(text: "Not delivering video", tone: .warning, dot: true)
            }
        }
    }

    /// Whether the pointer is drawn into a shared screen. Persisted per
    /// source and applied to the running stream without restarting it.
    private var showCursorRow: some View {
        SettingRow("Show cursor", detail: "Draw the pointer into the picture.") {
            Toggle("Show cursor", isOn: showsCursorBinding)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private func controlsTitle<Trailing: View>(
        _ title: String, detail: String, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.Typography.body.weight(.semibold))
                    .foregroundStyle(palette.textPrimary)
                Text(detail)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Theme.Spacing.m)
            trailing()
        }
    }

    private func rotationPicker(_ selection: Binding<Rotation>) -> some View {
        Picker("Rotation", selection: selection) {
            ForEach(Rotation.allCases, id: \.self) { rotation in
                Text("\(rotation.rawValue)°").tag(rotation)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 240)
    }

    /// The four corners, plus *Custom* while the inset has been dragged
    /// somewhere else. Custom is a state rather than a choice — there is no
    /// position to jump to — so it is shown selected and cannot be pressed.
    private func placementPicker(layer: OverlayLayer, index: Int) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Grid(horizontalSpacing: Theme.Spacing.s, verticalSpacing: Theme.Spacing.s) {
                GridRow {
                    cornerChip(.topLeading, layer: layer, index: index)
                    cornerChip(.topTrailing, layer: layer, index: index)
                }
                GridRow {
                    cornerChip(.bottomLeading, layer: layer, index: index)
                    cornerChip(.bottomTrailing, layer: layer, index: index)
                }
            }
            if case .free = layer.placement {
                ChoiceChip(title: "Custom", isSelected: true) {}
                    .disabled(true)
                    .help("Dragged on the preview")
                    .accessibilityLabel("Custom position, dragged on the preview")
            }
        }
    }

    private func cornerChip(_ corner: Corner, layer: OverlayLayer, index: Int) -> some View {
        ChoiceChip(title: corner.title, isSelected: layer.placement == .corner(corner)) {
            model.setLayerPlacement(.corner(corner), at: index)
        }
    }

    // MARK: Keyboard

    /// Present only for an enabled overlay's row; other rows leave the arrow
    /// keys alone.
    private var nudgeHandler: ((MoveCommandDirection) -> Void)? {
        guard let index = activeLayerIndex else { return nil }
        return { direction in nudge(direction, at: index) }
    }

    /// Arrow keys move the inset in normalised units; a corner becomes a free
    /// position first. `onMoveCommand` carries no modifiers, so Shift is read
    /// from the keyboard state, which on the main thread is the event's.
    private func nudge(_ direction: MoveCommandDirection, at index: Int) {
        let step = NSEvent.modifierFlags.contains(.shift) ? Self.largeNudgeStep : Self.nudgeStep
        switch direction {
        case .up: model.nudgeLayer(at: index, dx: 0, dy: -step)
        case .down: model.nudgeLayer(at: index, dx: 0, dy: step)
        case .left: model.nudgeLayer(at: index, dx: -step, dy: 0)
        case .right: model.nudgeLayer(at: index, dx: step, dy: 0)
        @unknown default: break
        }
    }

    // MARK: Bindings and wording

    private var rotationBinding: Binding<Bool> {
        Binding(
            get: { model.isInRotation(source) },
            set: { model.setRotation($0, for: source) })
    }

    /// Reads the listed record, which the catalog republishes on every
    /// change, so the switch follows the stored value rather than a copy.
    private var showsCursorBinding: Binding<Bool> {
        Binding(
            get: { source.screen?.showsCursor ?? true },
            set: { model.setShowsCursor($0, for: source) })
    }

    private func borderColorBinding(index: Int) -> Binding<Color> {
        Binding(
            get: {
                let color = model.effects.layers.indices.contains(index)
                    ? model.effects.layers[index].border.color : .white
                return Color(cgColor: color.cgColor)
            },
            set: { color in
                guard model.effects.layers.indices.contains(index),
                    let rgb = NSColor(color).usingColorSpace(.sRGB)
                else { return }
                var border = model.effects.layers[index].border
                border.color = CodableColor(
                    red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent, alpha: 1)
                model.setLayerBorder(border, at: index)
            })
    }

    /// A camera is turned because of how it is mounted; a screen because of
    /// how the picture should sit in the frame.
    private var rotationDetail: String {
        source.isScreen ? "Turn the picture in 90° steps." : "For a camera mounted on its side or upside down."
    }

    /// "Camera 2, Desk View, main source" — the position is the `⌃⌘n` digit,
    /// which is how VoiceOver users address a camera; a screen is named by
    /// its kind, whose own name already carries its number.
    private var accessibilityLabel: String {
        let kind = source.isScreen ? source.kindDescription : "\(source.kindDescription) \(position)"
        var parts = ["\(kind), \(source.displayName)"]
        if isMain { parts.append("main source") }
        if let index = layerIndex, let layer {
            parts.append("overlay \(index + 1)\(layer.enabled ? "" : " off")")
        }
        return parts.joined(separator: ", ")
    }
}

/// The small square that numbers a layer: filled in the accent while the
/// layer draws, muted and marked "off" while it is disabled — on the main
/// source's row as much as on an *Off* row that still holds the slot.
private struct LayerBadge: View {
    @Environment(\.palette) private var palette

    let number: Int
    let enabled: Bool

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text("\(number)")
                .font(Theme.Typography.caption.weight(.bold))
                .foregroundStyle(enabled ? Color.white : palette.textMuted)
                .frame(width: 16, height: 16)
                .background(
                    enabled ? palette.accent : palette.control,
                    in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            if !enabled {
                Text("off")
                    .font(Theme.Typography.caption.weight(.semibold))
                    .foregroundStyle(palette.textMuted)
            }
        }
    }
}

/// The context menu of a picked window or app — *Choose again…* and *Remove
/// source*, in every role — attached only where it applies, so a camera or
/// display row offers no empty menu. Without it a picked source that is still
/// running could be forgotten only by quitting its app first, since the
/// unavailable row is the only other place that removes one.
private struct PickedSourceMenu: ViewModifier {
    let isPicked: Bool
    let chooseAgain: () -> Void
    let remove: () -> Void

    func body(content: Content) -> some View {
        if isPicked {
            content.contextMenu {
                Button("Choose again…", action: chooseAgain)
                Button("Remove source", action: remove)
            }
        } else {
            content
        }
    }
}

/// Attaches `onMoveCommand` only when there is a handler, so rows without
/// one leave the arrow keys to whoever is next in line instead of swallowing
/// them.
private struct NudgeCommands: ViewModifier {
    let handler: ((MoveCommandDirection) -> Void)?

    func body(content: Content) -> some View {
        if let handler {
            content.onMoveCommand(perform: handler)
        } else {
            content
        }
    }
}
