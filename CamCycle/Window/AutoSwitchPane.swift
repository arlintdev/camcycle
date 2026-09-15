import SwiftUI

/// Auto-Switch: the timer and which sources it walks through.
struct AutoSwitchPane: View {

    @ObservedObject var model: AppModel

    @Environment(\.palette) private var palette

    var body: some View {
        rotationCard
        membershipCard
    }

    private var rotationCard: some View {
        Card("Rotation", subtitle: "Switches to the next source in the rotation on a timer. Choosing a source by shortcut stops it.") {
            SettingRow("Auto-Switch") {
                HStack(spacing: Theme.Spacing.s) {
                    KbdChip(model.shortcutLabel(for: .toggleAutoSwitch))
                    Toggle("Auto-Switch", isOn: autoSwitchBinding)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
            if model.isAutoSwitching, let next = model.nextAutoSwitchDate {
                HStack(spacing: Theme.Spacing.s) {
                    Circle().fill(palette.success).frame(width: 7, height: 7)
                    Countdown(until: next)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(palette.textSecondary)
                }
            }
            SettingRow("Interval") {
                ChoiceChips(options: AutoSwitcher.intervals, selection: intervalBinding, label: Self.shortLabel)
            }
        } trailing: {
            if model.isAutoSwitching {
                PillBadge(text: "Running", tone: .success, dot: true)
            }
        }
    }

    /// Cameras are in until unticked, screens out until ticked: a timer must
    /// never put a desktop on the air that nobody chose.
    private var membershipCard: some View {
        Card(
            "Sources in rotation",
            subtitle: "A camera you plug in later joins the rotation on its own; a display or window waits to be ticked."
        ) {
            if model.sources.isEmpty {
                Text("No sources found")
                    .font(Theme.Typography.body)
                    .foregroundStyle(palette.textSecondary)
            } else {
                ForEach(model.sources) { source in
                    Toggle(isOn: rotationBinding(for: source)) {
                        HStack(spacing: Theme.Spacing.s) {
                            Image(systemName: source.symbolName)
                                .font(.system(size: 13))
                                .foregroundStyle(palette.textMuted)
                                .frame(width: 18)
                                .accessibilityHidden(true)
                            Text(source.displayName)
                                .font(Theme.Typography.body)
                                .foregroundStyle(palette.textPrimary)
                            if model.isSelected(source) {
                                PillBadge(text: "main", tone: .accent)
                            }
                            if case .overlay(let index, true) = model.role(of: source) {
                                PillBadge(text: "overlay \(index + 1) · skipped", tone: .neutral)
                            }
                            if !source.isAvailable {
                                PillBadge(text: "not found · skipped", tone: .warning)
                            }
                        }
                    }
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("\(source.kindDescription), \(source.displayName)")
                }
            }
            Footnote(
                "Taking every camera out of the rotation falls back to rotating through all of them, so the rotation can never strand itself. Screens are out of the rotation until you tick them, and the fallback when every source is unticked rotates through the cameras only.")
        }
    }

    // MARK: Bindings

    static func shortLabel(_ interval: TimeInterval) -> String {
        interval < 60 ? "\(Int(interval)) s" : "\(Int(interval / 60)) m"
    }

    private var autoSwitchBinding: Binding<Bool> {
        Binding(get: { model.isAutoSwitching }, set: { model.setAutoSwitch(enabled: $0) })
    }

    private var intervalBinding: Binding<TimeInterval> {
        Binding(get: { model.autoSwitchInterval }, set: { model.setAutoSwitchInterval($0) })
    }

    private func rotationBinding(for source: Source) -> Binding<Bool> {
        Binding(get: { model.isInRotation(source) }, set: { model.setRotation($0, for: source) })
    }
}
