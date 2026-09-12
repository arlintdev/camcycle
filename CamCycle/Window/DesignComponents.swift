import SwiftUI

// The small vocabulary every pane is built from. Each piece reads its colours
// from the palette in the environment and nothing else, which is what keeps
// seven panes looking like one window.

// MARK: - Containers

/// A titled panel on the content background.
struct Card<Content: View, Trailing: View>: View {
    @Environment(\.palette) private var palette

    let title: String
    let subtitle: String?
    private let trailing: Trailing
    private let content: Content

    init(
        _ title: String, subtitle: String? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(title)
                        .font(Theme.Typography.cardTitle)
                        .foregroundStyle(palette.textPrimary)
                    if let subtitle {
                        Text(subtitle)
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                Spacer(minLength: Theme.Spacing.m)
                trailing
            }
            content
        }
        .padding(Theme.Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// A label on the left, a control on the right; the row shape of every
/// settings card.
struct SettingRow<Control: View>: View {
    @Environment(\.palette) private var palette

    let title: String
    let detail: String?
    private let control: Control

    init(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.l) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.Typography.body)
                    .foregroundStyle(palette.textPrimary)
                if let detail {
                    Text(detail)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Theme.Spacing.m)
            control
        }
    }
}

/// The hairline between rows inside a card.
struct RowDivider: View {
    @Environment(\.palette) private var palette

    var body: some View {
        Rectangle()
            .fill(palette.cardBorder)
            .frame(height: 1)
    }
}

/// The small uppercase heading over a sidebar group.
struct GroupHeader: View {
    @Environment(\.palette) private var palette

    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(Theme.Typography.groupHeader)
            .tracking(0.6)
            .foregroundStyle(palette.textMuted)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Secondary explanatory text under a control.
struct Footnote: View {
    @Environment(\.palette) private var palette

    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.Typography.secondary)
            .foregroundStyle(palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Badges

/// A keyboard shortcut, drawn like a key cap.
struct KbdChip: View {
    @Environment(\.palette) private var palette

    let keys: String

    init(_ keys: String) { self.keys = keys }

    var body: some View {
        Text(keys)
            .font(Theme.Typography.kbd)
            .foregroundStyle(palette.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(palette.control, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: 1))
            .accessibilityLabel("Shortcut \(keys)")
    }
}

enum BadgeTone {
    case neutral, accent, success, warning, danger

    func color(in palette: Palette) -> Color {
        switch self {
        case .neutral: return palette.textMuted
        case .accent: return palette.accent
        case .success: return palette.success
        case .warning: return palette.warning
        case .danger: return palette.danger
        }
    }
}

/// A short status label, optionally led by a coloured dot.
struct PillBadge: View {
    @Environment(\.palette) private var palette

    let text: String
    var tone: BadgeTone = .neutral
    var dot = false

    var body: some View {
        HStack(spacing: 6) {
            if dot {
                Circle()
                    .fill(tone.color(in: palette))
                    .frame(width: 7, height: 7)
            }
            Text(text)
                .font(Theme.Typography.caption.weight(.semibold))
                .foregroundStyle(palette.textPrimary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            tone.color(in: palette).opacity(0.18),
            in: Capsule(style: .continuous))
    }
}

/// A full-width notice with an optional action, for states the user must
/// act on (install the extension, grant camera access).
struct Banner: View {
    @Environment(\.palette) private var palette

    let tone: BadgeTone
    let symbol: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tone.color(in: palette))
            Text(message)
                .font(Theme.Typography.body)
                .foregroundStyle(palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.Spacing.m)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            tone.color(in: palette).opacity(0.12),
            in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(tone.color(in: palette).opacity(0.35), lineWidth: 1))
    }
}

// MARK: - Controls

/// A symbol-only button with a hover state and a spoken label.
struct IconButton: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let symbol: String
    let label: String
    var help: String?
    var isOn = false
    var size: CGFloat = 28
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isOn ? Color.white : palette.textSecondary)
                .frame(width: size, height: size)
                .background(
                    background,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.motion(reduce: reduceMotion), value: hovering)
        .help(help ?? label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var background: Color {
        if isOn { return hovering ? palette.accentHover : palette.accent }
        return hovering ? palette.hover : palette.control
    }
}

