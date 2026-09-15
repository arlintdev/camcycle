import AVFoundation
import SwiftUI

/// Effects: the safe area, colour, background blur, the name tag and the Be
/// Right Back card — everything global that is not the shot itself; the
/// per-source framing lives on each source's row on Preview & Sources. Every
/// control writes through `updateEffects`, so the preview and the virtual
/// camera change together.
struct EffectsPane: View {

    @ObservedObject var model: AppModel

    @Environment(\.palette) private var palette

    var body: some View {
        safeAreaCard
        colourCard
        blurCard
        nameTagCard
        BeRightBackEditor(model: model)
    }

    // MARK: Safe area

    private var framing: Framing { model.effects.framing }

    /// Which part of the picture other apps are sure to show. First, because
    /// it changes where everything below it lands.
    private var safeAreaCard: some View {
        let hasSafeArea = framing.safeArea != .widescreen
        return Card(
            "Safe area",
            subtitle: "The part of the picture every app shows. Slack crops to the middle square; Meet and Zoom gallery tiles often crop to 4:3."
        ) {
            SettingRow("Safe area", detail: safeAreaNote) {
                Picker("Safe area", selection: model.effectsBinding(\.framing.safeArea)) {
                    ForEach(SafeArea.allCases, id: \.self) { area in
                        Text(area.title).tag(area)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)
            }
            SettingRow(
                "Show guide in preview",
                detail: "Outlines the safe area and dims the rest. Only in this window, never in the outgoing video."
            ) {
                Toggle("Show guide in preview", isOn: model.effectsBinding(\.framing.showsGuide))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!hasSafeArea)
            }
            RowDivider()
            SettingRow(
                "Keep the whole picture inside the safe area",
                detail: "Fits the picture into the safe area instead of letting the app crop it, and fills the sides."
            ) {
                Toggle(
                    "Keep the whole picture inside the safe area",
                    isOn: model.effectsBinding(\.framing.fitsInsideSafeArea)
                )
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(!hasSafeArea)
            }
            if framing.isFitActive {
                SettingRow("Sides", detail: "What fills the frame outside the safe area.") {
                    Picker("Sides", selection: model.effectsBinding(\.framing.fill)) {
                        Text("Blurred").tag(SafeAreaFill.blurred)
                        Text("Black").tag(SafeAreaFill.black)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 160)
                }
            }
        } trailing: {
            Button("Reset") { model.resetFraming() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(framing == Framing())
        }
    }

    private var safeAreaNote: String {
        switch framing.safeArea {
        case .widescreen:
            return "The whole 16:9 frame. The overlay insets and name tag sit in its corners."
        case .standard:
            return "The centred 4:3 area, as Meet and Zoom tiles show it. The overlay insets and name tag stay inside it."
        case .square:
            return "The centred square, as Slack shows it. The overlay insets and name tag stay inside it."
        }
    }

    // MARK: Colour

    private var colourCard: some View {
        Card("Colour", subtitle: "Applied to the main picture before the overlays and name tag.") {
            ValueSlider(
                title: "Brightness", value: model.effectsBinding(\.color.brightness), range: -1...1,
                format: ValueFormat.signedPercent, spoken: ValueFormat.spokenSignedPercent)
            ValueSlider(
                title: "Contrast", value: model.effectsBinding(\.color.contrast), range: -1...1,
                format: ValueFormat.signedPercent, spoken: ValueFormat.spokenSignedPercent)
            ValueSlider(
                title: "Saturation", value: model.effectsBinding(\.color.saturation), range: -1...1,
                format: ValueFormat.signedPercent, spoken: ValueFormat.spokenSignedPercent)
            ValueSlider(
                title: "Warmth", value: model.effectsBinding(\.color.warmth), range: -1...1,
                format: ValueFormat.signedPercent, spoken: ValueFormat.spokenSignedPercent)
            ValueSlider(
                title: "Sharpness", value: model.effectsBinding(\.color.sharpness), range: 0...1,
                format: ValueFormat.percent)
        } trailing: {
            Button("Reset colour") { model.updateEffects { $0.color = ColorAdjustments() } }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.effects.color.isIdentity)
        }
    }

