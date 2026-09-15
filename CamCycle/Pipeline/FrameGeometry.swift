import CoreGraphics

/// The framing arithmetic, kept free of CoreImage so it can be checked with
/// plain numbers.
///
/// Coordinates are CoreImage's: origin bottom-left, y up. Pan is expressed as
/// a fraction of the travel available at the current zoom, so the visible
/// rectangle is inside the source by construction and nothing has to be
/// clamped at runtime — a clamp there would make a slider stall and then jump.
enum FrameGeometry {

    /// The rectangle the camera picture is framed into and whether the whole
    /// picture must fit inside it. The full frame, filled, unless fit mode is
    /// on; then the safe area, fitted. Both the processor and the pan sliders
    /// derive their geometry from this, so a drag on the preview moves the
    /// picture by exactly the amount the processor will.
    static func pictureFrame(framing: Framing, output: CGRect) -> (rect: CGRect, fitsWhole: Bool) {
        guard framing.isFitActive else { return (output, false) }
        return (framing.safeArea.rect(in: output), true)
    }

    /// Maps a source image whose extent is `sourceExtent` into `output` under
    /// the preset: rotate, mirror, scale to fill (or fit), zoom, then pan.
    /// `fitsWhole` makes the base scale a fit regardless of rotation, for the
    /// safe-area fit mode; zoom and pan still apply on top of it.
    static func framing(
        sourceExtent: CGRect, preset: CameraPreset, output: CGRect, fitsWhole: Bool = false
    ) -> CGAffineTransform {
        let placement = Placement(sourceExtent: sourceExtent, preset: preset, output: output, fitsWhole: fitsWhole)
        var transform = placement.upright
        transform = transform.concatenating(CGAffineTransform(scaleX: placement.scale, y: placement.scale))
        transform = transform.concatenating(
            CGAffineTransform(translationX: placement.origin.x, y: placement.origin.y))
        return transform
    }

    /// Half the overflow per axis in output pixels; zero means no pan on that
    /// axis. A 4:3 camera in a 16:9 output has vertical travel even at 1×.
    static func panTravel(
        sourceExtent: CGRect, preset: CameraPreset, output: CGRect, fitsWhole: Bool = false
    ) -> CGSize {
        Placement(sourceExtent: sourceExtent, preset: preset, output: output, fitsWhole: fitsWhole).travel
    }

    /// True when the framed image covers `output` completely, so no backdrop
    /// is needed behind it.
    static func coversOutput(
        sourceExtent: CGRect, preset: CameraPreset, output: CGRect, fitsWhole: Bool = false
    ) -> Bool {
        let placement = Placement(sourceExtent: sourceExtent, preset: preset, output: output, fitsWhole: fitsWhole)
        let tolerance: CGFloat = 0.5
        return placement.scaledSize.width >= output.width - tolerance
            && placement.scaledSize.height >= output.height - tolerance
    }

    // MARK: Overlay insets

    /// Where a layer's inset sits, in output pixels: a corner anchor with the
    /// scaled margin, or a free centre clamped so the inset stays inside
    /// `safeArea`. Always 16:9, sized as a fraction of the safe rectangle's
    /// width, and never touching its edge, so a rounded corner reads as a card
    /// rather than a crop. With the safe area equal to `output` a corner
    /// placement is identical to anchoring to the frame.
    static func insetRect(layer: OverlayLayer, safeArea: CGRect, output: CGRect, margin: CGFloat = 24) -> CGRect {
        let space = InsetSpace(sizeFraction: layer.sizeFraction, safeArea: safeArea, output: output, margin: margin)
        return space.rect(center: space.center(of: layer.placement))
    }

    /// The inset's centre in output pixels for a placement, inside the travel
    /// rectangle. This is what a drag starts from.
    static func insetCenter(
        placement: LayerPlacement, sizeFraction: Double, safeArea: CGRect, output: CGRect, margin: CGFloat = 24
    ) -> CGPoint {
        InsetSpace(sizeFraction: sizeFraction, safeArea: safeArea, output: output, margin: margin).center(of: placement)
    }

    /// A corner's centre as a normalised top-down point — what `.free` would
    /// store for the same spot, so a nudge can start from a corner.
    static func normalizedCenter(
        of corner: Corner, sizeFraction: Double, safeArea: CGRect, output: CGRect, margin: CGFloat = 24
    ) -> CGPoint {
        let space = InsetSpace(sizeFraction: sizeFraction, safeArea: safeArea, output: output, margin: margin)
        return space.toNormalized(pixels: space.center(of: corner))
    }

    /// A normalised top-down centre pulled inside the travel rectangle. The
    /// clamp happens in normalised units against bounds derived once from the
    /// pixel travel, which makes it exactly idempotent: a value it produced is
    /// returned unchanged, so a stored placement never drifts on load → save.
    static func clampedNormalizedCenter(
        _ center: CGPoint, sizeFraction: Double, safeArea: CGRect, output: CGRect, margin: CGFloat = 24
    ) -> CGPoint {
        InsetSpace(sizeFraction: sizeFraction, safeArea: safeArea, output: output, margin: margin).clamped(normalized: center)
    }

