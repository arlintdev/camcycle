import AppKit
import SwiftUI

/// Preferences: appearance, startup, and the about card.
struct PreferencesPane: View {

    @ObservedObject var model: AppModel

    @Environment(\.palette) private var palette

    var body: some View {
        Card("Appearance") {
            SettingRow(
                "Follow system appearance",
                detail: "Off keeps CamCycle's dark look whatever the system is set to."
            ) {
                Toggle("Follow system appearance", isOn: followsSystemBinding)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        }
        Card("Startup") {
            SettingRow("Open at Login") {
                Toggle("Open at Login", isOn: openAtLoginBinding)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            RowDivider()
            SettingRow(
                "Start hidden",
                detail: "CamCycle stays in the Dock and menu bar; the window opens when you click the Dock icon."
            ) {
                Toggle("Start hidden", isOn: startHiddenBinding)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        }
        Card("Effects") {
            SettingRow(
                "Reset effects",
                detail: "Colour, blur, the name tag and the main source's framing back to their defaults. Other sources keep theirs."
            ) {
                Button("Reset effects") { model.resetEffects() }
                    .buttonStyle(.bordered)
            }
        }
        Card("About") {
            SettingRow("CamCycle") {
                Text(model.appVersionDescription)
                    .font(Theme.Typography.value)
                    .foregroundStyle(palette.textSecondary)
            }
            SettingRow("Bundled camera extension") {
                Text(model.bundledExtensionVersion.map(String.init(describing:)) ?? "Missing")
                    .font(Theme.Typography.value)
                    .foregroundStyle(palette.textSecondary)
            }
            RowDivider()
            Footnote(
                "CamCycle has no network code. Video goes from the camera, through this app, into the virtual camera, and nowhere else; background blur runs on-device with Vision. Proprietary licence: the source is public to read, not to reuse.")
        }
    }

    // MARK: Bindings

    private var followsSystemBinding: Binding<Bool> {
        Binding(get: { model.followsSystemAppearance }, set: { model.setFollowsSystemAppearance($0) })
    }

    private var startHiddenBinding: Binding<Bool> {
        Binding(get: { model.startHidden }, set: { model.setStartHidden($0) })
    }

    private var openAtLoginBinding: Binding<Bool> {
        Binding(
            get: { model.isOpenAtLoginEnabled },
            set: { enabled in
                do {
                    try model.setOpenAtLogin(enabled)
                } catch {
                    Dialogs.show(error, in: NSApp.keyWindow)
                }
            })
    }
}
