import CoreImage
import CoreImage.CIFilterBuiltins
import CoreMedia
import CoreVideo
import Foundation
import os
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "processor")
private let signposter = OSSignposter(subsystem: CamCycleConstants.appBundleIdentifier, category: "processor")

/// A frame from any source, stamped with the host time it arrived and with
/// the source it came from: a slot's previous source keeps delivering until
/// its session has reconfigured, and those frames must not be drawn as the
/// new layer. `isHeld` is the one difference between kinds the pipeline
/// cares about: a camera frame goes stale after a second, because a quiet
/// camera has stopped; a screen frame is the screen until the next one,
/// because a quiet screen has merely not changed.
struct SourceFrame {
    let buffer: CVPixelBuffer
    let sourceID: SourceID
    let hostTime: CMTime
    let isHeld: Bool
}

/// A person mask from Vision, with the one before it for temporal smoothing.
struct MaskSample {
    let current: CVPixelBuffer
    let previous: CVPixelBuffer?
    let capturedAt: CMTime
    let size: CGSize
}

/// Everything one render reads, gathered before it starts so the frame is a
/// pure function of its inputs.
struct FrameInput {
    let source: CVPixelBuffer
    /// One entry per layer slot, the slot's latest frame or nil. The layers
    /// are combined latest-per-layer with no sync between them.
    let overlays: [SourceFrame?]
    let mask: MaskSample?
    let now: CMTime
}

/// One rendered frame with the split the health counters want: how long the
/// CoreImage graph took to build on the CPU before the draw began. The draw
/// is the remainder of the caller's own measurement of `render`.
struct RenderedFrame {
    let buffer: CVPixelBuffer
    let graphNanoseconds: UInt64
}

/// The effects chain: camera frame in, 1280×720 420v frame out.
///
/// Confined to the processing queue and therefore free of locks. One
/// `CIContext`, filters reused across frames, artwork rasterised only when its
/// settings change and pooled output buffers, so the per-frame heap traffic is
/// the `CIImage` graph and nothing else. Every stage is skipped outright when
/// its settings are identity, which makes the default chain the same single
/// scale-and-render that 1.8 shipped.
final class FrameProcessor {

    /// The virtual camera's one format, as a CoreImage rect.
    static let output = EffectSettings.outputRect

    /// A mask older than this is a person who has moved; better an unblurred
    /// frame than a blur that cuts through them.
    private static let maskStaleness: TimeInterval = 2
    /// A camera overlay frame older than this means the camera stopped
    /// delivering; the inset disappears rather than freezing. Held (screen)
    /// frames are exempt.
    private static let overlayStaleness: TimeInterval = 1

    /// The RGB space frames are matched into before CoreImage applies the
    /// YCbCr matrix. BT.709 rather than sRGB: the two share primaries but not
    /// transfer curves, and the buffer is tagged 709, so this is the one space
    /// that makes the tag true.
    private static let outputColorSpace = CGColorSpace(name: CGColorSpace.itur_709)

    private let ciContext = CIContext(options: [.cacheIntermediates: false, .name: "CamCycle.pipeline"])
    private let pool: PixelBufferPool?
    private let black = CIImage(color: CIColor.black)

    private let colorControls = CIFilter.colorControls()
    private let temperatureAndTint = CIFilter.temperatureAndTint()
    private let sharpen = CIFilter.sharpenLuminance()
    private let backgroundBlur = CIFilter.gaussianBlur()
    private let maskFeather = CIFilter.gaussianBlur()
    private let maskMix = CIFilter.mix()
    private let blurBlend = CIFilter.blendWithMask()
    /// One blend per layer slot. A single instance re-parameterised mid-graph
    /// would work but reads as a bug; three cost nothing.
    private let insetBlends: [CIFilter & CIBlendWithMask] = (0..<OverlayLayer.maximumCount).map { _ in
        CIFilter.blendWithMask()
    }
    private let bandBlur = CIFilter.gaussianBlur()
    private let bandDarken = CIFilter.colorMatrix()

    /// Gaussian radius for the side bands, applied at half resolution: wide
    /// enough that nothing in the bands competes with the picture.
    private static let bandBlurRadius: Float = 40
    /// How much of the picture's brightness the bands keep.
    private static let bandBrightness: CGFloat = 0.45

    /// The user's away image, decoded once by the model. Changing it discards
    /// the cached card.
    var beRightBackImage: CGImage? {
        didSet { if beRightBackImage !== oldValue { cardCache = nil } }
    }

