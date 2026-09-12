import CoreGraphics
import Foundation

// The value model for everything the frame pipeline can do to a frame.
//
// Foundation and CoreGraphics only: no CoreImage here, so the mapping from a
// slider value to a filter parameter lives in the processor and the model can
// be exercised without a GPU. Every persisted struct decodes field by field
// with a default, so a later version that adds a field never wipes an earlier
// version's settings, and transient session state is kept out of `CodingKeys`
// so it always starts fresh at launch.

// MARK: - Framing

enum Rotation: Int, Codable, CaseIterable, Sendable {
    case degrees0 = 0
    case degrees90 = 90
    case degrees180 = 180
    case degrees270 = 270

    /// 90° and 270° swap the frame's width and height, which is what makes
    /// fit-or-fill a question at all.
    var isSideways: Bool { self == .degrees90 || self == .degrees270 }

    /// Clockwise as the viewer sees it. CoreImage's y axis points up, so a
    /// positive CoreGraphics rotation is counter-clockwise on screen; the sign
    /// is flipped here once rather than at every call site.
    var radians: CGFloat { -CGFloat(rawValue) * .pi / 180 }
}

/// How a sideways-rotated (portrait) frame meets the landscape output.
enum SidewaysFraming: String, Codable, Sendable {
    /// Letterbox: the whole frame is visible with black bars beside it.
    case fit
    /// Aspect-fill: the frame covers the output and the top and bottom are cropped.
    case fill
}

/// Framing that belongs to one physical camera, restored whenever that camera
/// is selected. A sideways-mounted camera wants its rotation every time; the
/// camera next to it does not.
struct CameraPreset: Equatable, Codable, Sendable {
    static let zoomRange: ClosedRange<Double> = 1...4

    var zoom: Double = 1
    /// −1…1 as a fraction of the pan travel available at this zoom; positive
    /// shows more of the right-hand side of the source.
    var panX: Double = 0
    /// −1…1; positive shows more of the top of the source.
    var panY: Double = 0
    var rotation: Rotation = .degrees0
    var sidewaysFraming: SidewaysFraming = .fill
    var isMirrored = false

    init() {}

    /// The preset a camera without one starts from. The 1.x mirror switch was
    /// global, so a user who had it on keeps it on for every camera until they
    /// change a camera individually.
    static func initial(legacyMirror: Bool) -> CameraPreset {
        var preset = CameraPreset()
        preset.isMirrored = legacyMirror
        return preset
    }

    /// Drives the "custom framing" glyph in the camera list.
    var isDefault: Bool { self == CameraPreset() }

    func clamped() -> CameraPreset {
        var result = self
        result.zoom = zoom.clamped(to: Self.zoomRange)
        result.panX = panX.clamped(to: -1...1)
        result.panY = panY.clamped(to: -1...1)
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case zoom, panX, panY, rotation, sidewaysFraming, isMirrored
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = CameraPreset()
        zoom = try container.decodeIfPresent(Double.self, forKey: .zoom) ?? defaults.zoom
        panX = try container.decodeIfPresent(Double.self, forKey: .panX) ?? defaults.panX
        panY = try container.decodeIfPresent(Double.self, forKey: .panY) ?? defaults.panY
        rotation = try container.decodeIfPresent(Rotation.self, forKey: .rotation) ?? defaults.rotation
        sidewaysFraming =
            try container.decodeIfPresent(SidewaysFraming.self, forKey: .sidewaysFraming)
            ?? defaults.sidewaysFraming
        isMirrored = try container.decodeIfPresent(Bool.self, forKey: .isMirrored) ?? defaults.isMirrored
    }
}

// MARK: - Colour

/// Slider values, all centred on zero so "no adjustment" is the zero vector
/// and the processor can skip the whole colour stage when nothing is set.
struct ColorAdjustments: Equatable, Codable, Sendable {
    var brightness: Double = 0
    var contrast: Double = 0
    var saturation: Double = 0
    var warmth: Double = 0
    var sharpness: Double = 0

    init() {}

    var isIdentity: Bool { self == ColorAdjustments() }

