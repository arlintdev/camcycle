import AVFoundation
import CoreGraphics
import CoreMedia

/// Chooses the camera format an overlay feed runs: the cheapest one that still
/// has a source pixel for every pixel of the inset it feeds.
///
/// An inset is at most 40 % of the frame wide — 512 px — and usually a
/// quarter, yet every overlay camera used to run at 1280×720 because that was
/// the one session preset guaranteed to keep a 16:9 field of view. Four to
/// nine times the pixels the inset can show were paid for on every overlay
/// frame: by the camera's encoder or USB link, by the decode or colour
/// conversion on the way in, and by the processor sampling them. Picking the
/// format explicitly keeps what the preset guaranteed — the aspect ratio, so
/// the field of view does not change, and the format's features, so a Center
/// Stage or Studio Light the user has on in Control Center is not silently
/// lost — while dropping the resolution to what the inset needs.
enum CaptureFormatChooser {

    /// The aspect ratio the 720p preset gave every overlay; a candidate must
    /// match it so a smaller format scales the same picture rather than
    /// cropping it. Two percent absorbs sizes like 424×240 that round oddly.
    private static let referenceAspect: Double = 16.0 / 9
    private static let aspectTolerance = 0.02

    /// What the reference preset asked of the camera; the features of the
    /// format that satisfies it are the ones a smaller format must keep.
    private static let referenceDimensions = CMVideoDimensions(width: 1280, height: 720)

    /// The source size an inset needs, in source pixels: its rendered size,
    /// swapped for a sideways layer because fill framing then maps the
    /// source's height across the inset's width. At this size or above, zoom 1
    /// fill never has to invent a pixel.
    static func requiredDimensions(insetSize: CGSize, rotation: Rotation) -> CMVideoDimensions {
        let width = Int32(insetSize.width.rounded(.up))
        let height = Int32(insetSize.height.rounded(.up))
        return rotation.isSideways
            ? CMVideoDimensions(width: height, height: width)
            : CMVideoDimensions(width: width, height: height)
    }

    /// The format `device` should run for an inset needing `minimum`, or nil
    /// when the device offers nothing 16:9 that can deliver `frameRate` — the
    /// caller then falls back to the session preset, as before.
    static func format(
        for device: AVCaptureDevice, minimum: CMVideoDimensions, frameRate: Int32
    ) -> AVCaptureDevice.Format? {
        let usable = device.formats.filter { format in
            format.mediaType == .video && hasReferenceAspect(format) && supports(frameRate: frameRate, format)
        }
        // Whatever the 720p preset would have run is the bar for features; the
        // largest usable format stands in when the camera has nothing that big.
        guard let reference = best(among: usable, atLeast: referenceDimensions) ?? largest(among: usable) else {
            return nil
        }
        let required = features(of: reference)
        let candidates = usable.filter { features(of: $0).isSuperset(of: required) }
        return best(among: candidates, atLeast: minimum) ?? reference
    }

    // MARK: Ranking

    /// The smallest format at least `minimum` in both dimensions; ties go to
    /// the pixel format the pipeline wants and then to the higher frame rate.
    private static func best(among formats: [AVCaptureDevice.Format], atLeast minimum: CMVideoDimensions)
        -> AVCaptureDevice.Format?
    {
        formats
            .filter { format in
                let size = dimensions(of: format)
                return size.width >= minimum.width && size.height >= minimum.height
            }
            .min { lhs, rhs in
                let (lhsSize, rhsSize) = (dimensions(of: lhs), dimensions(of: rhs))
                let (lhsArea, rhsArea) = (area(lhsSize), area(rhsSize))
                if lhsArea != rhsArea { return lhsArea < rhsArea }
                let (lhsRank, rhsRank) = (pixelFormatRank(of: lhs), pixelFormatRank(of: rhs))
                if lhsRank != rhsRank { return lhsRank < rhsRank }
                return maximumFrameRate(of: lhs) > maximumFrameRate(of: rhs)
            }
    }

    private static func largest(among formats: [AVCaptureDevice.Format]) -> AVCaptureDevice.Format? {
        formats.max { area(dimensions(of: $0)) < area(dimensions(of: $1)) }
    }

    /// Native 420v first — it is what the data output asks for, so nothing is
    /// converted on the way in — then the other uncompressed layouts, and
    /// compressed formats last because each frame must be decoded.
    private static func pixelFormatRank(of format: AVCaptureDevice.Format) -> Int {
        switch CMFormatDescriptionGetMediaSubType(format.formatDescription) {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: return 0
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: return 1
        case kCVPixelFormatType_422YpCbCr8, kCVPixelFormatType_422YpCbCr8_yuvs: return 2
        case kCMVideoCodecType_JPEG, kCMVideoCodecType_JPEG_OpenDML, kCMVideoCodecType_H264, kCMVideoCodecType_HEVC:
            return 4
        default: return 3
        }
    }

    // MARK: Format facts

    private static func dimensions(of format: AVCaptureDevice.Format) -> CMVideoDimensions {
        CMVideoFormatDescriptionGetDimensions(format.formatDescription)
    }

    private static func area(_ dimensions: CMVideoDimensions) -> Int {
        Int(dimensions.width) * Int(dimensions.height)
    }

    private static func hasReferenceAspect(_ format: AVCaptureDevice.Format) -> Bool {
        let size = dimensions(of: format)
        guard size.height > 0 else { return false }
        let aspect = Double(size.width) / Double(size.height)
        return abs(aspect - referenceAspect) / referenceAspect <= aspectTolerance
    }

    private static func supports(frameRate: Int32, _ format: AVCaptureDevice.Format) -> Bool {
        format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate + 0.001 >= Double(frameRate) }
    }

    private static func maximumFrameRate(of format: AVCaptureDevice.Format) -> Double {
        format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
    }

    /// The user-visible capabilities a format carries. These are switched on
    /// per device in Control Center and silently stop working on a format
    /// that lacks them, which a resolution change must never do by itself.
    private struct Features: OptionSet {
        let rawValue: Int
        static let centerStage = Features(rawValue: 1 << 0)
        static let portraitEffect = Features(rawValue: 1 << 1)
        static let studioLight = Features(rawValue: 1 << 2)
        static let reactions = Features(rawValue: 1 << 3)
    }

    private static func features(of format: AVCaptureDevice.Format) -> Features {
        var features: Features = []
        if format.isCenterStageSupported { features.insert(.centerStage) }
        if format.isPortraitEffectSupported { features.insert(.portraitEffect) }
        if format.isStudioLightSupported { features.insert(.studioLight) }
        if format.reactionEffectsSupported { features.insert(.reactions) }
        return features
    }
}
