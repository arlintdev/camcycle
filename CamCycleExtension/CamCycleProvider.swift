import CoreGraphics
import CoreMedia
import CoreText
import Security
import CoreMediaIO
import Foundation
import IOKit.audio
import os.log

private let log = Logger(subsystem: CamCycleConstants.extensionBundleIdentifier, category: "provider")

// MARK: - Device

/// Publishes the `CamCycle` virtual camera.
///
/// The device owns two streams. The *source* stream is what other applications
/// consume. The *sink* stream is a private inbox that only the container app is
/// allowed to open; whatever arrives there is relayed straight to the source.
/// When nothing is feeding the sink, a placeholder card is emitted instead so
/// the camera never appears frozen or black.
final class CamCycleDeviceSource: NSObject, CMIOExtensionDeviceSource {

    private(set) var device: CMIOExtensionDevice!

    private var sourceStream: CMIOExtensionStream!
    private var sinkStream: CMIOExtensionStream!
    private var sourceStreamSource: CamCycleSourceStreamSource!
    private var sinkStreamSource: CamCycleSinkStreamSource!

    private let formatDescription: CMFormatDescription
    private let streamFormat: CMIOExtensionStreamFormat

    /// Serializes every mutation of streaming state and every `send`.
    private let queue = DispatchQueue(label: "dev.arlint.CamCycle.device", qos: .userInitiated)

    private var sourceReaderCount = 0
    private var sinkFeeding = false
    /// Host time of the last relayed frame, used to notice a feed that has
    /// gone quiet without the sink stream being closed — a paused app, or one
    /// that crashed. Without this the virtual camera holds the last frame
    /// indefinitely and looks live when it is not.
    private var lastRelayHostTime: UInt64 = 0
    private var placeholderTimer: DispatchSourceTimer?
    private var placeholderPool: CVPixelBufferPool?
    private var sequenceNumber: UInt64 = 0

    override init() {
        var description: CMFormatDescription?
        CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: CamCycleConstants.pixelFormat,
            width: CamCycleConstants.frameWidth,
            height: CamCycleConstants.frameHeight,
            extensions: nil,
            formatDescriptionOut: &description)
        guard let description else {
            fatalError("CamCycle: unable to create the video format description")
        }
        formatDescription = description
        streamFormat = CMIOExtensionStreamFormat(
            formatDescription: description,
            maxFrameDuration: CamCycleConstants.frameDuration,
            minFrameDuration: CamCycleConstants.frameDuration,
            validFrameDurations: nil)

        super.init()

        device = CMIOExtensionDevice(
            localizedName: CamCycleConstants.deviceLocalizedName,
            deviceID: CamCycleConstants.deviceUUID,
            legacyDeviceID: CamCycleConstants.deviceUID,
            source: self)

        sourceStreamSource = CamCycleSourceStreamSource(device: self, format: streamFormat)
        sourceStream = CMIOExtensionStream(
            localizedName: CamCycleConstants.sourceStreamLocalizedName,
            streamID: CamCycleConstants.sourceStreamUUID,
            direction: .source,
            clockType: .hostTime,
            source: sourceStreamSource)

        sinkStreamSource = CamCycleSinkStreamSource(device: self, format: streamFormat)
        sinkStream = CMIOExtensionStream(
            localizedName: CamCycleConstants.sinkStreamLocalizedName,
            streamID: CamCycleConstants.sinkStreamUUID,
            direction: .sink,
            clockType: .hostTime,
            source: sinkStreamSource)

        sinkStreamSource.stream = sinkStream