    func clamped() -> ColorAdjustments {
        var result = self
        result.brightness = brightness.clamped(to: -1...1)
        result.contrast = contrast.clamped(to: -1...1)
        result.saturation = saturation.clamped(to: -1...1)
        result.warmth = warmth.clamped(to: -1...1)
        result.sharpness = sharpness.clamped(to: 0...1)
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case brightness, contrast, saturation, warmth, sharpness
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        brightness = try container.decodeIfPresent(Double.self, forKey: .brightness) ?? 0
        contrast = try container.decodeIfPresent(Double.self, forKey: .contrast) ?? 0
        saturation = try container.decodeIfPresent(Double.self, forKey: .saturation) ?? 0
        warmth = try container.decodeIfPresent(Double.self, forKey: .warmth) ?? 0
        sharpness = try container.decodeIfPresent(Double.self, forKey: .sharpness) ?? 0
    }
}

// MARK: - Background blur

enum SegmentationQuality: String, Codable, CaseIterable, Sendable {
    case fast, balanced, accurate

    /// The next cheaper level, for the degradation policy; nil at the floor.
    var lower: SegmentationQuality? {
        switch self {
        case .accurate: return .balanced
        case .balanced: return .fast
        case .fast: return nil
        }
    }
}

struct BackgroundBlur: Equatable, Codable, Sendable {
    /// Session-only: blur is opt-in every launch, so it is never persisted.
    var enabled = false
    var strength: Double = 0.6
    var quality: SegmentationQuality = .balanced
    /// Set by the degradation policy when the chosen quality cannot keep the
    /// frame rate; cleared whenever the user touches the blur controls. Never
    /// persisted: the next launch tries the chosen quality again.
    var reducedTo: SegmentationQuality?

    init() {}

    var activeQuality: SegmentationQuality { reducedTo ?? quality }

    func clamped() -> BackgroundBlur {
        var result = self
        result.strength = strength.clamped(to: 0...1)
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case strength, quality
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = BackgroundBlur()
        strength = try container.decodeIfPresent(Double.self, forKey: .strength) ?? defaults.strength
        quality = try container.decodeIfPresent(SegmentationQuality.self, forKey: .quality) ?? defaults.quality
    }
}

// MARK: - Name tag

enum TagPosition: String, Codable, CaseIterable, Sendable {
    case topLeading, topTrailing, bottomLeading, bottomCenter, bottomTrailing
}

enum TagStyle: String, Codable, CaseIterable, Sendable {
    case pill, bar
}

struct NameTag: Equatable, Codable, Sendable {
    var enabled = false
    var title = ""
    var subtitle = ""
    var position: TagPosition = .bottomLeading
    var style: TagStyle = .pill

    init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, title, subtitle, position, style
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = NameTag()
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? defaults.title
        subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle) ?? defaults.subtitle
        position = try container.decodeIfPresent(TagPosition.self, forKey: .position) ?? defaults.position
        style = try container.decodeIfPresent(TagStyle.self, forKey: .style) ?? defaults.style
    }
}

// MARK: - Overlay camera

enum Corner: String, Codable, CaseIterable, Sendable {
    case topLeading, topTrailing, bottomLeading, bottomTrailing
}

struct OverlayBorder: Equatable, Codable, Sendable {
    static let widthRange: ClosedRange<Double> = 2...6

    var enabled = true
    var width: Double = 3
    var color = CodableColor.white

    init() {}

    func clamped() -> OverlayBorder {
        var result = self
        result.width = width.clamped(to: Self.widthRange)
        result.color = color.clamped()
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, width, color
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = OverlayBorder()
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        width = try container.decodeIfPresent(Double.self, forKey: .width) ?? defaults.width
        color = try container.decodeIfPresent(CodableColor.self, forKey: .color) ?? defaults.color
    }
}

struct OverlayLayout: Equatable, Codable, Sendable {
    static let sizeRange: ClosedRange<Double> = 0.15...0.40
    static let cornerRadiusRange: ClosedRange<Double> = 0...24

    var enabled = false
    var cameraUniqueID: String?
    var corner: Corner = .bottomTrailing
    /// Inset width as a fraction of the output width; the inset is always 16:9.
    var sizeFraction: Double = 0.25
    var cornerRadius: Double = 12
    var border = OverlayBorder()

    init() {}