    /// A dragged centre in output pixels → clamped, snapped to the travel
    /// rectangle's edges within `snapDistance`, and reported as normalised
    /// along with which axes snapped. Snapping runs after clamping, so it can
    /// only ever move the centre onto an edge the clamp already allows.
    static func droppedCenter(
        _ center: CGPoint, sizeFraction: Double, safeArea: CGRect, output: CGRect, snapDistance: CGFloat,
        margin: CGFloat = 24
    ) -> (normalized: CGPoint, snappedX: Bool, snappedY: Bool) {
        let space = InsetSpace(sizeFraction: sizeFraction, safeArea: safeArea, output: output, margin: margin)
        let clamped = space.clamped(pixels: center)
        let x = snap(clamped.x, toEdgeOf: space.travelX, within: snapDistance)
        let y = snap(clamped.y, toEdgeOf: space.travelY, within: snapDistance)
        return (space.toNormalized(pixels: CGPoint(x: x.value, y: y.value)), x.snapped, y.snapped)
    }

    /// The corner whose anchor is `center` (output pixels), if any — the
    /// drop-on-corner rule. Half a pixel of tolerance absorbs the round trip
    /// through normalised coordinates; a centre snapped on both axes is on an
    /// anchor by construction, so the tolerance never names the wrong one.
    static func corner(
        atCenter center: CGPoint, sizeFraction: Double, safeArea: CGRect, output: CGRect, margin: CGFloat = 24
    ) -> Corner? {
        let space = InsetSpace(sizeFraction: sizeFraction, safeArea: safeArea, output: output, margin: margin)
        let tolerance: CGFloat = 0.5
        return Corner.allCases.first { corner in
            let anchor = space.center(of: corner)
            return abs(anchor.x - center.x) < tolerance && abs(anchor.y - center.y) < tolerance
        }
    }

    private static func snap(
        _ value: CGFloat, toEdgeOf range: ClosedRange<CGFloat>, within distance: CGFloat
    ) -> (value: CGFloat, snapped: Bool) {
        if abs(value - range.lowerBound) <= distance { return (range.lowerBound, true) }
        if abs(value - range.upperBound) <= distance { return (range.upperBound, true) }
        return (value, false)
    }

