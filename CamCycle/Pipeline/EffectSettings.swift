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

// MARK: - Safe area

/// The part of the 16:9 frame a consumer is guaranteed to show. Slack crops
/// the camera to a centred square and Meet/Zoom gallery tiles often crop to
/// 4:3, so anything anchored to the frame's corners is cut off there. Every
/// corner-anchored element is placed relative to this rectangle instead.
enum SafeArea: String, Codable, CaseIterable, Sendable {
    /// The whole frame; positions are exactly what they were before 2.1.
    case widescreen
    /// 4:3, the centred 960×720.
    case standard
    /// 1:1, the centred 720×720.
    case square

    var title: String {
        switch self {
        case .widescreen: return "Widescreen"
        case .standard: return "4:3"
        case .square: return "Square"
        }
    }

    /// The short label the preview guide carries, naming the app it stands for.
    var guideLabel: String {
        switch self {
        case .widescreen: return "16:9"
        case .standard: return "4:3"
        case .square: return "Square (Slack)"
        }
    }

    /// Width over height.
    var aspectRatio: CGFloat {
        switch self {
        case .widescreen: return 16.0 / 9
        case .standard: return 4.0 / 3
        case .square: return 1
        }
    }

    /// The safe rectangle, full height and centred, inside `output`. The
    /// widescreen case returns `output` itself rather than a computed rect so
    /// the default layout cannot drift by a rounding error.
    func rect(in output: CGRect) -> CGRect {
        guard self != .widescreen else { return output }
        let width = min(output.width, (output.height * aspectRatio).rounded())
        return CGRect(
            x: output.minX + ((output.width - width) / 2).rounded(), y: output.minY,
            width: width, height: output.height)
    }
}

/// What fills the frame outside the safe area when the picture is fitted
/// inside it.
enum SafeAreaFill: String, Codable, CaseIterable, Sendable {
    /// A blurred, darkened copy of the aspect-filled picture, so the bands
    /// read as background rather than as a mistake.
    case blurred
    case black
}

/// The safe area and how the picture relates to it. Global: it describes the
/// apps on the other end, not a camera.
struct Framing: Equatable, Codable, Sendable {
    var safeArea: SafeArea = .widescreen
    /// The preview's guide, drawn only in the window and never into a frame.
    var showsGuide = true
    /// Aspect-fit the picture into the safe area rather than letting the
    /// consumer crop it; off by default because most people want the full
    /// frame where it is shown in full.
    var fitsInsideSafeArea = false
    var fill: SafeAreaFill = .blurred

    init() {}

    /// The guide is meaningful only when the safe area is smaller than the frame.
    var guideIsVisible: Bool { safeArea != .widescreen && showsGuide }

    /// Fit mode changes nothing when the safe area is the whole frame.
    var isFitActive: Bool { safeArea != .widescreen && fitsInsideSafeArea }

    private enum CodingKeys: String, CodingKey {
        case safeArea, showsGuide, fitsInsideSafeArea, fill
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Framing()
        safeArea = try container.decodeIfPresent(SafeArea.self, forKey: .safeArea) ?? defaults.safeArea
        showsGuide = try container.decodeIfPresent(Bool.self, forKey: .showsGuide) ?? defaults.showsGuide
        fitsInsideSafeArea =
            try container.decodeIfPresent(Bool.self, forKey: .fitsInsideSafeArea) ?? defaults.fitsInsideSafeArea
        fill = try container.decodeIfPresent(SafeAreaFill.self, forKey: .fill) ?? defaults.fill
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

// MARK: - Overlay layers

enum Corner: String, Codable, CaseIterable, Sendable {
    case topLeading, topTrailing, bottomLeading, bottomTrailing

    /// As the corner picker and diagnostics name it.
    var title: String {
        switch self {
        case .topLeading: return "Top left"
        case .topTrailing: return "Top right"
        case .bottomLeading: return "Bottom left"
        case .bottomTrailing: return "Bottom right"
        }
    }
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

/// Where a layer's inset sits inside the safe rectangle.
enum LayerPlacement: Equatable, Codable, Sendable {
    /// Anchored to a corner with the scaled 24 px margin — the placement every
    /// version before 2.3 had.
    case corner(Corner)
    /// The inset's centre, normalised to the safe rectangle and top-down:
    /// (0, 0) is its top-left, (1, 1) its bottom-right. The preview, the arrow
    /// keys and the user's mental picture are all top-down, so the one flip to
    /// CoreImage's y-up space happens in `FrameGeometry` and nowhere else.
    /// Clamped so the whole inset, margin included, stays inside.
    case free(x: Double, y: Double)

    /// Encoded flat — `{"kind":"corner","corner":"…"}` / `{"kind":"free","x":…,"y":…}`
    /// — rather than Swift's synthesised nested form, so the shape is stable
    /// and a missing or unknown kind degrades to the default corner instead of
    /// failing the layer.
    private enum CodingKeys: String, CodingKey {
        case kind, corner, x, y
    }

