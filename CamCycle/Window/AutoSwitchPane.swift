import AVFoundation
import SwiftUI

/// Auto-Switch: the timer and which cameras it walks through.
struct AutoSwitchPane: View {

    @ObservedObject var model: AppModel

    @Environment(\.palette) private var palette

    var body: some View {
        rotationCard
        membershipCard
    }

    private var rotationCard: some View {
        Card("Rotation", subtitle: "Switches to the next camera in the rotation on a timer. Choosing a camera by shortcut stops it.") {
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

    private var membershipCard: some View {
        Card("Cameras in rotation", subtitle: "A camera you plug in later joins the rotation on its own.") {
            if model.cameras.isEmpty {
                Text("No cameras found")
                    .font(Theme.Typography.body)
                    .foregroundStyle(palette.textSecondary)
            } else {
                ForEach(model.cameras, id: \.uniqueID) { device in
                    Toggle(isOn: rotationBinding(for: device)) {
                        HStack(spacing: Theme.Spacing.s) {
                            Text(device.displayName)
                                .font(Theme.Typography.body)
                                .foregroundStyle(palette.textPrimary)
                            if model.isSelected(device) {
                                PillBadge(text: "main", tone: .accent)
                            }
                            if model.effects.overlay.enabled, device.uniqueID == model.effects.overlay.cameraUniqueID {
                                PillBadge(text: "overlay · skipped", tone: .neutral)
                            }
                        }
                    }
                    .toggleStyle(.checkbox)
                }
            }
            Footnote("Taking every camera out of the rotation falls back to rotating through all of them, so the rotation can never strand itself.")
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

    private func rotationBinding(for device: AVCaptureDevice) -> Binding<Bool> {
        Binding(get: { model.isInRotation(device) }, set: { model.setRotation($0, for: device) })
    }
}