/// A labelled slider with a live value and a reset that appears on hover.
struct ValueSlider: View {
    @Environment(\.palette) private var palette

    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0.01
    var defaultValue: Double = 0
    var isEnabled = true
    /// The value as shown beside the slider.
    let format: (Double) -> String
    /// The value as spoken by VoiceOver; defaults to `format`.
    var spoken: ((Double) -> String)?

    @State private var hovering = false

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            Text(title)
                .font(Theme.Typography.body)
                .foregroundStyle(isEnabled ? palette.textPrimary : palette.textMuted)
                .frame(width: 92, alignment: .leading)
            Slider(value: $value, in: range, step: step)
                .disabled(!isEnabled)
                .accessibilityLabel(title)
                .accessibilityValue((spoken ?? format)(value))
            Text(format(value))
                .font(Theme.Typography.value)
                .foregroundStyle(isEnabled ? palette.textSecondary : palette.textMuted)
                .frame(width: 58, alignment: .trailing)
            IconButton(
                symbol: "arrow.counterclockwise", label: "Reset \(title)", size: 22
            ) {
                value = defaultValue
            }
            .opacity(hovering && value != defaultValue && isEnabled ? 1 : 0)
            .disabled(!(hovering && value != defaultValue && isEnabled))
        }
        .onHover { hovering = $0 }
    }
}

/// A row of pill buttons where exactly one is chosen — intervals, corners.
struct ChoiceChips<Value: Hashable>: View {
    @Environment(\.palette) private var palette

    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            ForEach(options, id: \.self) { option in
                ChoiceChip(
                    title: label(option), isSelected: option == selection,
                    action: { selection = option })
            }
        }
    }
}

/// One pill of a `ChoiceChips` row; also used alone in the position grids.
struct ChoiceChip: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let title: String
    let isSelected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.Typography.secondary.weight(.semibold))
                .foregroundStyle(isSelected ? Color.white : palette.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(background, in: Capsule(style: .continuous))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.motion(reduce: reduceMotion), value: hovering)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var background: Color {
        if isSelected { return hovering ? palette.accentHover : palette.accent }
        return hovering ? palette.hover : palette.control
    }
}

/// The look of a sidebar row: full-width, rounded, lit on hover, filled when
/// selected. A `ButtonStyle` rather than a bespoke view so the row keeps a
/// button's focus ring and keyboard activation.
struct SidebarRowStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        SidebarRowBody(configuration: configuration, isSelected: isSelected)
    }
}

private struct SidebarRowBody: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let configuration: ButtonStyle.Configuration
    let isSelected: Bool

    @State private var hovering = false

    var body: some View {
        configuration.label
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.m)
            .frame(height: 32)
            .background(background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { hovering = $0 }
            .animation(Theme.motion(reduce: reduceMotion), value: hovering)
    }

    private var background: Color {
        if isSelected { return palette.selected }
        if configuration.isPressed || hovering { return palette.hover }
        return .clear
    }
}

// MARK: - Formatting helpers shared by the panes

enum ValueFormat {
    /// −1…1 as a signed percentage: "+20 %", "0 %", "−35 %".
    static func signedPercent(_ value: Double) -> String {
        let percent = Int((value * 100).rounded())
        if percent == 0 { return "0 %" }
        return percent > 0 ? "+\(percent) %" : "\u{2212}\(-percent) %"
    }

    static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded())) %"
    }

    static func multiplier(_ value: Double) -> String {
        String(format: "%.1f×", value)
    }

    static func pixels(_ value: Double) -> String {
        "\(Int(value.rounded())) px"
    }

    static func spokenSignedPercent(_ value: Double) -> String {
        let percent = Int((value * 100).rounded())
        if percent == 0 { return "zero" }
        return percent > 0 ? "plus \(percent) percent" : "minus \(-percent) percent"
    }

    static func spokenMultiplier(_ value: Double) -> String {
        String(format: "%.1f times", value)
    }
}
