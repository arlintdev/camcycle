// Generates the CamCycle app icon set.
//
//     swift Scripts/make-icon.swift
//
// CoreGraphics and ImageIO only, so the artwork has no external assets and no
// licensing strings attached: the glyph is drawn from paths. Each of the ten
// PNGs is drawn directly at its pixel size rather than downsampled from the
// largest, because arcs and thin rings turn to mush at 16 px; the small sizes
// get a simplified glyph with heavier strokes instead.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Output set

struct IconSlot {
    let points: Int
    let scale: Int
    var pixels: Int { points * scale }
    var filename: String { scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@\(scale)x.png" }
}

let slots: [IconSlot] = [
    IconSlot(points: 16, scale: 1), IconSlot(points: 16, scale: 2),
    IconSlot(points: 32, scale: 1), IconSlot(points: 32, scale: 2),
    IconSlot(points: 128, scale: 1), IconSlot(points: 128, scale: 2),
    IconSlot(points: 256, scale: 1), IconSlot(points: 256, scale: 2),
    IconSlot(points: 512, scale: 1), IconSlot(points: 512, scale: 2),
]

let scriptURL = URL(fileURLWithPath: #filePath)
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let iconSetURL = repoRoot
    .appendingPathComponent("CamCycle/Assets.xcassets/AppIcon.appiconset", isDirectory: true)

// MARK: - Colours

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: colorSpace,
        components: [
            CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255,
            alpha,
        ])!
}

let gradientTop = rgb(0x6875f5)
let gradientBottom = rgb(0x4752c4)
let lensDark = rgb(0x2b3390)
let glyphWhite = rgb(0xffffff, alpha: 0.95)

// MARK: - Drawing

/// The rounded body macOS expects: inset 9.8 % on each side, corner radius
/// 22.5 % of the body. No outer shadow — the system draws that.
func bodyRect(_ size: CGFloat) -> CGRect {
    let inset = size * 0.098
    return CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
}

func drawBackground(_ context: CGContext, size: CGFloat) {
    let body = bodyRect(size)
    let radius = body.width * 0.225
    let path = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    context.saveGState()
    context.addPath(path)
    context.clip()

    let gradient = CGGradient(
        colorsSpace: colorSpace, colors: [gradientTop, gradientBottom] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(
        gradient, start: CGPoint(x: body.minX, y: body.maxY), end: CGPoint(x: body.maxX, y: body.minY),
        options: [])

    // A soft light from the top-left keeps the flat gradient from reading as
    // a plain colour swatch.
    let highlight = CGGradient(
        colorsSpace: colorSpace, colors: [rgb(0xffffff, alpha: 0.22), rgb(0xffffff, alpha: 0)] as CFArray,
        locations: [0, 1])!
    context.drawRadialGradient(
        highlight, startCenter: CGPoint(x: body.minX + body.width * 0.25, y: body.maxY - body.height * 0.2),
        startRadius: 0, endCenter: CGPoint(x: body.midX, y: body.midY), endRadius: body.width * 0.9,
        options: [])
    context.restoreGState()

    // A one-pixel inner light edge reads as a bevel at large sizes and as
    // noise at small ones.
    if size >= 128 {
        context.saveGState()
        let inner = body.insetBy(dx: 0.5, dy: 0.5)
        let innerRadius = radius - 0.5
        context.addPath(CGPath(roundedRect: inner, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil))
        context.setStrokeColor(rgb(0xffffff, alpha: 0.18))
        context.setLineWidth(1)
        context.strokePath()
        context.restoreGState()
    }
}

/// Camera body, viewfinder bump and lens, all in one path so the shadow is
/// cast once around the whole silhouette.
func cameraPath(size s: CGFloat, simplified: Bool) -> CGPath {
    let path = CGMutablePath()
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    let bodyWidth = s * (simplified ? 0.56 : 0.46)
    let bodyHeight = s * (simplified ? 0.38 : 0.30)
    let bodyRadius = s * (simplified ? 0.09 : 0.06)
    let body = CGRect(
        x: center.x - bodyWidth / 2, y: center.y - bodyHeight / 2 - s * (simplified ? 0 : 0.02),
        width: bodyWidth, height: bodyHeight)
    path.addRoundedRect(in: body, cornerWidth: bodyRadius, cornerHeight: bodyRadius)

    if !simplified {
        // The viewfinder bump: a short rounded block sitting on the body's
        // top edge, offset left, as on a compact camera.
        let bumpWidth = s * 0.14
        let bumpHeight = s * 0.07
        let bump = CGRect(
            x: body.minX + s * 0.05, y: body.maxY - bumpHeight * 0.4, width: bumpWidth, height: bumpHeight)
        path.addRoundedRect(in: bump, cornerWidth: s * 0.02, cornerHeight: s * 0.02)
    }
    return path
}

func lensCenter(size s: CGFloat, simplified: Bool) -> CGPoint {
    CGPoint(x: s * 0.5, y: s * 0.5 - s * (simplified ? 0 : 0.02))
}

func drawCamera(_ context: CGContext, size s: CGFloat, simplified: Bool) {
    let shape = cameraPath(size: s, simplified: simplified)

    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.02, color: rgb(0x000000, alpha: 0.25))
    context.addPath(shape)
    context.setFillColor(glyphWhite)
    context.fillPath()
    context.restoreGState()

    // Lens: a dark disc with a white ring inside it and a small highlight, so
    // it reads as glass rather than a hole.
    let center = lensCenter(size: s, simplified: simplified)
    let lensRadius = s * (simplified ? 0.12 : 0.085)
    context.setFillColor(lensDark)
    context.fillEllipse(in: CGRect(
        x: center.x - lensRadius, y: center.y - lensRadius, width: lensRadius * 2, height: lensRadius * 2))

    let ringRadius = lensRadius * 0.62
    context.setStrokeColor(glyphWhite)
    context.setLineWidth(max(1, lensRadius * 0.22))
    context.strokeEllipse(in: CGRect(
        x: center.x - ringRadius, y: center.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))

    if !simplified {
        let dotRadius = lensRadius * 0.14
        context.setFillColor(rgb(0xffffff, alpha: 0.85))
        context.fillEllipse(in: CGRect(
            x: center.x + ringRadius * 0.35 - dotRadius, y: center.y + ringRadius * 0.45 - dotRadius,
            width: dotRadius * 2, height: dotRadius * 2))
    }
}

