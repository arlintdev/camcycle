import AVFoundation
import SwiftUI

/// The outgoing frame, exactly as other apps receive it, with its state
/// around it.
///
/// Pinned under the header on every pane: editing an effect without seeing
/// the output is the failure mode of every camera tool. The layer view stays
/// mounted while collapsed — only its height and opacity change — so the
/// display layer is never handed from one `NSView` to another.
///
/// Two drags live on the video. A drag that starts inside an overlay inset
/// moves that layer; a drag anywhere else pans the zoomed picture. The inset
/// handles sit above the pan surface, so "pan only when the pointer is not
/// over an inset" is hit-testing order rather than a rule. Both surfaces
/// only report hover and drag; the panel derives one cursor from those
/// reports, which is what stops the two from fighting as the pointer
/// crosses between them.
///
/// With a safe area set, a guide over the video shows what a cropping app
/// will keep. It is window chrome, drawn here and never into the frame.
struct PreviewPanel: View {

    @ObservedObject var model: AppModel
    @ObservedObject var windowState: WindowState
    let availableSize: CGSize

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The pan when a drag began; the drag's total translation is applied to
    /// it, so a drag never accumulates rounding.
    @State private var panAtDragStart: (x: Double, y: Double)?

    // Cursor inputs. The surfaces write these and nothing else; `cursor`
    // below is the one place they are turned into an `NSCursor`.
    @State private var panHovering = false
    @State private var panDragging = false
    @State private var hoveredInset: Int?
    @State private var draggingInset: Int?

    var body: some View {
        let collapsed = windowState.previewCollapsed
        let travel = model.panTravel
        let interactive = !collapsed && !model.isPaused && !model.isBeRightBack
        let canPan = interactive && (travel.width > 0.5 || travel.height > 0.5)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Theme.Radius.preview, style: .continuous)
                .fill(collapsed ? palette.card : palette.previewBackground)

            PreviewLayerView(layer: model.previewLayer)
                .opacity(collapsed ? 0 : 1)
                .allowsHitTesting(false)
                .accessibilityLabel("Live preview of the outgoing video")
                .accessibilityValue(accessibilityValue)
                .accessibilityHint(
                    dragHint(
                        canPan: canPan,
                        hasInsets: interactive
                            && model.layers.contains { $0.layer.enabled && $0.source?.isAvailable == true }))

