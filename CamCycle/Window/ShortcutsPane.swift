import AppKit
import SwiftUI

/// Shortcuts: the global table with a recorder per action, the game-mode
/// switch, and the in-app keys.
struct ShortcutsPane: View {

    @ObservedObject var model: AppModel

    @Environment(\.palette) private var palette

    private struct AppKey: Identifiable {
        let id: String
        let title: String
        let detail: String
        let keys: String
    }

    private static let appKeys: [AppKey] = [
        AppKey(id: "prefs", title: "Preferences", detail: "", keys: "⌘,"),
        AppKey(id: "sections", title: "Sections", detail: "Preview & Sources through Preferences, in sidebar order", keys: "⌘1 – ⌘6"),
        AppKey(id: "preview", title: "Toggle preview", detail: "", keys: "⌥⌘P"),
        AppKey(id: "close", title: "Close window", detail: "CamCycle keeps running in the Dock and menu bar", keys: "⌘W"),
        AppKey(id: "quit", title: "Quit", detail: "Releases the cameras and screens", keys: "⌘Q"),
    ]

    var body: some View {
        globalCard
        gamesCard
        Card("In the app", subtitle: "While the CamCycle window is in front.") {
            VStack(spacing: 0) {
                ForEach(Self.appKeys) { key in
                    row(title: key.title, detail: key.detail) {
                        KbdChip(key.keys)
                    }
                    if key.id != Self.appKeys.last?.id {
                        RowDivider()
                    }
                }
            }
        }
    }

    // MARK: Global shortcuts

    private var globalCard: some View {
        Card("Global shortcuts", subtitle: "Work in every app while CamCycle is running.") {
            VStack(spacing: 0) {
                ForEach(ShortcutAction.allCases, id: \.self) { action in
                    row(title: action.title, detail: action.detail) {
                        ShortcutRecorder(model: model, action: action)
                    }
                    if action != ShortcutAction.allCases.last {
                        RowDivider()
                    }
                }
            }
            Footnote(
                "Click a shortcut to record a new one. It needs Control, Option or Command; Escape cancels and Delete restores the default. Two actions cannot share a shortcut."
            )
        } trailing: {
            if !model.unavailableShortcuts.isEmpty {
                PillBadge(
                    text: "\(model.unavailableShortcuts.count) in use by other apps", tone: .warning, dot: true)
            }
        }
    }

    private func row<Trailing: View>(
        title: String, detail: String, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(alignment: .center, spacing: Theme.Spacing.l) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.Typography.body)
                    .foregroundStyle(palette.textPrimary)
                if !detail.isEmpty {
                    Text(detail)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(palette.textSecondary)
                }
            }
            Spacer()
            trailing()
        }
        .padding(.vertical, Theme.Spacing.s)
    }

    // MARK: Games

    private var gamesCard: some View {
        Card("Games", subtitle: "Full-screen games capture the keyboard, so macOS never delivers the shortcuts to CamCycle.") {
            SettingRow(
                "Shortcuts work in games",
                detail: "CamCycle watches for its own combinations with an event tap and passes everything else through."
            ) {
                Toggle("Shortcuts work in games", isOn: gameModeBinding)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            HStack(spacing: Theme.Spacing.m) {
                PillBadge(
                    text: model.hasAccessibilityPermission ? "Accessibility access granted" : "Needs Accessibility access",
                    tone: model.hasAccessibilityPermission ? .success : .warning, dot: true)
                if !model.hasAccessibilityPermission {
                    Button("Open Accessibility Settings…") { SystemSettingsPane.openAccessibility() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            Footnote(
                "That grant is broad: an app with it can see everything you type. CamCycle acts only on the combinations in the table above, but the grant does not know that, so leave this off unless you need it. Setting the game to borderless window mode makes the shortcuts work with no permission at all.")
        }
    }

    /// Same flow as the menu: the system prompt first, then the explanation,
    /// and the switch stays off until permission exists.
    private var gameModeBinding: Binding<Bool> {
        Binding(
            get: { model.isGameModeEnabled },
            set: { enabled in
                if model.setGameMode(enabled) == .needsAccessibilityPermission {
                    Dialogs.explainAccessibilityRequirement(in: NSApp.keyWindow)
                }
            })
    }
}