    // MARK: Background blur

    private var blur: BackgroundBlur { model.effects.blur }

    private var blurCard: some View {
        Card("Background blur", subtitle: "Runs on-device with Vision. Nothing leaves your Mac.") {
            SettingRow(
                "Blur the background",
                detail: "On for this session only; it starts off at every launch."
            ) {
                Toggle("Blur the background", isOn: model.effectsBinding(\.blur.enabled))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            ValueSlider(
                title: "Strength", value: model.effectsBinding(\.blur.strength), range: 0...1,
                defaultValue: 0.6, isEnabled: blur.enabled, format: ValueFormat.percent)
            SettingRow("Quality", detail: qualityNote) {
                Picker("Quality", selection: model.effectsBinding(\.blur.quality)) {
                    Text("Fast").tag(SegmentationQuality.fast)
                    Text("Balanced").tag(SegmentationQuality.balanced)
                    Text("Accurate").tag(SegmentationQuality.accurate)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)
                .disabled(!blur.enabled)
            }
            if blur.enabled {
                blurStatus
            }
        }
    }

    private var qualityNote: String {
        switch blur.quality {
        case .fast: return "Cheapest; softer edges around hair and hands."
        case .balanced: return "Clean edges at 30 fps on Apple silicon."
        case .accurate: return "Best edges; may not hold 30 fps on every Mac."
        }
    }

    @ViewBuilder private var blurStatus: some View {
        let stats = model.pipelineStats
        HStack(spacing: Theme.Spacing.m) {
            if let milliseconds = stats.segmentationMilliseconds {
                Text("Segmentation \(milliseconds, specifier: "%.1f") ms")
                    .font(Theme.Typography.value)
                    .foregroundStyle(palette.textSecondary)
            } else {
                Text("Preparing…")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(palette.textSecondary)
            }
            if let age = stats.maskAge, age > 2 {
                PillBadge(text: "Segmentation stalled", tone: .warning, dot: true)
            }
            if model.blurQualityReduced, let reduced = blur.reducedTo {
                PillBadge(text: "Reduced to \(reduced.rawValue.capitalized) to keep the frame rate", tone: .warning, dot: true)
            }
        }
    }

    // MARK: Name tag

    private var nameTagCard: some View {
        Card("Name tag", subtitle: "A lower-third with your name, drawn into the outgoing video.") {
            SettingRow("Show name tag") {
                Toggle("Show name tag", isOn: model.effectsBinding(\.nameTag.enabled))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingRow("Title") {
                TextField("Your name", text: model.effectsBinding(\.nameTag.title))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
            }
            SettingRow("Subtitle") {
                TextField("Role, pronouns, company", text: model.effectsBinding(\.nameTag.subtitle))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
            }
            SettingRow("Position", detail: "Relative to the safe area when one is set above.") {
                positionGrid
            }
            SettingRow("Style") {
                Picker("Style", selection: model.effectsBinding(\.nameTag.style)) {
                    Text("Pill").tag(TagStyle.pill)
                    Text("Bar").tag(TagStyle.bar)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 140)
            }
        }
    }

    private var positionGrid: some View {
        let selection = model.effectsBinding(\.nameTag.position)
        return Grid(horizontalSpacing: Theme.Spacing.s, verticalSpacing: Theme.Spacing.s) {
            GridRow {
                positionChip(.topLeading, "Top left", selection)
                Color.clear.frame(width: 1, height: 1)
                positionChip(.topTrailing, "Top right", selection)
            }
            GridRow {
                positionChip(.bottomLeading, "Bottom left", selection)
                positionChip(.bottomCenter, "Bottom centre", selection)
                positionChip(.bottomTrailing, "Bottom right", selection)
            }
        }
    }

    private func positionChip(_ position: TagPosition, _ title: String, _ selection: Binding<TagPosition>) -> some View {
        ChoiceChip(title: title, isSelected: selection.wrappedValue == position) {
            selection.wrappedValue = position
        }
    }
}