        do {
            try device.addStream(sourceStream)
            try device.addStream(sinkStream)
        } catch {
            fatalError("CamCycle: unable to add a stream to the device: \(error)")
        }
    }

    // MARK: CMIOExtensionDeviceSource

    var availableProperties: Set<CMIOExtensionProperty> {
        [.deviceTransportType, .deviceModel]
    }

    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws
        -> CMIOExtensionDeviceProperties
    {
        let deviceProperties = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) {
            deviceProperties.transportType = kIOAudioDeviceTransportTypeVirtual
        }
        if properties.contains(.deviceModel) {
            deviceProperties.model = CamCycleConstants.deviceLocalizedName
        }
        return deviceProperties
    }

    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {
        // Every property this device exposes is read-only.
    }

    // MARK: Source stream lifecycle

    func startSourceStream() {
        queue.async {
            self.sourceReaderCount += 1
            guard self.sourceReaderCount == 1 else { return }
            log.info("source stream started")
            self.startPlaceholderTimer()
        }
    }

    func stopSourceStream() {
        queue.async {
            self.sourceReaderCount = max(0, self.sourceReaderCount - 1)
            guard self.sourceReaderCount == 0 else { return }
            log.info("source stream stopped")
            self.placeholderTimer?.cancel()
            self.placeholderTimer = nil
        }
    }

    // MARK: Sink stream lifecycle

    func sinkDidStart() {
        queue.async {
            self.sinkFeeding = true
            self.lastRelayHostTime = 0
            log.info("sink stream started — relaying live frames")
        }
    }

    func sinkDidStop() {
        queue.async {
            self.sinkFeeding = false
            log.info("sink stream stopped — falling back to the placeholder card")
        }
    }

    /// Relays one frame received on the sink stream out to consuming apps.
    func relay(_ sampleBuffer: CMSampleBuffer) {
        queue.async {
            guard self.sourceReaderCount > 0 else { return }
            self.lastRelayHostTime = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            self.sourceStream.send(
                sampleBuffer,
                discontinuity: [],
                hostTimeInNanoseconds: UInt64(
                    CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
                        * Double(NSEC_PER_SEC)))
        }
    }

    // MARK: Placeholder frames

    private func startPlaceholderTimer() {
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(
            deadline: .now(),
            repeating: 1.0 / Double(CamCycleConstants.frameRate),
            leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            guard !self.sinkFeeding || self.feedHasStalled else { return }
            self.sendPlaceholderFrame()
        }
        timer.resume()
        placeholderTimer = timer
    }

    /// True when the sink is open but no frame has arrived recently.
    private var feedHasStalled: Bool {
        guard lastRelayHostTime != 0 else { return true }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        return now &- lastRelayHostTime > Self.stallThresholdNanoseconds
    }

    private static let stallThresholdNanoseconds: UInt64 = 1_500_000_000

    private func sendPlaceholderFrame() {
        guard let pixelBuffer = makePlaceholderPixelBuffer() else { return }

        let hostTime = CMClockGetTime(CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(
            duration: CamCycleConstants.frameDuration,
            presentationTimeStamp: hostTime,
            decodeTimeStamp: .invalid)

        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: formatDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer)
        guard status == noErr, let sampleBuffer else { return }

        sequenceNumber &+= 1
        sourceStream.send(
            sampleBuffer,
            discontinuity: [],
            hostTimeInNanoseconds: UInt64(hostTime.seconds * Double(NSEC_PER_SEC)))
    }

    private func makePlaceholderPixelBuffer() -> CVPixelBuffer? {
        if placeholderPool == nil {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: CamCycleConstants.pixelFormat,
                kCVPixelBufferWidthKey as String: Int(CamCycleConstants.frameWidth),
                kCVPixelBufferHeightKey as String: Int(CamCycleConstants.frameHeight),
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ]
            var pool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(
                kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
            placeholderPool = pool
        }
        guard let placeholderPool else { return nil }

        var pixelBuffer: CVPixelBuffer?
        guard
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, placeholderPool, &pixelBuffer)
                == kCVReturnSuccess,
            let pixelBuffer
        else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(pixelBuffer),
                width: CVPixelBufferGetWidth(pixelBuffer),
                height: CVPixelBufferGetHeight(pixelBuffer),
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }

        let bounds = CGRect(
            x: 0, y: 0,
            width: CGFloat(CamCycleConstants.frameWidth),
            height: CGFloat(CamCycleConstants.frameHeight))
        context.setFillColor(CGColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1))
        context.fill(bounds)

        drawCenteredText(
            "CamCycle", in: context, bounds: bounds, fontSize: 64, yOffset: 24,
            gray: 0.92)
        drawCenteredText(
            "No camera is being shared", in: context, bounds: bounds, fontSize: 26,
            yOffset: -48, gray: 0.55)

        return pixelBuffer
    }

    private func drawCenteredText(
        _ text: String, in context: CGContext, bounds: CGRect, fontSize: CGFloat,
        yOffset: CGFloat, gray: CGFloat
    ) {
        // CoreText rather than AppKit: a camera extension has no UI frameworks.
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: CGColor(gray: gray, alpha: 1),
        ]
        guard
            let attributed = CFAttributedStringCreate(
                kCFAllocatorDefault, text as CFString, attributes as CFDictionary)
        else { return }
        let line = CTLineCreateWithAttributedString(attributed)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.textPosition = CGPoint(
            x: (bounds.width - CGFloat(width)) / 2,
            y: bounds.midY + yOffset)
        CTLineDraw(line, context)
    }
}