    private var nameTagCache: (tag: NameTag, rendered: (image: CIImage, size: CGSize)?)?
    /// Per layer slot: the mask and ring for the last `(rect, radius, border)`
    /// that slot drew, so a drag re-rasterises only the layer being dragged.
    private var insetCaches: [(key: InsetKey, mask: CIImage?, border: CIImage?)?] =
        Array(repeating: nil, count: OverlayLayer.maximumCount)
    private var cardCache: (card: BeRightBackCard, buffer: CVPixelBuffer)?
    /// The safe rectangle for the last safe area seen; recomputed only when
    /// the choice changes, which is once per settings change at most.
    private var safeRectCache: (area: SafeArea, rect: CGRect) = (.widescreen, FrameProcessor.output)

    private struct InsetKey: Equatable {
        let rect: CGRect
        let cornerRadius: CGFloat
        let border: OverlayBorder
    }

    init() {
        pool = PixelBufferPool(
            attributes: CamCycleConstants.pixelBufferPoolAttributes, minimumCount: 4, allocationThreshold: 8)
        if pool == nil {
            log.error("could not create the output pixel buffer pool; no frames will be rendered")
        }
        // Fixed for the life of the processor: the bands are always darkened
        // by the same amount, so the matrix is set once rather than per frame.
        let keep = Self.bandBrightness
        bandDarken.rVector = CIVector(x: keep, y: 0, z: 0, w: 0)
        bandDarken.gVector = CIVector(x: 0, y: keep, z: 0, w: 0)
        bandDarken.bVector = CIVector(x: 0, y: 0, z: keep, w: 0)
        bandDarken.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        bandDarken.biasVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        bandBlur.radius = Self.bandBlurRadius
    }

    // MARK: Live frames

    /// Renders one frame. Nil means no output buffer was free — the extension
    /// has stopped draining — and the frame is dropped.
    func render(_ input: FrameInput, settings: EffectSettings) -> RenderedFrame? {
        let started = DispatchTime.now().uptimeNanoseconds
        guard let destination = pool?.makeBuffer() else { return nil }
        // Tagged before rendering rather than after, so nothing that looks at
        // the buffer ever sees it untagged. CoreImage encodes BT.709 video
        // range into a 720p 420v destination — measured: white Y=235, black
        // Y=16, red Y=63 — which is exactly what the tag says.
        CamCycleConstants.attachColorMetadata(to: destination)

        let safeArea = safeRect(for: settings.framing.safeArea)
        let source = CIImage(cvPixelBuffer: input.source)
        let (framedSource, framing) = settings.framing.isFitActive
            ? fitted(source, preset: settings.camera, into: safeArea, fill: settings.framing.fill)
            : framed(source, preset: settings.camera, into: Self.output)
        var image = framedSource

        if !settings.color.isIdentity {
            image = adjusted(image, settings.color)
        }
        if settings.blur.enabled, let mask = input.mask,
            (input.now - mask.capturedAt).seconds <= Self.maskStaleness
        {
            image = blurredBackground(
                of: image, mask: mask, sourceExtent: source.extent, framing: framing,
                strength: settings.blur.strength)
        }
        // List order is z-order: a later layer draws over an earlier one where
        // they overlap. A layer with no fresh frame from its own source is
        // skipped and the ones after it still draw; the source check is what
        // makes a slot safe to reassign without waiting for its session. A
        // held frame is never stale.
        for (slot, layer) in settings.layers.enumerated() where layer.enabled {
            guard slot < input.overlays.count, let frame = input.overlays[slot],
                frame.sourceID == layer.sourceID,
                frame.isHeld || (input.now - frame.hostTime).seconds < Self.overlayStaleness
            else { continue }
            image = composited(frame: frame, layer: layer, slot: slot, safeArea: safeArea, over: image)
        }
        if settings.nameTag.enabled, let tag = nameTag(settings.nameTag) {
            let origin = FrameGeometry.tagOrigin(
                position: settings.nameTag.position, tagSize: tag.size, safeArea: safeArea, output: Self.output)
            image = tag.image
                .transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
                .composited(over: image)
        }

        let graphNanoseconds = DispatchTime.now().uptimeNanoseconds - started
        let interval = signposter.beginInterval("render")
        ciContext.render(image, to: destination, bounds: Self.output, colorSpace: Self.outputColorSpace)
        signposter.endInterval("render", interval)
        return RenderedFrame(buffer: destination, graphNanoseconds: graphNanoseconds)
    }

