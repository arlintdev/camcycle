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

    /// Where the picture-in-picture inset sits: anchored to a corner of
    /// `safeArea`, sized as a fraction of its width. Always 16:9 and never
    /// touching the edge, so a rounded corner reads as a card rather than a
    /// crop. The margin scales with the safe area so the inset keeps its
    /// proportions whatever the consumer shows; with the safe area equal to
    /// `output` the result is identical to anchoring to the frame.
    static func insetRect(
        layout: OverlayLayout, safeArea: CGRect, output: CGRect, margin: CGFloat = 24
    ) -> CGRect {
        let margin = scaledMargin(margin, safeArea: safeArea, output: output)
        let width = (safeArea.width * CGFloat(layout.sizeFraction)).rounded()
        let height = (width * 9 / 16).rounded()
        let x: CGFloat
        let y: CGFloat
        switch layout.corner {
        case .topLeading, .bottomLeading:
            x = safeArea.minX + margin
        case .topTrailing, .bottomTrailing:
            x = safeArea.maxX - margin - width
        }
        switch layout.corner {
        case .topLeading, .topTrailing:
            y = safeArea.maxY - margin - height
        case .bottomLeading, .bottomTrailing:
            y = safeArea.minY + margin
        }
        return CGRect(x: x, y: y, width: width, height: height)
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
