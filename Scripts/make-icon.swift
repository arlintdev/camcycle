// Generates the CamCycle app icon set.
//
//     swift Scripts/make-icon.swift
//
// CoreGraphics and ImageIO only, so the artwork has no external assets and no
// licensing strings attached: the glyph is drawn from paths. Each of the ten
// PNGs is drawn directly at its pixel size rather than downsampled from the
// largest, because thin seams turn to mush at 16 px; the small sizes drop the
// blade seams and the specular instead.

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

// Charcoal tile so the aperture reads as metal rather than a flat glyph; the
// single accent blade is the app's blurple, the one cue that this iris turns.
let tileTop = rgb(0x34363d)
let tileBottom = rgb(0x1f2024)
let irisWell = rgb(0x0f1013)
let bladeLight = rgb(0xe9eaf0)
let bladeDark = rgb(0xc5c7d2)
let bladeAccent = rgb(0x5865f2)
let bladeSeam = rgb(0x1f2024)

// MARK: - Drawing

/// The rounded body macOS expects: inset 9.8 % on each side, corner radius
/// 22.5 % of the body. No outer shadow — the system draws that.
func bodyRect(_ size: CGFloat) -> CGRect {
    let inset = size * 0.098
    return CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
}

func bodyPath(_ size: CGFloat) -> CGPath {
    let rect = bodyRect(size)
    let radius = rect.width * 0.225
    return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawLinearGradient(_ context: CGContext, in rect: CGRect, colors: [CGColor]) {
    let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil)!
    context.drawLinearGradient(
        gradient, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
}

func drawBackground(_ context: CGContext, size: CGFloat) {
    let rect = bodyRect(size)
    context.saveGState()
    context.addPath(bodyPath(size))
    context.clip()
    drawLinearGradient(context, in: rect, colors: [tileTop, tileBottom])
    // A faint top light keeps the tile from reading as a flat swatch.
    drawLinearGradient(context, in: rect, colors: [rgb(0xffffff, alpha: 0.07), rgb(0xffffff, alpha: 0)])
    context.restoreGState()

    // A one-pixel inner light edge reads as a bevel at large sizes and as
    // crispness at small ones.
    context.saveGState()
    context.addPath(bodyPath(size))
    context.setStrokeColor(rgb(0xffffff, alpha: 0.10))
    context.setLineWidth(max(1, size * 0.004))
    context.strokePath()
    context.restoreGState()
}

/// Six iris blades closing on a small dark opening. Each blade is an outer arc
/// joined to the inner circle with a rotational offset, which is what gives an
/// aperture its twist. Blade seams are dropped at small sizes where they would
/// only be noise.
func drawAperture(_ context: CGContext, size s: CGFloat, simplified: Bool) {
    let centre = CGPoint(x: s * 0.5, y: s * 0.5)
    let outer = s * 0.34
    let opening = s * 0.085
    let twist: CGFloat = 1.05

    // The well shows through the opening and as a thin dark rim around the blades.
    context.saveGState()
    context.setFillColor(irisWell)
    let well = outer * 1.06
    context.fillEllipse(in: CGRect(x: centre.x - well, y: centre.y - well, width: well * 2, height: well * 2))
    context.restoreGState()

    for index in 0..<6 {
        let a0 = CGFloat(index) * .pi / 3 + .pi / 6
        let a1 = a0 + .pi / 3
        let blade = CGMutablePath()
        blade.move(to: CGPoint(x: centre.x + cos(a0) * outer, y: centre.y + sin(a0) * outer))
        blade.addArc(center: centre, radius: outer, startAngle: a0, endAngle: a1, clockwise: false)
        blade.addLine(to: CGPoint(x: centre.x + cos(a1 + twist) * opening, y: centre.y + sin(a1 + twist) * opening))
        blade.addArc(center: centre, radius: opening, startAngle: a1 + twist, endAngle: a0 + twist, clockwise: true)
        blade.closeSubpath()

        context.saveGState()
        context.addPath(blade)
        context.setFillColor(index == 0 ? bladeAccent : (index % 2 == 0 ? bladeLight : bladeDark))
        context.fillPath()
        if !simplified {
            context.addPath(blade)
            context.setStrokeColor(bladeSeam)
            context.setLineWidth(s * 0.012)
            context.strokePath()
        }
        context.restoreGState()
    }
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
    // Below 64 px the blade seams are sub-pixel.
    drawAperture(context, size: size, simplified: pixels <= 32)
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