/// Two 60° arcs around the camera with filled arrowheads — the "cycle".
func drawCycleArrows(_ context: CGContext, size s: CGFloat) {
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    let radius = s * 0.36
    let lineWidth = s * 0.045
    let headLength = s * 0.085
    let headWidth = s * 0.10

    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.02, color: rgb(0x000000, alpha: 0.25))
    context.setStrokeColor(glyphWhite)
    context.setFillColor(glyphWhite)
    context.setLineWidth(lineWidth)
    context.setLineCap(.round)

    // Arc angles in radians, counter-clockwise from +x. Each arc ends where
    // its arrowhead begins, so the head caps the stroke cleanly.
    for startDegrees in [20.0, 200.0] {
        let start = startDegrees * .pi / 180
        let end = (startDegrees + 58) * .pi / 180
        let arc = CGMutablePath()
        arc.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        context.addPath(arc)
        context.strokePath()

        // Arrowhead: a triangle whose base is centred on the arc's end point
        // and whose tip continues along the tangent (counter-clockwise).
        let tipAngle = end
        let base = CGPoint(x: center.x + radius * cos(tipAngle), y: center.y + radius * sin(tipAngle))
        let tangent = CGPoint(x: -sin(tipAngle), y: cos(tipAngle))
        let normal = CGPoint(x: cos(tipAngle), y: sin(tipAngle))
        let tip = CGPoint(x: base.x + tangent.x * headLength, y: base.y + tangent.y * headLength)
        let left = CGPoint(x: base.x + normal.x * headWidth / 2, y: base.y + normal.y * headWidth / 2)
        let right = CGPoint(x: base.x - normal.x * headWidth / 2, y: base.y - normal.y * headWidth / 2)
        let head = CGMutablePath()
        head.move(to: tip)
        head.addLine(to: left)
        head.addLine(to: right)
        head.closeSubpath()
        context.addPath(head)
        context.fillPath()
    }
    context.restoreGState()
}

func renderIcon(pixels: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)
    context.interpolationQuality = .high

    let size = CGFloat(pixels)
    drawBackground(context, size: size)
    // Below 64 px the arcs are sub-pixel; the camera alone still reads.
    let simplified = pixels <= 32
    if !simplified {
        drawCycleArrows(context, size: size)
    }
    drawCamera(context, size: size, simplified: simplified)
    return context.makeImage()!
}

// MARK: - Writing

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw NSError(domain: "make-icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "cannot create \(url.path)"]) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw NSError(domain: "make-icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "cannot write \(url.path)"])
    }
}

func contentsJSON() -> String {
    var entries: [String] = []
    for slot in slots {
        entries.append(
            "    {\n      \"filename\" : \"\(slot.filename)\",\n      \"idiom\" : \"mac\",\n      \"scale\" : \"\(slot.scale)x\",\n      \"size\" : \"\(slot.points)x\(slot.points)\"\n    }"
        )
    }
    return "{\n  \"images\" : [\n" + entries.joined(separator: ",\n")
        + "\n  ],\n  \"info\" : {\n    \"author\" : \"xcode\",\n    \"version\" : 1\n  }\n}\n"
}

do {
    try FileManager.default.createDirectory(at: iconSetURL, withIntermediateDirectories: true)
    for slot in slots {
        let image = renderIcon(pixels: slot.pixels)
        try writePNG(image, to: iconSetURL.appendingPathComponent(slot.filename))
        print("wrote \(slot.filename) (\(slot.pixels)×\(slot.pixels))")
    }
    try contentsJSON().write(
        to: iconSetURL.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
    print("wrote Contents.json")
} catch {
    FileHandle.standardError.write("make-icon: \(error.localizedDescription)\n".data(using: .utf8)!)
    exit(1)
}