            if !collapsed, !model.isPaused, model.effects.framing.guideIsVisible {
                SafeAreaGuide(safeArea: model.effects.framing.safeArea, videoSize: videoSize)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            if canPan {
                panSurface(travel: travel)
            }

            if interactive {
                PreviewInsets(
                    model: model, videoSize: videoSize, hoveredInset: $hoveredInset, draggingInset: $draggingInset)
            }

            if collapsed {
                collapsedStrip
            } else {
                expandedChrome
            }
        }
        .frame(height: collapsed ? Theme.Layout.collapsedPreviewHeight : expandedHeight)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.preview, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.preview, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 1))
        .animation(Theme.motion(reduce: reduceMotion), value: collapsed)
        .onChange(of: cursor(canPan: canPan)) { _, cursor in cursor.nsCursor.set() }
    }

    /// 16:9 for the width on offer, but never more than 40 % of the window and
    /// never so small that the picture stops being useful.
    private var expandedHeight: CGFloat {
        max(Theme.Layout.minimumPreviewHeight, min(panelWidth * 9 / 16, availableSize.height * 0.4))
    }

    private var panelWidth: CGFloat {
        availableSize.width - Theme.Spacing.xl * 2
    }

    /// Where the video actually sits inside the panel: aspect-fit 16:9, as the
    /// layer's `resizeAspect` gravity draws it.
    private var videoSize: CGSize {
        let width = min(panelWidth, expandedHeight * 16 / 9)
        return CGSize(width: width, height: width * 9 / 16)
    }

    // MARK: Cursor

    private enum Cursor: Equatable {
        case arrow, openHand, closedHand

        var nsCursor: NSCursor {
            switch self {
            case .arrow: return .arrow
            case .openHand: return .openHand
            case .closedHand: return .closedHand
            }
        }
    }

    /// Closed hand while either drag is under way, open hand over anything
    /// that can be dragged, arrow otherwise. An inset is draggable whether or
    /// not the picture can pan.
    private func cursor(canPan: Bool) -> Cursor {
        if draggingInset != nil || panDragging { return .closedHand }
        if hoveredInset != nil || (canPan && panHovering) { return .openHand }
        return .arrow
    }

    private func dragHint(canPan: Bool, hasInsets: Bool) -> String {
        switch (canPan, hasInsets) {
        case (true, true): return "Drag an overlay to move it; drag elsewhere to pan the zoomed picture"
        case (true, false): return "Drag to pan the zoomed picture"
        case (false, true): return "Drag an overlay to move it"
        case (false, false): return ""
        }
    }

    // MARK: Drag to pan

    /// A transparent surface over the video that turns drags into pan. Sits
    /// under the inset handles and the chrome, so an inset takes its own drag
    /// and the badges and the bottom bar still take clicks.
    private func panSurface(travel: CGSize) -> some View {
        let size = videoSize
        // Output pixels per preview point.
        let scale = FrameProcessor.output.width / size.width
        // Hover and drag are attached to the video-sized surface itself, then
        // that surface is centred in the panel, so the letterbox bars (when
        // the height is clamped) neither pan nor change the cursor.
        return Color.clear
            .contentShape(Rectangle())
            .onHover { panHovering = $0 }
            // A surface removed under the pointer — Pause or Be Right Back by
            // hotkey, zoom back to 1× — gets neither `onHover(false)` nor the
            // gesture's `onEnded`, and a stale input would pin the hand cursor.
            .onDisappear {
                panHovering = false
                panDragging = false
                panAtDragStart = nil
            }
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        let start = panAtDragStart ?? (model.effects.camera.panX, model.effects.camera.panY)
                        if panAtDragStart == nil {
                            panAtDragStart = start
                            panDragging = true
                        }
                        // Dragging the picture right reveals more of the left,
                        // which is a lower `panX`; dragging it down reveals more
                        // of the top, which is a higher `panY`.
                        let deltaX = travel.width > 0.5 ? Double(value.translation.width * scale / travel.width) : 0
                        let deltaY = travel.height > 0.5 ? Double(value.translation.height * scale / travel.height) : 0
                        model.updateEffects { settings in
                            settings.camera.panX = start.x - deltaX
                            settings.camera.panY = start.y + deltaY
                        }
                    }
                    .onEnded { _ in
                        panAtDragStart = nil
                        panDragging = false
                    }
            )
            .frame(width: size.width, height: size.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
    }

    // MARK: State

    private enum Presentation {
        case noSource, paused, beRightBack, noFrames, live(Int)
    }

    private var state: Presentation {
        if model.isBeRightBack { return .beRightBack }
        if model.isPaused { return .paused }
        guard model.selectedSource != nil else { return .noSource }
        let stats = model.pipelineStats
        if model.isPreviewActive, stats.lastFrameAge.isFinite, stats.lastFrameAge > 2 {
            return .noFrames
        }
        return .live(stats.framesPerSecond)
    }

    private var badge: some View {
        Group {
            switch state {
            case .noSource:
                PillBadge(text: "No source", tone: .neutral, dot: true)
            case .paused:
                PillBadge(text: "PAUSED", tone: .neutral, dot: true)
            case .beRightBack:
                PillBadge(text: model.isPaused ? "BRB · PAUSED" : "BRB", tone: .accent, dot: true)
            case .noFrames:
                PillBadge(text: "No frames", tone: .warning, dot: true)
                    .help(liveHelp.isEmpty ? "Nothing has arrived from the source for a few seconds." : liveHelp)
            case .live(let fps):
                PillBadge(
                    text: model.isPreviewActive ? "LIVE · \(fps) fps" : "LIVE", tone: .success, dot: true
                )
                .help(liveHelp)
            }
        }
    }

    /// A screen main source keeps its last frame going out at 30 fps even
    /// when its stream has stopped, so the badge alone cannot tell; its help
    /// carries the permission or stream state the row shows. A stream that
    /// never started holds no frame and reads *No frames* instead, whose
    /// help gives the same reason. Empty — no tooltip — for a camera or a
    /// running stream.
    private var liveHelp: String {
        guard let source = model.selectedSource, source.isScreen else { return "" }
        return model.availabilityNote(for: source) ?? model.screenFeedDescription(for: .main) ?? ""
    }

    /// The preview-side half of "the state says so": a layer that is not
    /// drawing is named here, and its row on Preview & Sources explains how
    /// to bring it back. The help names the cause: a layer stays disabled
    /// after the main source has moved on, and a 2.2 overlay that was
    /// switched off migrates disabled, so "its source is the main source" is
    /// only true while it is.
    private var disabledLayerChips: some View {
        ForEach(model.layers.filter { !$0.layer.enabled }) { resolved in
            PillBadge(text: "Overlay \(resolved.index + 1) off", tone: .neutral, dot: true)
                .help(
                    model.mainSourceID == resolved.layer.sourceID
                        ? "Its source is the main source. Choose Overlay on that source's row to turn it back on."
                        : "Turned off. Choose Overlay on its source's row to turn it back on.")
        }
    }

    private var accessibilityValue: String {
        switch state {
        case .noSource: return "no source connected"
        case .paused: return "paused, cameras and screens released"
        case .beRightBack: return "showing the Be Right Back card"
        case .noFrames: return "no frames arriving from the source"
        case .live(let fps): return "\(fps) frames per second, live"
        }
    }

    // MARK: Chrome

    private var expandedChrome: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: Theme.Spacing.s) {
                badge
                disabledLayerChips
                Spacer()
                if model.sinkState != .connected {
                    Button {
                        windowState.section = .extensionStatus
                    } label: {
                        PillBadge(text: "Not reaching other apps", tone: .warning, dot: true)
                    }
                    .buttonStyle(.plain)
                    .help("The camera extension is not receiving video. Click for details.")
                }
            }
            .padding(Theme.Spacing.m)

            Spacer()

            if model.isPaused, !model.isBeRightBack {
                pausedCard
                Spacer()
            }

            bottomBar
        }
    }

    private var pausedCard: some View {
        VStack(spacing: Theme.Spacing.m) {
            Text("Paused — cameras and screens released")
                .font(Theme.Typography.cardTitle)
                .foregroundStyle(palette.textPrimary)
            Text("Other apps see the CamCycle placeholder card until you resume.")
                .font(Theme.Typography.secondary)
                .foregroundStyle(palette.textSecondary)
            Button("Resume") { model.setPaused(false) }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
        .padding(Theme.Spacing.xl)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .frame(maxWidth: .infinity)
    }

    /// The gradient behind the bar is decoration: it does not take hits, so a
    /// drag that starts on an inset under the bar still moves the inset. The
    /// controls and the source name keep theirs.
    private var bottomBar: some View {
        HStack(spacing: Theme.Spacing.s) {
            Text(model.selectedSource?.displayName ?? "No source")
                .font(Theme.Typography.secondary.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.9))
                .lineLimit(1)
            Spacer()
            quickAction(
                symbol: model.isPaused ? "play.fill" : "pause.fill",
                label: model.isPaused ? "Resume sharing" : "Pause sharing",
                shortcut: .togglePause, isOn: model.isPaused
            ) { model.togglePause() }
            quickAction(
                symbol: "hand.raised.fill", label: "Be Right Back",
                shortcut: .toggleBeRightBack, isOn: model.isBeRightBack
            ) { model.toggleBeRightBack() }
            quickAction(
                symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right.fill", label: "Mirror image",
                shortcut: nil, isOn: model.isMirrored
            ) { model.toggleMirror() }
            quickAction(
                symbol: "person.and.background.dotted", label: "Background blur",
                shortcut: nil, isOn: model.effects.blur.enabled
            ) { model.updateEffects { $0.blur.enabled.toggle() } }
            IconButton(
                symbol: "chevron.up", label: "Collapse preview", help: "Collapse the preview (⌥⌘P)"
            ) { windowState.previewCollapsed = true }
        }
        .padding(Theme.Spacing.m)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0), Color.black.opacity(0.65)], startPoint: .top, endPoint: .bottom
            )
            .allowsHitTesting(false))
    }

    private func quickAction(
        symbol: String, label: String, shortcut: ShortcutAction?, isOn: Bool, action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 4) {
            IconButton(
                symbol: symbol,
                label: shortcut.map { "\(label), shortcut \(model.shortcutSpokenLabel(for: $0))" } ?? label,
                help: shortcut.map { "\(label) (\(model.shortcutLabel(for: $0)))" } ?? label,
                isOn: isOn, action: action)
            if let shortcut {
                KbdChip(model.shortcutLabel(for: shortcut))
                    .accessibilityHidden(true)
            }
        }
    }

    private var collapsedStrip: some View {
        HStack(spacing: Theme.Spacing.m) {
            badge
            Text(model.selectedSource?.displayName ?? "No source")
                .font(Theme.Typography.secondary)
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
            Spacer()
            IconButton(
                symbol: "chevron.down", label: "Expand preview", help: "Show the preview (⌥⌘P)", size: 24
            ) { windowState.previewCollapsed = false }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .frame(height: Theme.Layout.collapsedPreviewHeight)
    }
}

