import CoreMedia
import CoreVideo
import Foundation

/// Values that the container app and the camera extension must agree on.
/// Both targets compile this file.
enum CamCycleConstants {

    // MARK: Identity

    static let appBundleIdentifier = "dev.arlint.CamCycle"
    static let teamIdentifier = "2S4A4V6TJD"

    /// Where the app must live for macOS to activate the extension at all,
    /// which is what makes this a usable identity check.
    static let appExecutablePath = "/Applications/CamCycle.app/Contents/MacOS/CamCycle"
    static let extensionBundleIdentifier = "dev.arlint.CamCycle.Extension"

    /// Name shown in Zoom / Meet / FaceTime camera pickers.
    static let deviceLocalizedName = "CamCycle"
    static let sourceStreamLocalizedName = "CamCycle Output"
    static let sinkStreamLocalizedName = "CamCycle Input"

    /// Stable identifiers. Changing these orphans the device in apps that
    /// remember a camera by UID, so treat them as permanent.
    static let deviceUUID = UUID(uuidString: "6F5A4C21-9E3D-4B7A-8C10-2D4E6F8A0B12")!
    static let sourceStreamUUID = UUID(uuidString: "6F5A4C21-9E3D-4B7A-8C10-2D4E6F8A0B13")!
    static let sinkStreamUUID = UUID(uuidString: "6F5A4C21-9E3D-4B7A-8C10-2D4E6F8A0B14")!

    /// `CMIODevicePropertyDeviceUID` value the app matches on.
    static var deviceUID: String { deviceUUID.uuidString }

    // MARK: Consumers

    /// A custom device property carrying how many clients are reading the
    /// source stream, as a decimal string — the value type CoreMediaIO is
    /// known to carry across for a custom property. The app reads it to
    /// release its cameras while nothing is watching. Extensions before 1.8
    /// do not publish it, and the app treats its absence as "in use".
    static let consumerCountPropertyName = "4cc_cnsm_glob_0000"
    /// The same property's selector, `'cnsm'`, for the CMIOObject API.
    static let consumerCountPropertySelector: UInt32 = 0x636E_736D

    // MARK: Video format

    static let frameWidth: Int32 = 1280
    static let frameHeight: Int32 = 720
    static let frameRate: Int32 = 30

    /// NV12, video range — `420v`. BGRA would be simpler to draw into, but
    /// Chromium's macOS capture (Chrome, Slack, Discord, every Electron app)
    /// recognises only 420v/420f, yuvs, 2vuy and MJPEG, and a device whose
    /// formats are all unrecognised is left out of its camera picker entirely.
    /// 420v is also what built-in cameras and most webcams deliver natively, so
    /// it is the cheapest format to relay as well as the most compatible.
    static let pixelFormat: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

    /// How every outgoing frame's YCbCr is to be read: BT.709 primaries,
    /// transfer function and matrix, the HD video convention. Attached to each
    /// pixel buffer so a consumer converts back to RGB with the matrix the frame
    /// was encoded with; left untagged it would have to guess, and a 601 guess
    /// visibly shifts reds and greens.
    ///
    /// Keyed by the CVImageBuffer attachment keys. CoreMedia uses the same
    /// strings for its `kCMFormatDescriptionExtension_*` keys, which is why a
    /// format description derived from a tagged buffer carries them across.
    static let colorAttachments: [CFString: Any] = [
        kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2,
        kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
        kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
    ]

    /// `colorAttachments` keyed the way a `CMFormatDescription` expects, for
    /// the format the extension advertises. The two must describe the same
    /// thing: a consumer compares the advertised format with what arrives.
    static let formatDescriptionExtensions: [CFString: Any] = [
        kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
        kCMFormatDescriptionExtension_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
        kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2,
    ]

    /// The one format the virtual camera speaks, as both sides describe it: the
    /// extension advertises this, and the app sends it with every frame. Built
    /// in one place so the promised format and the delivered one are identical
    /// rather than merely compatible — a description derived from a buffer
    /// would pick up a bytes-per-row extension the advertised one lacks.
    static func makeFormatDescription() -> CMFormatDescription? {
        var description: CMFormatDescription?
        CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: pixelFormat,
            width: frameWidth,
            height: frameHeight,
            extensions: formatDescriptionExtensions as CFDictionary,
            formatDescriptionOut: &description)
        return description
    }

    /// Attributes for a pool of frame-sized 420v buffers. Shared so the app's
    /// scaled frames and the extension's placeholder are allocated identically;
    /// IOSurface backing is what lets a frame cross the process boundary
    /// without being copied.
    static var pixelBufferPoolAttributes: [String: Any] {
        [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferWidthKey as String: Int(frameWidth),
            kCVPixelBufferHeightKey as String: Int(frameHeight),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
    }

    /// `colorAttachments` bridged to CoreFoundation once. Bridging a Swift
    /// dictionary allocates a wrapper object each time, and the app tags every
    /// outgoing frame, so the bridge is paid here rather than thirty times a
    /// second on the capture path.
    private static let colorAttachmentsDictionary: CFDictionary = colorAttachments as CFDictionary

    /// Tags a buffer with `colorAttachments`. `.shouldPropagate` so the tags
    /// follow the frame into whatever CoreMedia derives from it.
    static func attachColorMetadata(to buffer: CVPixelBuffer) {
        CVBufferSetAttachments(buffer, colorAttachmentsDictionary, .shouldPropagate)
    }

    static var frameDuration: CMTime {
        CMTime(value: 1, timescale: frameRate)
    }
}
