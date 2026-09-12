import AVFoundation
import SwiftUI

/// Overlay: a second camera as a picture-in-picture inset over the main one.
struct OverlayPane: View {

    @ObservedObject var model: AppModel

    @Environment(\.palette) private var palette

    private var layout: OverlayLayout { model.effects.overlay }

    var body: some View {
        if model.cameras.count < 2 {
            Card("Overlay camera", subtitle: "A second camera as a picture-in-picture inset over the main one.") {
                Text("Connect a second camera to use an overlay.")
                    .font(Theme.Typography.body)
                    .foregroundStyle(palette.textPrimary)
                Footnote(
                    "Desk View from an iPhone works well here: the main camera shows your face and the inset shows your desk.")
            }
        } else {
            overlayCard
            appearanceCard
        }
    }

    // MARK: Camera

    private var overlayCard: some View {
        Card("Overlay camera", subtitle: "Combined with the main camera on the way out, so every app sees the inset.") {
            SettingRow("Show a second camera") {
                Toggle("Show a second camera", isOn: model.effectsBinding(\.overlay.enabled))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingRow("Camera", detail: "The main camera cannot be its own overlay.") {
                cameraMenu
            }
            if layout.enabled, layout.cameraUniqueID == nil {
                Footnote("Choose a camera for the inset.")
            }
            if layout.enabled, layout.cameraUniqueID != nil, model.overlayCamera == nil {
                PillBadge(text: "Overlay camera not connected", tone: .warning, dot: true)
            }
            if overlayNotDelivering {
                PillBadge(text: "Overlay camera is not delivering video", tone: .warning, dot: true)
            }
            Footnote("If you switch the main camera to this one, the two swap. Auto-Switch and ⌃⌘0 skip the overlay camera.")
        } trailing: {
            if layout.enabled, model.overlayCamera != nil {
                PillBadge(text: "On", tone: .success, dot: true)
            }
        }
    }

    private var cameraMenu: some View {
        Menu {
            Button("None") { model.setOverlayCamera(nil) }
            Divider()
            ForEach(model.cameras, id: \.uniqueID) { device in
                let isMain = model.isSelected(device)
                Button {
                    model.setOverlayCamera(device)
                } label: {
                    HStack {
                        Text(isMain ? "\(device.displayName) (main)" : device.displayName)
                        if device.uniqueID == layout.cameraUniqueID {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                .disabled(isMain)
            }
        } label: {
            Text(overlayCameraName)
                .frame(minWidth: 180, alignment: .leading)
        }
        .menuStyle(.borderedButton)
        .frame(width: 240)
        .accessibilityLabel("Overlay camera, \(overlayCameraName)")
    }

    private var overlayCameraName: String {
        guard let id = layout.cameraUniqueID else { return "None" }
        if let device = model.cameras.first(where: { $0.uniqueID == id }) {
            return device.displayName
        }
        return "Not connected"
    }

    /// Only judged while frames are flowing; a paused pipeline has nothing to
    /// say about the overlay camera.
    private var overlayNotDelivering: Bool {
        guard layout.enabled, model.overlayCamera != nil, model.isPreviewActive, !model.isPaused,
            model.pipelineStats.framesPerSecond > 0
        else { return false }
        return (model.pipelineStats.overlayFrameAge ?? .infinity) > 1
    }

    // MARK: Appearance

    private var appearanceCard: some View {
        Card("Inset", subtitle: "Where the second camera sits and how it is framed.") {
            SettingRow("Corner") {
                cornerGrid
            }
            Footnote(
                "With a safe area set in Effects ▸ Framing, the corner and size are relative to that area rather than the whole frame, so apps that crop still show the inset.")
            ValueSlider(
                title: "Size", value: model.effectsBinding(\.overlay.sizeFraction), range: OverlayLayout.sizeRange,
                step: 0.01, defaultValue: 0.25, format: ValueFormat.percent,
                spoken: { "\(Int(($0 * 100).rounded())) percent of the width" })
            ValueSlider(
                title: "Corner radius", value: model.effectsBinding(\.overlay.cornerRadius),
                range: OverlayLayout.cornerRadiusRange, step: 1, defaultValue: 12, format: ValueFormat.pixels)
            RowDivider()
            SettingRow("Border") {
                Toggle("Border", isOn: model.effectsBinding(\.overlay.border.enabled))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            ValueSlider(
                title: "Width", value: model.effectsBinding(\.overlay.border.width), range: OverlayBorder.widthRange,
                step: 0.5, defaultValue: 3, isEnabled: layout.border.enabled, format: ValueFormat.pixels)
            SettingRow("Colour") {
                ColorPicker("Border colour", selection: borderColorBinding, supportsOpacity: false)
                    .labelsHidden()
                    .disabled(!layout.border.enabled)
            }
        } trailing: {
            Button("Reset") { model.resetOverlayLayout() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(layout == OverlayLayout())
        }
    }

    private var cornerGrid: some View {
        let selection = model.effectsBinding(\.overlay.corner)
        return Grid(horizontalSpacing: Theme.Spacing.s, verticalSpacing: Theme.Spacing.s) {
            GridRow {
                cornerChip(.topLeading, "Top left", selection)
                cornerChip(.topTrailing, "Top right", selection)
            }
            GridRow {
                cornerChip(.bottomLeading, "Bottom left", selection)
                cornerChip(.bottomTrailing, "Bottom right", selection)
            }
        }
    }

    private func cornerChip(_ corner: Corner, _ title: String, _ selection: Binding<Corner>) -> some View {
        ChoiceChip(title: title, isSelected: selection.wrappedValue == corner) {
            selection.wrappedValue = corner
        }
    }

    private var borderColorBinding: Binding<Color> {
        Binding(
            get: { Color(cgColor: layout.border.color.cgColor) },
            set: { color in
                guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                model.updateEffects {
                    $0.overlay.border.color = CodableColor(
                        red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent, alpha: 1)
                }
            })
    }
}
