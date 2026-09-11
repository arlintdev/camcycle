import CoreMedia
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

    // MARK: Video format

    static let frameWidth: Int32 = 1280
    static let frameHeight: Int32 = 720
    static let frameRate: Int32 = 30
    static let pixelFormat: OSType = kCVPixelFormatType_32BGRA

    static var frameDuration: CMTime {
        CMTime(value: 1, timescale: frameRate)
    }
}
