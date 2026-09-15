import SwiftUI

/// The window's layout: sidebar on the left; header, preview and the current
/// pane on the right. Picks the palette from the window's appearance and
/// puts it in the environment for everything below.
struct MainWindowView: View {

    @ObservedObject var model: AppModel
    @ObservedObject var windowState: WindowState

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let palette = colorScheme == .dark ? Theme.dark : Theme.light
        HStack(spacing: 0) {
            SidebarView(model: model, windowState: windowState)
                .frame(width: Theme.Layout.sidebarWidth)
            contentColumn
        }
        .background(palette.content)
        .environment(\.palette, palette)
        .tint(palette.accent)
    }

    private var contentColumn: some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                PaneHeader(model: model, section: windowState.section)
                    .padding(.top, Theme.Spacing.xl)
                    .padding(.horizontal, Theme.Spacing.xl)
                    .padding(.bottom, Theme.Spacing.l)
                PreviewPanel(model: model, windowState: windowState, availableSize: proxy.size)
                    .padding(.horizontal, Theme.Spacing.xl)
                pane
            }
        }
    }

    private var pane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                paneBody
            }
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.vertical, Theme.Spacing.l)
            .frame(maxWidth: Theme.Layout.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(windowState.section)
        .transition(.opacity)
        .animation(Theme.motion(reduce: reduceMotion), value: windowState.section)
    }

    @ViewBuilder private var paneBody: some View {
        switch windowState.section {
        case .cameras:
            SourcesPane(model: model, windowState: windowState)
        case .effects:
            EffectsPane(model: model)
        case .autoSwitch:
            AutoSwitchPane(model: model)
        case .shortcuts:
            ShortcutsPane(model: model)
        case .extensionStatus:
            ExtensionStatusPane(model: model)
        case .preferences:
            PreferencesPane(model: model)
        }
    }
}

/// Pane title, one-line subtitle, and the pane's headline action if it has one.
private struct PaneHeader: View {
    @Environment(\.palette) private var palette

    @ObservedObject var model: AppModel
    let section: AppSection

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(section.title)
                    .font(Theme.Typography.title)
                    .foregroundStyle(palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(section.subtitle)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            switch section {
            case .effects:
                Button("Reset effects") { model.resetEffects() }
                    .buttonStyle(.bordered)
                    .help("Colour, blur, the name tag and this source's framing back to their defaults")
            case .shortcuts:
                Button("Restore defaults") { model.resetAllShortcuts() }
                    .buttonStyle(.bordered)
                    .disabled(model.shortcutsAreDefault || model.isRecordingShortcut)
                    .help("Every global shortcut back to its ⌃⌘ default")
            default:
                EmptyView()
            }
        }
    }
}

extension AppModel {
    /// A two-way binding into `effects` that writes through `updateEffects`,
    /// so a slider drag takes the same path as every other change.
    func effectsBinding<Value: Equatable>(_ keyPath: WritableKeyPath<EffectSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.effects[keyPath: keyPath] },
            set: { value in self.updateEffects { $0[keyPath: keyPath] = value } })
    }

    /// The same for one overlay layer. The getter's fallback exists only for
    /// the frame in which a row is removed while its control is still
    /// mounted; the setter never writes to a layer that is not there.
    func layerBinding<Value: Equatable>(
        _ keyPath: WritableKeyPath<OverlayLayer, Value>, at index: Int
    ) -> Binding<Value> {
        Binding(
            get: {
                self.effects.layers.indices.contains(index)
                    ? self.effects.layers[index][keyPath: keyPath]
                    : OverlayLayer(sourceID: .camera(""))[keyPath: keyPath]
            },
            set: { value in
                guard self.effects.layers.indices.contains(index) else { return }
                self.updateEffects { $0.layers[index][keyPath: keyPath] = value }
            })
    }
}