    /// Bottom-left corner of a name tag of `tagSize` at `position`, anchored
    /// to `safeArea` with the same proportional margin as the inset.
    static func tagOrigin(
        position: TagPosition, tagSize: CGSize, safeArea: CGRect, output: CGRect, margin: CGFloat = 32
    ) -> CGPoint {
        let margin = scaledMargin(margin, safeArea: safeArea, output: output)
        let x: CGFloat
        switch position {
        case .topLeading, .bottomLeading:
            x = safeArea.minX + margin
        case .bottomCenter:
            x = safeArea.midX - tagSize.width / 2
        case .topTrailing, .bottomTrailing:
            x = safeArea.maxX - margin - tagSize.width
        }
        let y: CGFloat
        switch position {
        case .topLeading, .topTrailing:
            y = safeArea.maxY - margin - tagSize.height
        case .bottomLeading, .bottomCenter, .bottomTrailing:
            y = safeArea.minY + margin
        }
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    /// A frame-space margin shrunk in proportion to the safe area's width, so
    /// a layout inside a square looks like the widescreen layout scaled down
    /// rather than one with oversized gaps. Unchanged when the two are equal.
    private static func scaledMargin(_ margin: CGFloat, safeArea: CGRect, output: CGRect) -> CGFloat {
        guard output.width > 0, safeArea.width != output.width else { return margin }
        return (margin * safeArea.width / output.width).rounded()
    }

    // MARK: Shared derivation

    /// Every quantity the inset functions need, derived once from the same
    /// inputs so a rect, its centre, the clamp and the snap cannot disagree.
    /// Pixels are CoreImage's (y up); normalised centres are top-down.
    private struct InsetSpace {
        let safeArea: CGRect
        let size: CGSize
        /// Where the inset's centre may be, in output pixels, per axis. A
        /// single value on an axis when the inset cannot fit: it is centred
        /// rather than pushed out. Ranges rather than a `CGRect` because a
        /// rect's `maxX` is `minX + width`, which is not always the bound it
        /// was built from, and the clamp below must be exact.
        let travelX: ClosedRange<CGFloat>
        let travelY: ClosedRange<CGFloat>
        /// The travel in normalised top-down units, so a normalised clamp is
        /// exactly idempotent rather than a round trip through pixels.
        let normalizedX: ClosedRange<CGFloat>
        let normalizedY: ClosedRange<CGFloat>

        init(sizeFraction: Double, safeArea: CGRect, output: CGRect, margin: CGFloat) {
            let margin = FrameGeometry.scaledMargin(margin, safeArea: safeArea, output: output)
            let width = (safeArea.width * CGFloat(sizeFraction)).rounded()
            let height = (width * 9 / 16).rounded()
            self.safeArea = safeArea
            size = CGSize(width: width, height: height)

            var minX = safeArea.minX + margin + width / 2
            var maxX = safeArea.maxX - margin - width / 2
            if maxX < minX {
                minX = safeArea.midX
                maxX = minX
            }
            var minY = safeArea.minY + margin + height / 2
            var maxY = safeArea.maxY - margin - height / 2
            if maxY < minY {
                minY = safeArea.midY
                maxY = minY
            }
            travelX = minX...maxX
            travelY = minY...maxY

            // Top-down: the lowest normalised y is the highest pixel y.
            let low = Self.normalized(CGPoint(x: minX, y: maxY), in: safeArea)
            let high = Self.normalized(CGPoint(x: maxX, y: minY), in: safeArea)
            normalizedX = low.x...high.x
            normalizedY = low.y...high.y
        }

        /// The corner anchors sit on the travel rectangle's corners, which is
        /// what makes them the 2.2 positions exactly.
        func center(of corner: Corner) -> CGPoint {
            switch corner {
            case .topLeading: return CGPoint(x: travelX.lowerBound, y: travelY.upperBound)
            case .topTrailing: return CGPoint(x: travelX.upperBound, y: travelY.upperBound)
            case .bottomLeading: return CGPoint(x: travelX.lowerBound, y: travelY.lowerBound)
            case .bottomTrailing: return CGPoint(x: travelX.upperBound, y: travelY.lowerBound)
            }
        }

        func center(of placement: LayerPlacement) -> CGPoint {
            switch placement {
            case .corner(let corner):
                return center(of: corner)
            case .free(let x, let y):
                return toPixels(normalized: clamped(normalized: CGPoint(x: x, y: y)))
            }
        }

        func toPixels(normalized point: CGPoint) -> CGPoint {
            CGPoint(x: safeArea.minX + point.x * safeArea.width, y: safeArea.maxY - point.y * safeArea.height)
        }

        func toNormalized(pixels point: CGPoint) -> CGPoint {
            Self.normalized(point, in: safeArea)
        }

        func clamped(pixels point: CGPoint) -> CGPoint {
            CGPoint(x: point.x.clamped(to: travelX), y: point.y.clamped(to: travelY))
        }

        func clamped(normalized point: CGPoint) -> CGPoint {
            CGPoint(x: point.x.clamped(to: normalizedX), y: point.y.clamped(to: normalizedY))
        }

        /// Rounded to whole pixels so the mask and ring, rasterised at this
        /// size, land on pixel boundaries.
        func rect(center: CGPoint) -> CGRect {
            CGRect(
                x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded(),
                width: size.width, height: size.height)
        }

        private static func normalized(_ point: CGPoint, in safeArea: CGRect) -> CGPoint {
            CGPoint(x: (point.x - safeArea.minX) / safeArea.width, y: (safeArea.maxY - point.y) / safeArea.height)
        }
    }


    /// Every quantity the public functions need, derived once from the same
    /// inputs so `framing`, `panTravel` and `coversOutput` cannot disagree.
    private struct Placement {
        /// Rotation and mirror, with the result's origin moved back to (0, 0).
        let upright: CGAffineTransform
        let scale: CGFloat
        let scaledSize: CGSize
        let travel: CGSize
        let origin: CGPoint

        init(sourceExtent: CGRect, preset: CameraPreset, output: CGRect, fitsWhole: Bool) {
            // Rotate about the origin, then slide the rotated extent back so
            // its own origin is (0, 0). Deriving the slide from the rotated
            // rectangle keeps this right for any angle and any source origin.
            let toOrigin = CGAffineTransform(translationX: -sourceExtent.minX, y: -sourceExtent.minY)
            let rotation = toOrigin.concatenating(CGAffineTransform(rotationAngle: preset.rotation.radians))
            let rotated = sourceExtent.applying(rotation)
            var upright = rotation.concatenating(
                CGAffineTransform(translationX: -rotated.minX, y: -rotated.minY))
            let rotatedSize = CGSize(width: rotated.width, height: rotated.height)

            // Mirror in the rotated frame, so "mirror" always flips what the
            // viewer sees left-to-right whatever the rotation.
            if preset.isMirrored {
                upright = upright.concatenating(CGAffineTransform(scaleX: -1, y: 1))
                upright = upright.concatenating(CGAffineTransform(translationX: rotatedSize.width, y: 0))
            }

            let fillScale = max(output.width / rotatedSize.width, output.height / rotatedSize.height)
            let fitScale = min(output.width / rotatedSize.width, output.height / rotatedSize.height)
            let fits = fitsWhole || (preset.rotation.isSideways && preset.sidewaysFraming == .fit)
            let base = fits ? fitScale : fillScale
            let scale = base * CGFloat(preset.zoom)
            let scaled = CGSize(width: rotatedSize.width * scale, height: rotatedSize.height * scale)
            let travel = CGSize(
                width: max(0, (scaled.width - output.width) / 2),
                height: max(0, (scaled.height - output.height) / 2))

            self.upright = upright
            self.scale = scale
            scaledSize = scaled
            self.travel = travel
            origin = CGPoint(
                x: output.minX + (output.width - scaled.width) / 2 - CGFloat(preset.panX) * travel.width,
                y: output.minY + (output.height - scaled.height) / 2 - CGFloat(preset.panY) * travel.height)
        }
    }
}
