import CoreGraphics

/// The framing arithmetic, kept free of CoreImage so it can be checked with
/// plain numbers.
///
/// Coordinates are CoreImage's: origin bottom-left, y up. Pan is expressed as
/// a fraction of the travel available at the current zoom, so the visible
/// rectangle is inside the source by construction and nothing has to be
/// clamped at runtime — a clamp there would make a slider stall and then jump.
enum FrameGeometry {

    /// Maps a source image whose extent is `sourceExtent` into `output` under
    /// the preset: rotate, mirror, scale to fill (or fit), zoom, then pan.
    static func framing(sourceExtent: CGRect, preset: CameraPreset, output: CGRect) -> CGAffineTransform {
        let placement = Placement(sourceExtent: sourceExtent, preset: preset, output: output)
        var transform = placement.upright
        transform = transform.concatenating(CGAffineTransform(scaleX: placement.scale, y: placement.scale))
        transform = transform.concatenating(
            CGAffineTransform(translationX: placement.origin.x, y: placement.origin.y))
        return transform
    }

    /// Half the overflow per axis in output pixels; zero means no pan on that
    /// axis. A 4:3 camera in a 16:9 output has vertical travel even at 1×.
    static func panTravel(sourceExtent: CGRect, preset: CameraPreset, output: CGRect) -> CGSize {
        Placement(sourceExtent: sourceExtent, preset: preset, output: output).travel
    }

    /// True when the framed image covers `output` completely, so no backdrop
    /// is needed behind it.
    static func coversOutput(sourceExtent: CGRect, preset: CameraPreset, output: CGRect) -> Bool {
        let placement = Placement(sourceExtent: sourceExtent, preset: preset, output: output)
        let tolerance: CGFloat = 0.5
        return placement.scaledSize.width >= output.width - tolerance
            && placement.scaledSize.height >= output.height - tolerance
    }

    /// Where the picture-in-picture inset sits. Always 16:9 and never touching
    /// the edge, so a rounded corner reads as a card rather than a crop.
    static func insetRect(layout: OverlayLayout, output: CGRect, margin: CGFloat = 24) -> CGRect {
        let width = (output.width * CGFloat(layout.sizeFraction)).rounded()
        let height = (width * 9 / 16).rounded()
        let x: CGFloat
        let y: CGFloat
        switch layout.corner {
        case .topLeading, .bottomLeading:
            x = output.minX + margin
        case .topTrailing, .bottomTrailing:
            x = output.maxX - margin - width
        }
        switch layout.corner {
        case .topLeading, .topTrailing:
            y = output.maxY - margin - height
        case .bottomLeading, .bottomTrailing:
            y = output.minY + margin
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Bottom-left corner of a name tag of `tagSize` at `position`.
    static func tagOrigin(position: TagPosition, tagSize: CGSize, output: CGRect, margin: CGFloat = 32) -> CGPoint {
        let x: CGFloat
        switch position {
        case .topLeading, .bottomLeading:
            x = output.minX + margin
        case .bottomCenter:
            x = output.midX - tagSize.width / 2
        case .topTrailing, .bottomTrailing:
            x = output.maxX - margin - tagSize.width
        }
        let y: CGFloat
        switch position {
        case .topLeading, .topTrailing:
            y = output.maxY - margin - tagSize.height
        case .bottomLeading, .bottomCenter, .bottomTrailing:
            y = output.minY + margin
        }
        return CGPoint(x: x.rounded(), y: y.rounded())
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

        init(sourceExtent: CGRect, preset: CameraPreset, output: CGRect) {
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
            let base = preset.rotation.isSideways && preset.sidewaysFraming == .fit ? fitScale : fillScale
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
