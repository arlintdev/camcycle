import AVFoundation
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "capture")

/// One physical camera: a session, its input and a video data output.
///
/// macOS has no multi-camera session, so the main camera and each overlay
/// camera get one of these. Switching cameras is swapping the input, which is
/// why the extension needs no control channel; pausing stops the session
/// outright, which is what releases the camera and turns its indicator light
/// off.
final class CameraFeed: NSObject {

    private let name: String
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let sessionQueue: DispatchQueue
    private let deliveryQueue: DispatchQueue
    private let preferredPreset: AVCaptureSession.Preset?

    // Confined to `sessionQueue`.
    private var currentInput: AVCaptureDeviceInput?
    private var isPaused = false
    /// The smallest source the consumer can use; nil leaves the choice to the
    /// session preset.
    private var minimumDimensions: CMVideoDimensions?

    /// Delivered on the delivery queue with the unique ID of the camera that
    /// produced the frame and the frame's presentation time. The camera is
    /// read from the frame's own connection rather than from `currentInput`:
    /// a swap is committed on the session queue while frames from the camera
    /// being removed may still be queued for delivery, and only the
    /// connection names those correctly. Set once before the first `use(_:)`.
    var onFrame: ((CVPixelBuffer, String, CMTime) -> Void)?

    init(
        name: String, sessionQueueLabel: String, deliveryQueue: DispatchQueue,
        preferredPreset: AVCaptureSession.Preset?
    ) {
        self.name = name
        sessionQueue = DispatchQueue(label: sessionQueueLabel)
        self.deliveryQueue = deliveryQueue
        self.preferredPreset = preferredPreset
        super.init()

        // Ask the camera for the format the virtual camera emits. Built-in
        // cameras and most webcams produce 420v natively, so this avoids a
        // BGRA conversion in AVFoundation that CoreImage would only have to
        // undo; for a camera that cannot, AVFoundation converts on our behalf.
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: CamCycleConstants.pixelFormat
        ]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: deliveryQueue)
    }

    /// Any thread. Nil removes the input and stops the session.
    func use(_ device: AVCaptureDevice?) {
        sessionQueue.async {
            self.session.beginConfiguration()

            let removedInput = self.currentInput
            if let removedInput {
                self.session.removeInput(removedInput)
                self.currentInput = nil
            }

            defer {
                self.session.commitConfiguration()
                self.updateRunState()
                // A port's back-reference to its input is unowned, and the
                // delegate reads it to name the frame's camera. Frames from
                // the removed input can still be queued for delivery behind
                // this commit, so the input is released on that queue after
                // them rather than here, where it could be gone before they run.
                if let removedInput {
                    self.deliveryQueue.async { withExtendedLifetime(removedInput) {} }
                }
            }

            guard let device else {
                log.info("\(self.name, privacy: .public): no camera")
                return
            }

            do {
                let input = try AVCaptureDeviceInput(device: device)
                guard self.session.canAddInput(input) else {
                    log.error("\(self.name, privacy: .public): cannot add input for \(device.localizedName, privacy: .public)")
                    return
                }
                self.session.addInput(input)
                self.currentInput = input
                log.info("\(self.name, privacy: .public): now capturing from \(device.localizedName, privacy: .public)")
            } catch {
                log.error(
                    "\(self.name, privacy: .public): failed to open \(device.localizedName, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
            }

            self.applyFormat(to: device)

            if !self.session.outputs.contains(self.output), self.session.canAddOutput(self.output) {
                self.session.addOutput(self.output)
            }
        }
    }

    /// Any thread. The smallest source the consumer can use — for an overlay,
    /// its inset's size — so the camera runs the cheapest format that still
    /// has a pixel for every pixel drawn. A camera already attached is
    /// reconfigured only when the choice actually changes, which happens at a
    /// handful of size thresholds rather than on every step of a slider.
    func setMinimumDimensions(_ dimensions: CMVideoDimensions) {
        sessionQueue.async {
            if let current = self.minimumDimensions,
                current.width == dimensions.width, current.height == dimensions.height
            {
                return
            }
            self.minimumDimensions = dimensions
            guard let device = self.currentInput?.device else { return }
            self.applyFormat(to: device)
        }
    }

    /// A stopped session releases the camera; the input stays attached so
    /// resuming needs no reconfiguration.
    func setPaused(_ paused: Bool) {
        sessionQueue.async {
            guard self.isPaused != paused else { return }
            self.isPaused = paused
            log.info("\(self.name, privacy: .public): \(paused ? "paused" : "resumed", privacy: .public)")
            self.updateRunState()
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func updateRunState() {
        let shouldRun = currentInput != nil && !isPaused
        if shouldRun, !session.isRunning {
            // Re-checked on every start, so a format the session may have
            // reset while stopped is put back before frames flow; a no-op
            // when nothing changed.
            if let device = currentInput?.device { applyFormat(to: device) }
            session.startRunning()
        } else if !shouldRun, session.isRunning {
            session.stopRunning()
        }
    }

    /// Session queue. With a minimum size the device runs the format the
    /// chooser picks; on macOS a format set on the device outranks the
    /// session preset, which is left untouched so a device that falls back to
    /// the preset later is not reconfigured twice. The frame rate is capped at
    /// the pipeline's, since a 60 fps camera would only have every other frame
    /// dropped by the latest-wins slot after being decoded. Without a minimum,
    /// or when the device offers nothing suitable, the preset applies as it
    /// always has. Touches the device only when something would change.
    private func applyFormat(to device: AVCaptureDevice) {
        guard let minimum = minimumDimensions,
            let format = CaptureFormatChooser.format(
                for: device, minimum: minimum, frameRate: CamCycleConstants.frameRate)
        else {
            // A preset is applied only where the device supports it; the
            // session default is whatever the camera prefers otherwise.
            if let preset = preferredPreset, session.sessionPreset != preset, session.canSetSessionPreset(preset) {
                session.sessionPreset = preset
            }
            return
        }

        let formatChanges = !CMFormatDescriptionEqual(
            device.activeFormat.formatDescription, otherFormatDescription: format.formatDescription)
        let frameDuration = CamCycleConstants.frameDuration
        let rate = Double(CamCycleConstants.frameRate)
        let capsFrameRate = format.videoSupportedFrameRateRanges.contains {
            $0.minFrameRate <= rate && rate <= $0.maxFrameRate
        }
        let durationChanges = capsFrameRate && device.activeVideoMinFrameDuration != frameDuration
        guard formatChanges || durationChanges else { return }

        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if formatChanges {
                device.activeFormat = format
            }
            // After the format, which resets the durations to its defaults.
            if capsFrameRate {
                device.activeVideoMinFrameDuration = frameDuration
            }
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            log.info(
                "\(self.name, privacy: .public): \(device.localizedName, privacy: .public) at \(size.width)×\(size.height) for a \(minimum.width)×\(minimum.height) inset"
            )
        } catch {
            log.error(
                "\(self.name, privacy: .public): could not configure \(device.localizedName, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
        }
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

extension CameraFeed: AVCaptureVideoDataOutputSampleBufferDelegate {

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        // A data output's connection is fed by exactly one device input, so
        // the port names the camera even for a frame delivered after that
        // input was swapped out.
        guard let source = CMSampleBufferGetImageBuffer(sampleBuffer),
            let device = (connection.inputPorts.first?.input as? AVCaptureDeviceInput)?.device
        else { return }
        onFrame?(source, device.uniqueID, CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }
}
