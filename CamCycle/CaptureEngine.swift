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
    private var formatDescription: CMFormatDescription?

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

    /// Renders `source` into a 1280x720 BGRA buffer, aspect-filled and centred,
    /// because the extension advertises exactly one format to its clients.
    private func scaled(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        let targetWidth = CGFloat(CamCycleConstants.frameWidth)
        let targetHeight = CGFloat(CamCycleConstants.frameHeight)

        if scaledBufferPool == nil {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: CamCycleConstants.pixelFormat,
                kCVPixelBufferWidthKey as String: Int(targetWidth),
                kCVPixelBufferHeightKey as String: Int(targetHeight),
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ]
            var pool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
            scaledBufferPool = pool
        }
        guard let scaledBufferPool else { return nil }

        var destination: CVPixelBuffer?
        guard
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, scaledBufferPool, &destination)
                == kCVReturnSuccess,
            let destination
        else { return nil }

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
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return destination
    }

    private func formatDescription(for pixelBuffer: CVPixelBuffer) -> CMFormatDescription? {
        if let formatDescription { return formatDescription }
        var created: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer,
            formatDescriptionOut: &created)
        formatDescription = created
        return created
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
        guard let description = formatDescription(for: scaledBuffer) else { return }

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