    private static let cornerKind = "corner"
    private static let freeKind = "free"

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? Self.cornerKind
        switch kind {
        case Self.freeKind:
            self = .free(
                x: try container.decodeIfPresent(Double.self, forKey: .x) ?? 0.5,
                y: try container.decodeIfPresent(Double.self, forKey: .y) ?? 0.5)
        default:
            self = .corner(try container.decodeIfPresent(Corner.self, forKey: .corner) ?? .bottomTrailing)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .corner(let corner):
            try container.encode(Self.cornerKind, forKey: .kind)
            try container.encode(corner, forKey: .corner)
        case .free(let x, let y):
            try container.encode(Self.freeKind, forKey: .kind)
            try container.encode(x, forKey: .x)
            try container.encode(y, forKey: .y)
        }
    }
}

/// One picture-in-picture layer: a source and how its inset looks. A layer is
/// a source's role, which is why the source is required — a source-less layer
/// would occupy one of the three slots for nothing.
struct OverlayLayer: Equatable, Codable, Sendable {
    static let maximumCount = 3
    static let sizeRange: ClosedRange<Double> = 0.15...0.40
    static let cornerRadiusRange: ClosedRange<Double> = 0...24

    /// A camera or a screen. Stored under the 2.3 key `cameraUniqueID`, whose
    /// bare unique IDs decode as camera IDs unchanged.
    var sourceID: SourceID
    /// False only when the layer's source is, or was, the main source: the
    /// layer keeps its place and its settings so nothing the user arranged by
    /// hand moves by itself.
    var enabled = true
    var placement: LayerPlacement = .corner(.bottomTrailing)
    /// Inset width as a fraction of the safe rectangle's width (the output
    /// width at Widescreen); the inset is always 16:9.
    var sizeFraction: Double = 0.25
    var rotation: Rotation = .degrees0
    var isMirrored = false
    var cornerRadius: Double = 12
    var border = OverlayBorder()

    init(sourceID: SourceID, placement: LayerPlacement = .corner(.bottomTrailing)) {
        self.sourceID = sourceID
        self.placement = placement
    }

    /// The framing the processor applies inside the inset: the layer's own
    /// rotation and mirror at zoom 1, filled. A camera's main-role zoom and pan
    /// describe a full-frame shot and do not translate to a 16:9 card.
    var insetPreset: CameraPreset {
        var preset = CameraPreset()
        preset.rotation = rotation
        preset.isMirrored = isMirrored
        return preset
    }

    /// Everything but the source and `enabled` at its default — drives "Reset layer".
    var hasDefaultAppearance: Bool {
        var reference = OverlayLayer(sourceID: sourceID)
        reference.enabled = enabled
        return self == reference
    }

    /// Clamps size, radius and border, and pulls a free centre inside the
    /// travel rectangle so the inset stays within `safeArea`; a corner needs
    /// no clamp because it is derived from the same rectangle.
    func clamped(safeArea: CGRect, output: CGRect) -> OverlayLayer {
        var result = self
        result.sizeFraction = sizeFraction.clamped(to: Self.sizeRange)
        result.cornerRadius = cornerRadius.clamped(to: Self.cornerRadiusRange)
        result.border = border.clamped()
        if case .free(let x, let y) = placement {
            let center = FrameGeometry.clampedNormalizedCenter(
                CGPoint(x: x, y: y), sizeFraction: result.sizeFraction, safeArea: safeArea, output: output)
            result.placement = .free(x: Double(center.x), y: Double(center.y))
        }
        return result
    }

    /// The first corner, in the order a viewer expects a new inset to appear,
    /// not already in `taken`; bottom-right when all four are.
    static func defaultCorner(avoiding taken: Set<Corner>) -> Corner {
        let preference: [Corner] = [.bottomTrailing, .bottomLeading, .topTrailing, .topLeading]
        return preference.first { !taken.contains($0) } ?? .bottomTrailing
    }

    /// The JSON key for the source does not change: a 2.3 blob decodes with
    /// its bare unique IDs read as camera IDs.
    private enum CodingKeys: String, CodingKey {
        case sourceID = "cameraUniqueID"
        case enabled, placement, sizeFraction, rotation, isMirrored, cornerRadius, border
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Required: a layer without its source is malformed, and the outer
        // decode drops the layers rather than inventing one.
        sourceID = SourceID(rawValue: try container.decode(String.self, forKey: .sourceID))
        let defaults = OverlayLayer(sourceID: sourceID)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        placement = try container.decodeIfPresent(LayerPlacement.self, forKey: .placement) ?? defaults.placement
        sizeFraction = try container.decodeIfPresent(Double.self, forKey: .sizeFraction) ?? defaults.sizeFraction
        rotation = try container.decodeIfPresent(Rotation.self, forKey: .rotation) ?? defaults.rotation
        isMirrored = try container.decodeIfPresent(Bool.self, forKey: .isMirrored) ?? defaults.isMirrored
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
    var framing = Framing()
    var color = ColorAdjustments()
    var blur = BackgroundBlur()
    var nameTag = NameTag()
    /// Up to three, composited in order — the last is on top.
    var layers: [OverlayLayer] = []
    var beRightBack = BeRightBackCard()
    /// Transient: true when `layers[0]` was just built from a 2.2 `overlay`.
    /// The decoder cannot see the camera presets, so the model finishes that
    /// migration — the inset's rotation and mirror — and clears this.
    var migratedLegacyOverlay = false