// MARK: - Source stream

/// The stream other applications read from.
final class CamCycleSourceStreamSource: NSObject, CMIOExtensionStreamSource {

    private weak var device: CamCycleDeviceSource?
    private let format: CMIOExtensionStreamFormat

    init(device: CamCycleDeviceSource, format: CMIOExtensionStreamFormat) {
        self.device = device
        self.format = format
        super.init()
    }

    var formats: [CMIOExtensionStreamFormat] { [format] }

    var activeFormatIndex: Int = 0 {
        didSet {
            if activeFormatIndex != 0 {
                log.error("CamCycle publishes a single format; index \(self.activeFormatIndex) is invalid")
                activeFormatIndex = 0
            }
        }
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.streamActiveFormatIndex, .streamFrameDuration]
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws
        -> CMIOExtensionStreamProperties
    {
        let streamProperties = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) {
            streamProperties.activeFormatIndex = 0
        }
        if properties.contains(.streamFrameDuration) {
            streamProperties.frameDuration = CamCycleConstants.frameDuration
        }
        return streamProperties
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {
        if let index = streamProperties.activeFormatIndex {
            activeFormatIndex = index
        }
    }

    /// Any application may read the virtual camera — that is the point of it.
    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool { true }

    func startStream() throws { device?.startSourceStream() }

    func stopStream() throws { device?.stopSourceStream() }
}

// MARK: - Sink stream

/// The private inbox the container app writes frames into.
final class CamCycleSinkStreamSource: NSObject, CMIOExtensionStreamSource {

    private weak var device: CamCycleDeviceSource?
    private let format: CMIOExtensionStreamFormat
    private var consuming = false

    /// Captured in `authorizedToStartStream`; `consumeSampleBuffer` needs it.
    private var client: CMIOExtensionClient?

    /// Assigned once the owning `CMIOExtensionStream` exists.
    weak var stream: CMIOExtensionStream?

    init(device: CamCycleDeviceSource, format: CMIOExtensionStreamFormat) {
        self.device = device
        self.format = format
        super.init()
    }

    var formats: [CMIOExtensionStreamFormat] { [format] }

    var activeFormatIndex: Int = 0

    var availableProperties: Set<CMIOExtensionProperty> {
        [.streamActiveFormatIndex, .streamFrameDuration, .streamSinkBufferQueueSize,
         .streamSinkBuffersRequiredForStartup]
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws
        -> CMIOExtensionStreamProperties
    {
        let streamProperties = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) {
            streamProperties.activeFormatIndex = 0
        }
        if properties.contains(.streamFrameDuration) {
            streamProperties.frameDuration = CamCycleConstants.frameDuration
        }
        if properties.contains(.streamSinkBufferQueueSize) {
            streamProperties.sinkBufferQueueSize = 6
        }
        if properties.contains(.streamSinkBuffersRequiredForStartup) {
            streamProperties.sinkBuffersRequiredForStartup = 1
        }
        return streamProperties
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {
        if let index = streamProperties.activeFormatIndex {
            activeFormatIndex = index
        }
    }

    /// Only the CamCycle app may push frames into the virtual camera. Without
    /// this check any process on the machine could impersonate the user's video.
    ///
    /// `signingID` is documented but comes back nil in practice, so the real
    /// check is against the connecting process's code signature.
    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        log.info(
            "sink access requested by pid \(client.pid) signingID \(client.signingID ?? "nil", privacy: .public)"
        )

        if client.signingID == CamCycleConstants.appBundleIdentifier {
            self.client = client
            return true
        }

        guard Self.processIsCamCycle(pid: client.pid) else {
            log.error("refused sink access to pid \(client.pid)")
            return false
        }

        self.client = client
        return true
    }

