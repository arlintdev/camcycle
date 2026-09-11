import AVFoundation
import CoreImage
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "capture")

/// Captures from one physical camera at a time and pushes scaled frames into
/// the virtual camera.
///
/// Switching cameras is just swapping the session's input, which is why the
/// extension needs no control channel: it only ever sees a video stream.
final class CaptureEngine: NSObject {

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "dev.arlint.CamCycle.session")
    private let frameQueue = DispatchQueue(
        label: "dev.arlint.CamCycle.frames", qos: .userInitiated)

    private let sink: VirtualCameraSink
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private var scaledBufferPool: CVPixelBufferPool?

    /// Sent with every frame. Built from the same constants as the format the
    /// extension advertises, so the two are identical rather than merely
    /// compatible; deriving it from a buffer would add a bytes-per-row
    /// extension the advertised description does not have.
    private lazy var formatDescription = CamCycleConstants.makeFormatDescription()

    private var currentInput: AVCaptureDeviceInput?
    private(set) var currentDevice: AVCaptureDevice?

    /// Mirrors the outgoing image. Off by default: most conferencing apps
    /// already mirror your self-view while sending an unmirrored picture.
    var isMirrored = false

    /// When paused the session is stopped, which releases the physical camera
    /// entirely — the indicator light goes out and other apps can claim it.
    /// The selected device is remembered so resuming needs no reconfiguration.
    ///
    /// Private because it is only ever touched on the session queue; the value
    /// the UI shows is `AppModel.isPaused`, which drives this.
    private var isPaused = false

    init(sink: VirtualCameraSink) {
        self.sink = sink
        super.init()

        // Ask the camera for the format the virtual camera emits. Built-in
        // cameras and most webcams produce 420v natively, so this avoids a
        // BGRA conversion in AVFoundation that CoreImage would only have to
        // undo; for a camera that cannot, AVFoundation converts on our behalf.
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: CamCycleConstants.pixelFormat
        ]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: frameQueue)
    }

    // MARK: Permission

    func requestAccess(_ completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        case .denied, .restricted:
            completion(false)
        @unknown default:
            completion(false)
        }
    }

    // MARK: Device selection

    func use(_ device: AVCaptureDevice?) {
        sessionQueue.async {
            self.session.beginConfiguration()

            if let currentInput = self.currentInput {
                self.session.removeInput(currentInput)
                self.currentInput = nil
                self.currentDevice = nil
            }

            defer {
                self.session.commitConfiguration()
                self.updateRunState()
            }

            guard let device else {
                log.info("no camera selected")
                return
            }

            do {
                let input = try AVCaptureDeviceInput(device: device)
                guard self.session.canAddInput(input) else {
                    log.error("cannot add input for \(device.localizedName, privacy: .public)")
                    return
                }
                self.session.addInput(input)
                self.currentInput = input
                self.currentDevice = device
                log.info("now capturing from \(device.localizedName, privacy: .public)")
            } catch {
                log.error(
                    "failed to open \(device.localizedName, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
            }

            if !self.session.outputs.contains(self.output), self.session.canAddOutput(self.output) {
                self.session.addOutput(self.output)
            }
        }
    }

    func setPaused(_ paused: Bool) {
        sessionQueue.async {
            guard self.isPaused != paused else { return }
            self.isPaused = paused
            log.info("capture \(paused ? "paused" : "resumed", privacy: .public)")
            self.updateRunState()
        }
    }

    private func updateRunState() {
        let shouldRun = currentInput != nil && !isPaused
        if shouldRun, !session.isRunning {
            session.startRunning()
        } else if !shouldRun, session.isRunning {
            session.stopRunning()
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    // MARK: Scaling

    /// The RGB space frames are matched into before CoreImage applies the
    /// YCbCr matrix. BT.709 rather than sRGB: the two share primaries but not
    /// transfer curves, and the buffer is tagged 709, so this is the one space
    /// that makes the tag true.
    private static let outputColorSpace = CGColorSpace(name: CGColorSpace.itur_709)

    /// Renders `source` into a 1280x720 420v buffer, aspect-filled and centred,
    /// because the extension advertises exactly one format to its clients.
    ///
    /// CoreImage writes biplanar YCbCr directly, so there is no BGRA
    /// intermediate. `CIImage(cvPixelBuffer:)` reads the camera's own format —
    /// 420v or otherwise — using the buffer's attachments, so the input format
    /// is whatever AVFoundation found cheapest to deliver.
    private func scaled(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        let targetWidth = CGFloat(CamCycleConstants.frameWidth)
        let targetHeight = CGFloat(CamCycleConstants.frameHeight)

        if scaledBufferPool == nil {
            var pool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(
                kCFAllocatorDefault, nil,
                CamCycleConstants.pixelBufferPoolAttributes as CFDictionary, &pool)
            scaledBufferPool = pool
        }
        guard let scaledBufferPool else { return nil }

        var destination: CVPixelBuffer?
        guard
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, scaledBufferPool, &destination)
                == kCVReturnSuccess,
            let destination
        else { return nil }

        // Tagged before rendering rather than after, so nothing that looks at
        // the buffer ever sees it untagged. CoreImage encodes BT.709 video
        // range into a 720p 420v destination — measured: white Y=235, black
        // Y=16, red Y=63 — which is exactly what the tag says.
        CamCycleConstants.attachColorMetadata(to: destination)

        var image = CIImage(cvPixelBuffer: source)
        let extent = image.extent

        if isMirrored {
            image =
                image
                .transformed(by: CGAffineTransform(scaleX: -1, y: 1))
                .transformed(by: CGAffineTransform(translationX: extent.width, y: 0))
        }

        let scale = max(targetWidth / extent.width, targetHeight / extent.height)
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        image = image.transformed(
            by: CGAffineTransform(
                translationX: (targetWidth - extent.width * scale) / 2,
                y: (targetHeight - extent.height * scale) / 2))

        ciContext.render(
            image,
            to: destination,
            bounds: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight),
            colorSpace: Self.outputColorSpace)
        return destination
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

extension CaptureEngine: AVCaptureVideoDataOutputSampleBufferDelegate {

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard sink.state == .connected else { return }
        guard let source = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        guard let scaledBuffer = scaled(source) else { return }
        guard let description = formatDescription else { return }

        let hostTime = CMClockGetTime(CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(
            duration: CamCycleConstants.frameDuration,
            presentationTimeStamp: hostTime,
            decodeTimeStamp: .invalid)

        var outgoing: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: scaledBuffer,
            formatDescription: description,
            sampleTiming: &timing,
            sampleBufferOut: &outgoing)
        guard status == noErr, let outgoing else { return }

        sink.send(outgoing)
    }
}