    // MARK: Be Right Back

    /// The away card as a 420v frame, rendered once per change and re-sent
    /// every tick. A fresh buffer each time rather than a rewrite: the previous
    /// card may still be queued at the extension.
    func beRightBackFrame(_ card: BeRightBackCard) -> CVPixelBuffer? {
        if let cardCache, cardCache.card == card { return cardCache.buffer }
        let image = card.mode == .image ? beRightBackImage : nil
        guard let artwork = CardRenderer.beRightBackCard(card, image: image, size: Self.output.size) else {
            log.error("could not draw the Be Right Back card")
            return nil
        }
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, Int(CamCycleConstants.frameWidth), Int(CamCycleConstants.frameHeight),
            CamCycleConstants.pixelFormat, CamCycleConstants.pixelBufferPoolAttributes as CFDictionary, &buffer)
        guard status == kCVReturnSuccess, let buffer else {
            log.error("could not allocate the Be Right Back buffer: \(status)")
            return nil
        }
        CamCycleConstants.attachColorMetadata(to: buffer)
        ciContext.render(CIImage(cgImage: artwork), to: buffer, bounds: Self.output, colorSpace: Self.outputColorSpace)
        cardCache = (card, buffer)
        return buffer
    }

    // MARK: Stages

    /// The safe rectangle for `area`, from the cache unless the choice changed.
    private func safeRect(for area: SafeArea) -> CGRect {
        if safeRectCache.area != area {
            safeRectCache = (area, area.rect(in: Self.output))
        }
        return safeRectCache.rect
    }

    /// The source placed into `output` under `preset`, over black only when
    /// the framed image does not cover the output, with the transform used so
    /// a mask can be placed identically.
    private func framed(
        _ source: CIImage, preset: CameraPreset, into output: CGRect, fitsWhole: Bool = false
    ) -> (image: CIImage, transform: CGAffineTransform) {
        let transform = FrameGeometry.framing(
            sourceExtent: source.extent, preset: preset, output: output, fitsWhole: fitsWhole)
        let image = source.transformed(by: transform).cropped(to: output)
        guard
            FrameGeometry.coversOutput(
                sourceExtent: source.extent, preset: preset, output: output, fitsWhole: fitsWhole)
        else {
            return (image.composited(over: black.cropped(to: output)), transform)
        }
        return (image, transform)
    }

    /// Fit mode: the whole picture inside `safeArea`, letterboxed there if its
    /// shape demands it, over bands that fill the rest of the frame. The
    /// blurred band is one half-resolution gaussian of the aspect-filled
    /// frame, built once here and never per element; black costs nothing.
    private func fitted(
        _ source: CIImage, preset: CameraPreset, into safeArea: CGRect, fill: SafeAreaFill
    ) -> (image: CIImage, transform: CGAffineTransform) {
        let picture = framed(source, preset: preset, into: safeArea, fitsWhole: true)
        let backdrop: CIImage
        switch fill {
        case .black:
            backdrop = black.cropped(to: Self.output)
        case .blurred:
            let full = framed(source, preset: preset, into: Self.output).image
            bandBlur.inputImage = full.clampedToExtent().transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
            let blurred = (bandBlur.outputImage ?? full).transformed(by: CGAffineTransform(scaleX: 2, y: 2))
            bandDarken.inputImage = blurred
            backdrop = (bandDarken.outputImage ?? blurred).cropped(to: Self.output)
        }
        return (picture.image.composited(over: backdrop), picture.transform)
    }

    private func adjusted(_ image: CIImage, _ color: ColorAdjustments) -> CIImage {
        var result = image
        if color.brightness != 0 || color.contrast != 0 || color.saturation != 0 {
            colorControls.inputImage = result
            colorControls.brightness = Float(color.brightness * 0.3)
            colorControls.contrast = Float(1 + color.contrast * 0.5)
            colorControls.saturation = Float(1 + color.saturation)
            result = colorControls.outputImage ?? result
        }
        if color.warmth != 0 {
            // Measured, not assumed: with `neutral` at 6500 K, a *lower*
            // target temperature renders mid-grey with R > B — warmer.
            temperatureAndTint.inputImage = result
            temperatureAndTint.neutral = CIVector(x: 6500, y: 0)
            temperatureAndTint.targetNeutral = CIVector(x: 6500 - CGFloat(color.warmth) * 2000, y: 0)
            result = temperatureAndTint.outputImage ?? result
        }
        if color.sharpness != 0 {
            sharpen.inputImage = result
            sharpen.sharpness = Float(color.sharpness * 1.5)
            result = sharpen.outputImage ?? result
        }
        return result
    }

    /// Blurs everything the mask does not cover. The mask takes the same
    /// framing transform as the video, so the two cannot drift apart; the blur
    /// runs at half resolution because a gaussian's cost grows with radius and
    /// a blurred background hides the difference.
    private func blurredBackground(
        of image: CIImage, mask: MaskSample, sourceExtent: CGRect, framing: CGAffineTransform, strength: Double
    ) -> CIImage {
        // No colour management on the mask: matching would lift its floor
        // above zero and let a sliver of sharp background through everywhere.
        let maskOptions: [CIImageOption: Any] = [.colorSpace: NSNull()]
        var maskImage = CIImage(cvPixelBuffer: mask.current, options: maskOptions)
        if let previous = mask.previous,
            CVPixelBufferGetWidth(previous) == Int(mask.size.width),
            CVPixelBufferGetHeight(previous) == Int(mask.size.height)
        {
            maskMix.inputImage = CIImage(cvPixelBuffer: previous, options: maskOptions)
            maskMix.backgroundImage = maskImage
            maskMix.amount = 0.5
            maskImage = maskMix.outputImage ?? maskImage
        }
        let toSource = CGAffineTransform(
            scaleX: sourceExtent.width / mask.size.width, y: sourceExtent.height / mask.size.height)
        maskFeather.inputImage = maskImage.transformed(by: toSource.concatenating(framing)).clampedToExtent()
        maskFeather.radius = 2
        let feathered = (maskFeather.outputImage ?? maskImage).cropped(to: Self.output)

        let radius = Float(4 + strength * 20)
        backgroundBlur.inputImage = image.clampedToExtent().transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        backgroundBlur.radius = radius / 2
        let blurred = (backgroundBlur.outputImage ?? image)
            .transformed(by: CGAffineTransform(scaleX: 2, y: 2))
            .cropped(to: Self.output)

        blurBlend.inputImage = image
        blurBlend.backgroundImage = blurred
        blurBlend.maskImage = feathered
        return blurBlend.outputImage ?? image
    }

    /// One layer's inset over the running composite, framed with the layer's
    /// own rotation and mirror, through that slot's blend and artwork.
    private func composited(
        frame: SourceFrame, layer: OverlayLayer, slot: Int, safeArea: CGRect, over base: CIImage
    ) -> CIImage {
        let inset = FrameGeometry.insetRect(layer: layer, safeArea: safeArea, output: Self.output)
        let artwork = insetArtwork(slot: slot, rect: inset, cornerRadius: layer.cornerRadius, border: layer.border)
        let source = CIImage(cvPixelBuffer: frame.buffer)
        let framedInset = framed(source, preset: layer.insetPreset, into: inset).image

        var result = base
        if let mask = artwork.mask {
            let blend = insetBlends[slot]
            blend.inputImage = framedInset
            blend.backgroundImage = base
            blend.maskImage = mask
            result = blend.outputImage ?? base
        }
        if layer.border.enabled, let border = artwork.border {
            result = border.composited(over: result)
        }
        return result
    }

    // MARK: Cached artwork

    private func nameTag(_ tag: NameTag) -> (image: CIImage, size: CGSize)? {
        if let nameTagCache, nameTagCache.tag == tag { return nameTagCache.rendered }
        let rendered = CardRenderer.nameTag(tag)
        nameTagCache = (tag, rendered)
        return rendered
    }

    private func insetArtwork(
        slot: Int, rect: CGRect, cornerRadius: Double, border: OverlayBorder
    ) -> (mask: CIImage?, border: CIImage?) {
        let key = InsetKey(rect: rect, cornerRadius: CGFloat(cornerRadius), border: border)
        if let cached = insetCaches[slot], cached.key == key { return (cached.mask, cached.border) }
        let mask = CardRenderer.insetMask(rect: rect, cornerRadius: key.cornerRadius)
        let ring = border.enabled
            ? CardRenderer.insetBorder(rect: rect, cornerRadius: key.cornerRadius, border: border)
            : nil
        insetCaches[slot] = (key, mask, ring)
        return (mask, ring)
    }
}
