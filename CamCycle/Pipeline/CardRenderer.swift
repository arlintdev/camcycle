import CoreGraphics
import CoreImage
import CoreText
import CoreVideo
import Foundation

/// Rasterises the static artwork the processor composites over video: the
/// name tag, the picture-in-picture mask and border, and the Be Right Back
/// card.
///
/// CoreGraphics and CoreText rather than AppKit, so the results need no view
/// or screen and the same code could run anywhere the pipeline does.
/// Everything here is drawn once per settings change and cached by the
/// processor; nothing runs per frame. The artwork the processor composites on
/// every frame — the tag, the masks and the rings — is drawn straight into an
/// IOSurface-backed pixel buffer, which CoreImage reads as a texture with no
/// copy; a `CGImage` would be re-read and re-uploaded on each render. The Be
/// Right Back card is rendered exactly once into its own frame, so it stays a
/// plain `CGImage`.
enum CardRenderer {

    /// The accent used for the bar-style tag stripe — the app's own colour, so
    /// the outgoing video and the window agree.
    private static let accent = CGColor(srgbRed: 0.345, green: 0.396, blue: 0.949, alpha: 1)

    // MARK: Name tag

    /// The tag rendered at `scale`× for crisp text, returned as a `CIImage`
    /// already scaled back to output pixels together with its 1× size. Nil
    /// when there is nothing to show.
    static func nameTag(_ tag: NameTag, scale: CGFloat = 2) -> (image: CIImage, size: CGSize)? {
        let title = tag.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = tag.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty || !subtitle.isEmpty else { return nil }

        let horizontalPadding: CGFloat = 18
        let verticalPadding: CGFloat = 10
        let lineGap: CGFloat = 2
        let stripeWidth: CGFloat = tag.style == .bar ? 5 : 0

        var lines: [TextLine] = []
        if !title.isEmpty {
            lines.append(TextLine(title, font: font(size: 22, emphasized: true), color: white(0.98)))
        }
        if !subtitle.isEmpty {
            lines.append(TextLine(subtitle, font: font(size: 14, emphasized: false), color: white(0.8)))
        }

        let textWidth = lines.map(\.width).max() ?? 0
        let textHeight = lines.reduce(0) { $0 + $1.height } + lineGap * CGFloat(lines.count - 1)
        let size = CGSize(
            width: (textWidth + horizontalPadding * 2 + stripeWidth).rounded(.up),
            height: (textHeight + verticalPadding * 2).rounded(.up))

        guard let canvas = Canvas(size: size, scale: scale, layout: .color) else { return nil }
        let context = canvas.context
        let bounds = CGRect(origin: .zero, size: size)
        let radius = tag.style == .pill ? size.height / 2 : 6
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55))
        context.fillPath()

        if tag.style == .bar {
            context.saveGState()
            context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.clip()
            context.setFillColor(accent)
            context.fill(CGRect(x: 0, y: 0, width: stripeWidth, height: size.height))
            context.restoreGState()
        }

        var baseline = size.height - verticalPadding
        for line in lines {
            baseline -= line.ascent
            line.draw(in: context, at: CGPoint(x: horizontalPadding + stripeWidth, y: baseline))
            baseline -= line.descent + lineGap
        }

        let ciImage = canvas.finish().transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
        return (ciImage, size)
    }

    // MARK: Picture-in-picture

    /// A white rounded rectangle covering `rect`, positioned in output space,
    /// for `CIBlendWithMask`. Outside its extent CoreImage samples zero, which
    /// is exactly "show the background".
    static func insetMask(rect: CGRect, cornerRadius: CGFloat) -> CIImage? {
        let size = CGSize(width: rect.width.rounded(), height: rect.height.rounded())
        guard let canvas = Canvas(size: size, scale: 1, layout: .gray) else { return nil }
        let context = canvas.context
        let bounds = CGRect(origin: .zero, size: size)
        let radius = min(cornerRadius, min(size.width, size.height) / 2)
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(bounds)
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setFillColor(gray: 1, alpha: 1)
        context.fillPath()
        return canvas.finish().transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }

    /// The border ring drawn just inside `rect`, so it never spills past the
    /// mask, positioned in output space.
    static func insetBorder(rect: CGRect, cornerRadius: CGFloat, border: OverlayBorder) -> CIImage? {
        let size = CGSize(width: rect.width.rounded(), height: rect.height.rounded())
        guard let canvas = Canvas(size: size, scale: 1, layout: .color) else { return nil }
        let context = canvas.context
        let width = CGFloat(border.width)
        let inner = CGRect(origin: .zero, size: size).insetBy(dx: width / 2, dy: width / 2)
        let radius = max(0, min(cornerRadius - width / 2, min(inner.width, inner.height) / 2))
        context.addPath(CGPath(roundedRect: inner, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setStrokeColor(border.color.cgColor)
        context.setLineWidth(width)
        context.strokePath()
        return canvas.finish().transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }

    // MARK: Be Right Back

    /// The away card at output size: the background colour, then either the
    /// user's image aspect-fit and centred or the title and subtitle. Text
    /// colour follows the background's luminance so a light card stays legible.
    static func beRightBackCard(_ card: BeRightBackCard, image: CGImage?, size: CGSize) -> CGImage? {
        guard let context = makeContext(size: size, scale: 1) else { return nil }
        let bounds = CGRect(origin: .zero, size: size)
        context.setFillColor(card.background.cgColor)
        context.fill(bounds)

        if let image {
            let imageSize = CGSize(width: image.width, height: image.height)
            let scale = min(size.width / imageSize.width, size.height / imageSize.height)
            let drawn = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
            context.interpolationQuality = .high
            context.draw(
                image,
                in: CGRect(
                    x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
                    width: drawn.width, height: drawn.height))
        } else {
            let luminance = 0.2126 * card.background.red + 0.7152 * card.background.green
                + 0.0722 * card.background.blue
            let onLight = luminance > 0.6
            let primary = onLight ? CGColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 0.95) : white(0.95)
            let secondary = onLight ? CGColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 0.7) : white(0.7)
            let margin: CGFloat = 96
            let maxWidth = size.width - margin * 2

            var lines: [TextLine] = []
            let title = card.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let subtitle = card.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                lines.append(
                    TextLine(title, font: font(size: 56, emphasized: true), color: primary, maxWidth: maxWidth))
            }
            if !subtitle.isEmpty {
                lines.append(
                    TextLine(subtitle, font: font(size: 26, emphasized: false), color: secondary, maxWidth: maxWidth))
            }
            let lineGap: CGFloat = 14
            let total = lines.reduce(0) { $0 + $1.height } + lineGap * CGFloat(max(0, lines.count - 1))
            var baseline = bounds.midY + total / 2
            for line in lines {
                baseline -= line.ascent
                line.draw(in: context, at: CGPoint(x: (size.width - line.width) / 2, y: baseline))
                baseline -= line.descent + lineGap
            }
        }
        return context.makeImage()
    }

    // MARK: Drawing helpers

    /// One laid-out line of text with its metrics, truncated to `maxWidth`.
    private struct TextLine {
        let line: CTLine
        let width: CGFloat
        let ascent: CGFloat
        let descent: CGFloat

        var height: CGFloat { ascent + descent }

        init(_ text: String, font: CTFont, color: CGColor, maxWidth: CGFloat = .greatestFiniteMagnitude) {
            let attributes: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: color,
            ]
            let attributed = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attributes as CFDictionary)!
            var line = CTLineCreateWithAttributedString(attributed)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            if width > maxWidth,
                let truncated = CTLineCreateTruncatedLine(line, Double(maxWidth), .end, nil)
            {
                line = truncated
                width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            }
            self.line = line
            self.width = width
            self.ascent = ascent
            self.descent = descent
        }

        func draw(in context: CGContext, at origin: CGPoint) {
            context.textPosition = origin
            CTLineDraw(line, context)
        }
    }

    private static func font(size: CGFloat, emphasized: Bool) -> CTFont {
        CTFontCreateUIFontForLanguage(emphasized ? .emphasizedSystem : .system, size, nil)
            ?? CTFontCreateWithName((emphasized ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
    }

    private static func white(_ alpha: CGFloat) -> CGColor {
        CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha)
    }

    /// Premultiplied BGRA, sRGB — the layout CoreImage ingests without a
    /// swizzle. For the Be Right Back card only, which is rendered once.
    private static func makeContext(size: CGSize, scale: CGFloat) -> CGContext? {
        let width = Int((size.width * scale).rounded(.up))
        let height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0,
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: Canvas.Layout.color.bitmapInfo)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setShouldSmoothFonts(true)
        return context
    }

    /// A `CGContext` drawing straight into an IOSurface-backed pixel buffer.
    ///
    /// The processor composites this artwork on every frame. Read through
    /// `CIImage(cvPixelBuffer:)`, an IOSurface is the texture — no per-render
    /// copy of the pixels and no upload — whereas an image made from a
    /// `CGImage` is pulled through its data provider whenever CoreImage needs
    /// it. Same pixel layouts as before (premultiplied BGRA in sRGB, or one
    /// 8-bit grey channel), so what is drawn is unchanged.
    private struct Canvas {
        enum Layout {
            case color
            case gray

            var pixelFormat: OSType {
                switch self {
                case .color: return kCVPixelFormatType_32BGRA
                case .gray: return kCVPixelFormatType_OneComponent8
                }
            }

            var bitmapInfo: UInt32 {
                switch self {
                case .color:
                    return CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                case .gray:
                    return CGImageAlphaInfo.none.rawValue
                }
            }

            var colorSpace: CGColorSpace? {
                switch self {
                case .color: return CGColorSpace(name: CGColorSpace.sRGB)
                case .gray: return CGColorSpaceCreateDeviceGray()
                }
            }
        }

        let context: CGContext
        private let buffer: CVPixelBuffer
        private let layout: Layout
        private let colorSpace: CGColorSpace

        init?(size: CGSize, scale: CGFloat, layout: Layout) {
            let width = Int((size.width * scale).rounded(.up))
            let height = Int((size.height * scale).rounded(.up))
            guard width > 0, height > 0, let space = layout.colorSpace else { return nil }
            // IOSurface backing is the point; the row stride it chooses is
            // handed to the context rather than assumed.
            let attributes: [String: Any] = [
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
            ]
            var created: CVPixelBuffer?
            guard
                CVPixelBufferCreate(
                    kCFAllocatorDefault, width, height, layout.pixelFormat, attributes as CFDictionary, &created)
                    == kCVReturnSuccess,
                let buffer = created,
                CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess,
                let base = CVPixelBufferGetBaseAddress(buffer)
            else { return nil }
            // An IOSurface arrives with whatever was there before; the drawing
            // below assumes a transparent (or black) canvas.
            memset(base, 0, CVPixelBufferGetDataSize(buffer))
            guard
                let context = CGContext(
                    data: base, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space, bitmapInfo: layout.bitmapInfo)
            else {
                CVPixelBufferUnlockBaseAddress(buffer, [])
                return nil
            }
            context.scaleBy(x: scale, y: scale)
            context.setAllowsAntialiasing(true)
            context.setShouldAntialias(true)
            context.setShouldSmoothFonts(true)
            self.context = context
            self.buffer = buffer
            self.layout = layout
            colorSpace = space
        }

        /// Hands the pixels to CoreImage. Call once, after drawing. The mask
        /// is read with no colour management, as it always was: matching would
        /// lift its floor above zero and let background through everywhere.
        func finish() -> CIImage {
            context.flush()
            CVPixelBufferUnlockBaseAddress(buffer, [])
            switch layout {
            case .color:
                return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: colorSpace])
            case .gray:
                return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
            }
        }
    }
}
