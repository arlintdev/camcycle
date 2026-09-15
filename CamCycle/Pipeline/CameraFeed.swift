import AVFoundation
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "capture")

/// One physical camera: a session, its input and a video data output.
///
/// macOS has no multi-camera session, so the main camera and the overlay
/// camera each get one of these. Switching cameras is swapping the input,
/// which is why the extension needs no control channel; pausing stops the
/// session outright, which is what releases the camera and turns its
/// indicator light off.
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

            // A preset is applied only where the device supports it; the
            // session default is whatever the camera prefers otherwise.
            if let preset = self.preferredPreset, self.session.canSetSessionPreset(preset) {
                self.session.sessionPreset = preset
            }

            if !self.session.outputs.contains(self.output), self.session.canAddOutput(self.output) {
                self.session.addOutput(self.output)
            }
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
            session.startRunning()
        } else if !shouldRun, session.isRunning {
            session.stopRunning()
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