    /// Verifies that `pid` really is the CamCycle app.
    ///
    /// Code-signature verification is the check we want, but a sandboxed
    /// extension is denied it (`SecCodeCopyGuestWithAttributes` returns
    /// 100001, which is EPERM), so fall back to the executable path. Only
    /// something that can already write to /Applications could spoof that.
    private static func processIsCamCycle(pid: pid_t) -> Bool {
        var code: SecCode?
        let attributes = [kSecGuestAttributePid: NSNumber(value: pid)] as CFDictionary
        let copyStatus = SecCodeCopyGuestWithAttributes(nil, attributes, [], &code)

        if copyStatus == errSecSuccess, let code {
            let text = "identifier \"" + CamCycleConstants.appBundleIdentifier + "\""
                + " and anchor apple generic"
                + " and certificate leaf[subject.OU] = \"" + CamCycleConstants.teamIdentifier + "\""
            var requirement: SecRequirement?
            if SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
                let requirement
            {
                let validity = SecCodeCheckValidity(code, [], requirement)
                if validity == errSecSuccess { return true }
                log.error("pid \(pid) failed the code signing requirement: \(validity)")
                return false
            }
        } else {
            log.info("code signing check unavailable (status \(copyStatus)); using the executable path")
        }

        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else {
            log.error("proc_pidpath failed for pid \(pid): \(errno)")
            return false
        }
        let path = String(cString: buffer)
        log.info("client pid \(pid) executable: \(path, privacy: .public)")
        return path == CamCycleConstants.appExecutablePath
    }

    func startStream() throws {
        guard let stream, let client else { return }
        consuming = true
        device?.sinkDidStart()
        consumeNextBuffer(from: stream, client: client)
    }

    func stopStream() throws {
        consuming = false
        device?.sinkDidStop()
    }

    private func consumeNextBuffer(from stream: CMIOExtensionStream, client: CMIOExtensionClient) {
        guard consuming else { return }
        stream.consumeSampleBuffer(from: client) {
            [weak self] sampleBuffer, sequenceNumber, _, _, error in
            guard let self else { return }
            if let error {
                log.error("sink consume failed: \(error.localizedDescription, privacy: .public)")
            }
            if let sampleBuffer {
                self.device?.relay(sampleBuffer)
                let output = CMIOExtensionScheduledOutput(
                    sequenceNumber: sequenceNumber,
                    hostTimeInNanoseconds: UInt64(
                        CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
                            * Double(NSEC_PER_SEC)))
                stream.notifyScheduledOutputChanged(output)
            }
            self.consumeNextBuffer(from: stream, client: client)
        }
    }
}

// MARK: - Provider

final class CamCycleProviderSource: NSObject, CMIOExtensionProviderSource {

    private(set) var provider: CMIOExtensionProvider!
    private var deviceSource: CamCycleDeviceSource!

    init(clientQueue: DispatchQueue?) {
        super.init()
        provider = CMIOExtensionProvider(source: self, clientQueue: clientQueue)
        deviceSource = CamCycleDeviceSource()
        do {
            try provider.addDevice(deviceSource.device)
        } catch {
            fatalError("CamCycle: unable to publish the virtual camera: \(error)")
        }
    }

    func connect(to client: CMIOExtensionClient) throws {
        log.info("client connected: \(client.signingID ?? "unknown", privacy: .public)")
    }

    func disconnect(from client: CMIOExtensionClient) {
        log.info("client disconnected: \(client.signingID ?? "unknown", privacy: .public)")
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.providerManufacturer]
    }

    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws
        -> CMIOExtensionProviderProperties
    {
        let providerProperties = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerManufacturer) {
            providerProperties.manufacturer = "arlint.dev"
        }
        return providerProperties
    }

    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {
        // No writable provider properties.
    }
}