    func clamped() -> OverlayLayout {
        var result = self
        result.sizeFraction = sizeFraction.clamped(to: Self.sizeRange)
        result.cornerRadius = cornerRadius.clamped(to: Self.cornerRadiusRange)
        result.border = border.clamped()
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, cameraUniqueID, corner, sizeFraction, cornerRadius, border
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = OverlayLayout()
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        cameraUniqueID = try container.decodeIfPresent(String.self, forKey: .cameraUniqueID)
        corner = try container.decodeIfPresent(Corner.self, forKey: .corner) ?? defaults.corner
        sizeFraction = try container.decodeIfPresent(Double.self, forKey: .sizeFraction) ?? defaults.sizeFraction
        cornerRadius = try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? defaults.cornerRadius
        border = try container.decodeIfPresent(OverlayBorder.self, forKey: .border) ?? defaults.border
    }
}

// MARK: - Be Right Back

enum BeRightBackMode: String, Codable, Sendable {
    case solid, image
}

/// The card that replaces the video while the user steps away. Unlike Pause
/// the cameras keep running, so coming back is instant.
struct BeRightBackCard: Equatable, Codable, Sendable {
    /// Session-only: nobody wants to launch into their own away card.
    var active = false
    var mode: BeRightBackMode = .solid
    var background = CodableColor(red: 0.118, green: 0.122, blue: 0.133, alpha: 1)
    var title = "Be right back"
    var subtitle = ""
    /// True when an image bookmark is stored. The image itself lives outside
    /// the settings so editing a title never re-encodes a bookmark.
    var hasImage = false

    init() {}

    func clamped() -> BeRightBackCard {
        var result = self
        result.background = background.clamped()
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case mode, background, title, subtitle, hasImage
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = BeRightBackCard()
        mode = try container.decodeIfPresent(BeRightBackMode.self, forKey: .mode) ?? defaults.mode
        background = try container.decodeIfPresent(CodableColor.self, forKey: .background) ?? defaults.background
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? defaults.title
        subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle) ?? defaults.subtitle
        hasImage = try container.decodeIfPresent(Bool.self, forKey: .hasImage) ?? defaults.hasImage
    }
}

// MARK: - Colour value

/// An sRGB colour that survives `Codable` and needs no AppKit.
struct CodableColor: Equatable, Codable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    static let white = CodableColor(red: 1, green: 1, blue: 1, alpha: 1)

    init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    func clamped() -> CodableColor {
        CodableColor(
            red: red.clamped(to: 0...1), green: green.clamped(to: 0...1),
            blue: blue.clamped(to: 0...1), alpha: alpha.clamped(to: 0...1))
    }

    private enum CodingKeys: String, CodingKey {
        case red, green, blue, alpha
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        red = try container.decodeIfPresent(Double.self, forKey: .red) ?? 1
        green = try container.decodeIfPresent(Double.self, forKey: .green) ?? 1
        blue = try container.decodeIfPresent(Double.self, forKey: .blue) ?? 1
        alpha = try container.decodeIfPresent(Double.self, forKey: .alpha) ?? 1
    }
}

// MARK: - The composed value

/// Everything the processor needs for one frame, snapshotted once per frame.
///
/// `camera` is composed at runtime from the selected camera's preset and is
/// not part of the encoded form; the rest is global and persists as one blob.
struct EffectSettings: Equatable, Codable, Sendable {
    var camera = CameraPreset()
    var color = ColorAdjustments()
    var blur = BackgroundBlur()
    var nameTag = NameTag()
    var overlay = OverlayLayout()
    var beRightBack = BeRightBackCard()

    init() {}

    func clamped() -> EffectSettings {
        var result = self
        result.camera = camera.clamped()
        result.color = color.clamped()
        result.blur = blur.clamped()
        result.overlay = overlay.clamped()
        result.beRightBack = beRightBack.clamped()
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case color, blur, nameTag, overlay, beRightBack
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = EffectSettings()
        color = try container.decodeIfPresent(ColorAdjustments.self, forKey: .color) ?? defaults.color
        blur = try container.decodeIfPresent(BackgroundBlur.self, forKey: .blur) ?? defaults.blur
        nameTag = try container.decodeIfPresent(NameTag.self, forKey: .nameTag) ?? defaults.nameTag
        overlay = try container.decodeIfPresent(OverlayLayout.self, forKey: .overlay) ?? defaults.overlay
        beRightBack =
            try container.decodeIfPresent(BeRightBackCard.self, forKey: .beRightBack) ?? defaults.beRightBack
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
