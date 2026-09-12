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
    private let preferredPreset: AVCaptureSession.Preset?

    // Confined to `sessionQueue`.
    private var currentInput: AVCaptureDeviceInput?
    private var isPaused = false

    /// Delivered on the delivery queue with the frame's presentation time.
    /// Set once before the first `use(_:)`.
    var onFrame: ((CVPixelBuffer, CMTime) -> Void)?

    init(
        name: String, sessionQueueLabel: String, deliveryQueue: DispatchQueue,
        preferredPreset: AVCaptureSession.Preset?
    ) {
        self.name = name
        sessionQueue = DispatchQueue(label: sessionQueueLabel)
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

            if let currentInput = self.currentInput {
                self.session.removeInput(currentInput)
                self.currentInput = nil
            }

            defer {
                self.session.commitConfiguration()
                self.updateRunState()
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
        guard let source = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(source, CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }
}
