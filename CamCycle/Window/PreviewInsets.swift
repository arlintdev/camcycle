import SwiftUI

/// Transparent handles over the preview, one per drawn overlay inset, that
/// turn a drag into a placement.
///
/// Each handle is exactly where the processor drew that inset: the same
/// `FrameGeometry` the render uses, mapped through the aspect-fit letterbox
/// with one y-flip, so grabbing the picture grabs the layer. Handles stack
/// in layer order — later on top — which is the order the processor
/// composites, so a drag on an overlap moves the layer that is visible
/// there. The handles only report hover and drag; the panel owns the cursor,
/// which is what keeps them from fighting the pan surface beneath.
struct PreviewInsets: View {

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ObservedObject var model: AppModel
    /// The aspect-fit video inside the panel; the stack is exactly this size.
    let videoSize: CGSize
    @Binding var hoveredInset: Int?
    @Binding var draggingInset: Int?

    /// In preview points, so the pull towards an edge feels the same at
    /// every window size; converted to output pixels per drag.
    private static let snapDistance: CGFloat = 8
    private static let outlineWidth: CGFloat = 1.5

    /// The inset's centre when the drag began, in output pixels. The drag's
    /// total translation is applied to it, so a drag never accumulates rounding.
    @State private var dragStart: CGPoint?
    @State private var lastDrop: Drop?

    private struct Drop {
        let normalized: CGPoint
        let snappedX: Bool
        let snappedY: Bool
    }

    private var output: CGRect { FrameProcessor.output }

    /// Output pixels per preview point.
    private var scale: CGFloat { output.width / videoSize.width }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.layers) { resolved in
                if resolved.layer.enabled, resolved.source?.isAvailable == true {
                    handle(for: resolved)
                }
            }
        }
        .frame(width: videoSize.width, height: videoSize.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
        // The panel unmounts the whole stack for Pause, Be Right Back and a
        // collapsed preview. A hover or drag in progress at that moment ends
        // without `onHover(false)` or `onEnded`, so the cursor inputs it wrote
        // are cleared here or they would pin the hand cursor.
        .onDisappear {
            hoveredInset = nil
            draggingInset = nil
        }
    }

    private func handle(for resolved: ResolvedLayer) -> some View {
        let index = resolved.index
        let layer = resolved.layer
        let rect = FrameGeometry.insetRect(layer: layer, safeArea: model.safeAreaRect, output: output)
        // CoreImage's y grows upward, SwiftUI's downward: the inset's top edge
        // in preview points is the distance from the frame's top to its maxY.
        let frame = CGRect(
            x: rect.minX / scale, y: (output.height - rect.maxY) / scale,
            width: rect.width / scale, height: rect.height / scale)
        let isDragging = draggingInset == index
        return Color.clear
            .contentShape(Rectangle())
            .overlay {
                if isDragging {
                    RoundedRectangle(cornerRadius: layer.cornerRadius / scale, style: .continuous)
                        .strokeBorder(palette.accent, lineWidth: Self.outlineWidth)
                        .transition(.opacity)
                }
            }
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
            .onHover { inside in
                if inside {
                    hoveredInset = index
                } else if hoveredInset == index {
                    hoveredInset = nil
                }
            }
            .gesture(dragGesture(index: index))
            .animation(Theme.motion(reduce: reduceMotion), value: isDragging)
            // One handle can go on its own: Auto-Switch lands on this layer's
            // source, or the camera unplugs or the window closes, mid-hover
            // or mid-drag. Only this
            // handle's state is reset so a drag on another inset is untouched;
            // `dragStart` is shared, so a drag cut short must not seed the next.
            .onDisappear {
                if hoveredInset == index { hoveredInset = nil }
                if draggingInset == index {
                    draggingInset = nil
                    dragStart = nil
                    lastDrop = nil
                }
            }
    }

    /// While dragging the placement is always free; on release a position
    /// that snapped on both axes is stored as the corner it landed on, so the
    /// picker names the corner rather than *Custom* for a spot that is one.
    private func dragGesture(index: Int) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard model.effects.layers.indices.contains(index) else { return }
                let layer = model.effects.layers[index]
                let safeArea = model.safeAreaRect
                let start: CGPoint
                if let dragStart {
                    start = dragStart
                } else {
                    start = FrameGeometry.insetCenter(
                        placement: layer.placement, sizeFraction: layer.sizeFraction, safeArea: safeArea,
                        output: output)
                    dragStart = start
                    draggingInset = index
                }
                let center = CGPoint(
                    x: start.x + value.translation.width * scale,
                    y: start.y - value.translation.height * scale)
                let dropped = FrameGeometry.droppedCenter(
                    center, sizeFraction: layer.sizeFraction, safeArea: safeArea, output: output,
                    snapDistance: Self.snapDistance * scale)
                lastDrop = Drop(normalized: dropped.normalized, snappedX: dropped.snappedX, snappedY: dropped.snappedY)
                model.setLayerPlacement(
                    .free(x: Double(dropped.normalized.x), y: Double(dropped.normalized.y)), at: index)
            }
            .onEnded { _ in
                defer {
                    dragStart = nil
                    lastDrop = nil
                    draggingInset = nil
                }
                guard let drop = lastDrop, drop.snappedX, drop.snappedY,
                    model.effects.layers.indices.contains(index)
                else { return }
                let layer = model.effects.layers[index]
                let safeArea = model.safeAreaRect
                let center = FrameGeometry.insetCenter(
                    placement: .free(x: Double(drop.normalized.x), y: Double(drop.normalized.y)),
                    sizeFraction: layer.sizeFraction, safeArea: safeArea, output: output)
                if let corner = FrameGeometry.corner(
                    atCenter: center, sizeFraction: layer.sizeFraction, safeArea: safeArea, output: output)
                {
                    model.setLayerPlacement(.corner(corner), at: index)
                }
            }
    }
}