/// The safe-area guide: the rest of the picture dimmed, the safe rectangle
/// outlined in the accent, and a label naming what it stands for.
///
/// Drawn by the window over the video and nowhere else — it never enters
/// the processor, so the outgoing frame is untouched. Sized to the video
/// (aspect-fit inside the panel) so the rectangle lands on the same pixels
/// the processor anchors to; the safe area is centred, so no y-flip between
/// CoreImage's and SwiftUI's coordinates is needed.
private struct SafeAreaGuide: View {
    @Environment(\.palette) private var palette

    let safeArea: SafeArea
    let videoSize: CGSize

    private static let cornerRadius: CGFloat = 2
    private static let lineWidth: CGFloat = 1.5
    private static let dimming: Double = 0.35

    var body: some View {
        let video = CGRect(origin: .zero, size: videoSize)
        let safe = safeArea.rect(in: video)
        ZStack(alignment: .topLeading) {
            // Even-odd fill: the whole video minus the safe rectangle.
            Path { path in
                path.addRect(video)
                path.addRoundedRect(
                    in: safe, cornerSize: CGSize(width: Self.cornerRadius, height: Self.cornerRadius))
            }
            .fill(Color.black.opacity(Self.dimming), style: FillStyle(eoFill: true))

            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(palette.accent, lineWidth: Self.lineWidth)
                .frame(width: safe.width, height: safe.height)
                .offset(x: safe.minX, y: safe.minY)

            // Centred along the safe rect's top edge: the LIVE badge owns the
            // top-left, the "Not reaching other apps" chip the panel's
            // top-right (layered above this guide), and the bottom bar both
            // lower corners. The centre is the one spot in that band neither
            // badge can reach at any width the window allows.
            Text(safeArea.guideLabel)
                .font(Theme.Typography.caption.weight(.semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(palette.accent, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .frame(width: safe.width, alignment: .center)
                .offset(x: safe.minX, y: safe.minY + Theme.Spacing.s)
        }
        .frame(width: videoSize.width, height: videoSize.height)
    }
}

/// Hosts the relay's display layer. Layer-hosting, so AppKit keeps the
/// layer's frame equal to the view's bounds; the renderer does the rest.
struct PreviewLayerView: NSViewRepresentable {
    let layer: AVSampleBufferDisplayLayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        layer.cornerRadius = Theme.Radius.preview
        layer.masksToBounds = true
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
