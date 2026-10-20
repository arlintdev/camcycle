import SwiftUI

/// The left column: app mark, grouped section rows, and a footer that always
/// says what is going out with Pause and Be Right Back one click away.
struct SidebarView: View {

    @ObservedObject var model: AppModel
    @ObservedObject var windowState: WindowState

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            appMark
                .padding(.top, Theme.Layout.titleBarInset)
                .padding(.bottom, Theme.Spacing.xl)

            ForEach(AppSection.Group.allCases, id: \.self) { group in
                GroupHeader(group.rawValue)
                    .padding(.horizontal, Theme.Spacing.m)
                    .padding(.bottom, Theme.Spacing.xs)
                ForEach(group.sections) { section in
                    SidebarRow(
                        section: section,
                        isSelected: windowState.section == section,
                        attention: attention(for: section),
                        select: { windowState.section = section },
                        move: move(_:))
                }
                Spacer().frame(height: Theme.Spacing.l)
            }

            Spacer(minLength: Theme.Spacing.l)

            SidebarFooter(model: model)
                .padding(.bottom, Theme.Spacing.l)
        }
        .padding(.horizontal, Theme.Spacing.m)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(palette.sidebar)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }

    private var appMark: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("CamCycle")
                    .font(Theme.Typography.body.weight(.bold))
                    .foregroundStyle(palette.textPrimary)
                Text("Virtual camera")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(palette.textMuted)
            }
        }
        .padding(.horizontal, Theme.Spacing.s)
    }

    /// Up and down arrows walk the sections in sidebar order.
    private func move(_ direction: MoveCommandDirection) {
        switch direction {
        case .up:
            if let previous = windowState.section.previous { windowState.section = previous }
        case .down:
            if let next = windowState.section.next { windowState.section = next }
        default:
            break
        }
    }

    /// A dot on the section that needs a visit: red when other apps cannot
    /// see CamCycle, amber when one approval away or when a shortcut is not
    /// reaching CamCycle.
    private func attention(for section: AppSection) -> SidebarRow.Attention? {
        switch section {
        case .extensionStatus:
            switch model.extensionStatus {
            case .notInstalled, .disabled:
                return .init(tone: .danger, description: "needs attention")
            case .awaitingApproval:
                return .init(tone: .warning, description: "waiting on you")
            case .installed(_, let updateAvailable):
                return updateAvailable ? .init(tone: .warning, description: "update available") : nil
            case .unknown, .uninstalling, .working:
                return nil
            }
        case .shortcuts:
            return model.unavailableShortcuts.isEmpty
                ? nil : .init(tone: .warning, description: "some shortcuts are in use by other apps")
        default:
            return nil
        }
    }
}

private struct SidebarRow: View {
    @Environment(\.palette) private var palette

    struct Attention {
        let tone: BadgeTone
        /// Spoken after the section name, so VoiceOver says why the dot is there.
        let description: String
    }

    let section: AppSection
    let isSelected: Bool
    let attention: Attention?
    let select: () -> Void
    let move: (MoveCommandDirection) -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: section.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20)
                    .foregroundStyle(isSelected ? palette.textPrimary : palette.textMuted)
                Text(section.title)
                    .font(Theme.Typography.body.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: Theme.Spacing.s)
                if let attention {
                    Circle()
                        .fill(attention.tone.color(in: palette))
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                }
                Text("⌘\(section.commandKey)")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(palette.textMuted)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(SidebarRowStyle(isSelected: isSelected))
        .onMoveCommand(perform: move)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Command \(section.commandKey)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var accessibilityLabel: String {
        guard let attention else { return section.title }
        return "\(section.title), \(attention.description)"
    }
}

/// Coloured dot, two lines of status, and the two toggles that matter mid-call.
private struct SidebarFooter: View {
    @Environment(\.palette) private var palette

    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(alignment: .top, spacing: Theme.Spacing.s) {
                Circle()
                    .fill(status.tone.color(in: palette))
                    .frame(width: 8, height: 8)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(status.headline)
                        .font(Theme.Typography.secondary.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text(status.detail)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(palette.textMuted)
                        .lineLimit(1)
                    if model.isAutoSwitching, let next = model.nextAutoSwitchDate {
                        Countdown(until: next)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(palette.textMuted)
                    }
                }
            }
            HStack(spacing: Theme.Spacing.s) {
                IconButton(
                    symbol: model.isPaused ? "play.fill" : "pause.fill",
                    label: "\(model.isPaused ? "Resume" : "Pause") sharing, shortcut \(model.shortcutSpokenLabel(for: .togglePause))",
                    help: "\(model.isPaused ? "Resume" : "Pause") sharing (\(model.shortcutLabel(for: .togglePause))). Pausing releases every camera and screen.",
                    isOn: model.isPaused
                ) {
                    model.togglePause()
                }
                IconButton(
                    symbol: "hand.raised.fill",
                    label: "Be Right Back, shortcut \(model.shortcutSpokenLabel(for: .toggleBeRightBack))",
                    help: "Be Right Back (\(model.shortcutLabel(for: .toggleBeRightBack))). Sends your card; the sources stay on.",
                    isOn: model.isBeRightBack
                ) {
                    model.toggleBeRightBack()
                }
                Spacer()
            }
        }
        .padding(Theme.Spacing.m)
        .background(palette.rail, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Status: \(status.headline), \(status.detail)")
    }

    private struct Status {
        let headline: String
        let detail: String
        let tone: BadgeTone
    }

    private var status: Status {
        let extensionMissing: Bool
        switch model.extensionStatus {
        case .notInstalled, .disabled:
            extensionMissing = true
        case .unknown:
            extensionMissing = model.sinkState == .notFound
        default:
            extensionMissing = false
        }

        if model.isBeRightBack {
            return Status(
                headline: "Be Right Back",
                detail: model.isPaused ? "Sources released — card still going out" : "Sending your card",
                tone: .accent)
        }
        if model.isPaused {
            return Status(headline: "Paused", detail: "No source in use", tone: .neutral)
        }
        if extensionMissing {
            return Status(
                headline: "Extension not installed",
                detail: model.isPreviewActive ? "Preview only" : "Other apps can't see CamCycle yet",
                tone: .danger)
        }
        guard let source = model.selectedSource else {
            return Status(headline: "No source", detail: "Connect a camera or a display", tone: .neutral)
        }
        if model.isStandingBy {
            return Status(headline: "Standing by", detail: "Released until an app uses CamCycle", tone: .neutral)
        }
        let detail: String
        if model.sinkState == .connected {
            detail = model.isPreviewActive ? "\(model.pipelineStats.framesPerSecond) fps → CamCycle" : "Feeding CamCycle"
        } else {
            detail = "Not reaching other apps"
        }
        return Status(
            headline: "Live · \(source.displayName)", detail: detail,
            tone: model.sinkState == .connected ? .success : .warning)
    }
}

/// "Next switch in N s", ticking once a second only while shown.
struct Countdown: View {
    let until: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(until.timeIntervalSince(context.date).rounded(.up)))
            Text("Next switch in \(remaining) s")
                .monospacedDigit()
        }
    }
}