    /// The virtual camera's frame, for clamping placements without CoreImage.
    static let outputRect = CGRect(
        x: 0, y: 0, width: CGFloat(CamCycleConstants.frameWidth), height: CGFloat(CamCycleConstants.frameHeight))

    init() {}

    /// Because this sees `framing.safeArea`, changing the safe area re-clamps
    /// every free centre in the same write, so an inset can never be left
    /// outside the new rectangle.
    func clamped() -> EffectSettings {
        var result = self
        result.camera = camera.clamped()
        result.color = color.clamped()
        result.blur = blur.clamped()
        let safeArea = framing.safeArea.rect(in: Self.outputRect)
        result.layers = layers.prefix(OverlayLayer.maximumCount).map {
            $0.clamped(safeArea: safeArea, output: Self.outputRect)
        }
        result.beRightBack = beRightBack.clamped()
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case framing, color, blur, nameTag, layers, beRightBack
        /// Decode-only: the single overlay every version before 2.3 stored.
        case overlay
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = EffectSettings()
        // Absent in every 2.0 blob; the default is the 2.0 behaviour.
        framing = try container.decodeIfPresent(Framing.self, forKey: .framing) ?? defaults.framing
        color = try container.decodeIfPresent(ColorAdjustments.self, forKey: .color) ?? defaults.color
        blur = try container.decodeIfPresent(BackgroundBlur.self, forKey: .blur) ?? defaults.blur
        nameTag = try container.decodeIfPresent(NameTag.self, forKey: .nameTag) ?? defaults.nameTag
        // `try?` here, unlike the other fields: one malformed layer must not
        // discard the rest of the blob, only the layers.
        if let decoded = try? container.decodeIfPresent([OverlayLayer].self, forKey: .layers) {
            layers = Array(decoded.prefix(OverlayLayer.maximumCount))
        } else if let legacy = try container.decodeIfPresent(LegacyOverlayLayout.self, forKey: .overlay),
            let cameraUniqueID = legacy.cameraUniqueID
        {
            // A 2.2 overlay becomes the first layer. Its rotation and mirror
            // lived in the overlay camera's preset, which only the model can
            // reach, so they are filled in there.
            var layer = OverlayLayer(sourceID: .camera(cameraUniqueID), placement: .corner(legacy.corner))
            layer.enabled = legacy.enabled
            layer.sizeFraction = legacy.sizeFraction
            layer.cornerRadius = legacy.cornerRadius
            layer.border = legacy.border
            layers = [layer]
            migratedLegacyOverlay = true
        } else {
            layers = []
        }
        beRightBack =
            try container.decodeIfPresent(BeRightBackCard.self, forKey: .beRightBack) ?? defaults.beRightBack
    }

    /// By hand so `.overlay` is never written: a 2.3 blob carries `layers` only.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(framing, forKey: .framing)
        try container.encode(color, forKey: .color)
        try container.encode(blur, forKey: .blur)
        try container.encode(nameTag, forKey: .nameTag)
        try container.encode(layers, forKey: .layers)
        try container.encode(beRightBack, forKey: .beRightBack)
    }
}

/// The 2.0–2.2 `overlay` value, read once to migrate it into `layers[0]` and
/// never written again.
private struct LegacyOverlayLayout: Decodable {
    var enabled = false
    var cameraUniqueID: String?
    var corner: Corner = .bottomTrailing
    var sizeFraction: Double = 0.25
    var cornerRadius: Double = 12
    var border = OverlayBorder()

    private enum CodingKeys: String, CodingKey {
        case enabled, cameraUniqueID, corner, sizeFraction, cornerRadius, border
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        cameraUniqueID = try container.decodeIfPresent(String.self, forKey: .cameraUniqueID)
        corner = try container.decodeIfPresent(Corner.self, forKey: .corner) ?? corner
        sizeFraction = try container.decodeIfPresent(Double.self, forKey: .sizeFraction) ?? sizeFraction
        cornerRadius = try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? cornerRadius
        border = try container.decodeIfPresent(OverlayBorder.self, forKey: .border) ?? border
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
