import CoreMedia
import CoreMediaIO
import Foundation
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "sink")

/// Writes frames into the CamCycle system extension's sink stream over
/// CoreMediaIO.
///
/// The extension publishes two streams. This finds the sink one — preferring a
/// name match and falling back to the stream direction — opens its buffer queue
/// and enqueues sample buffers. Everything else in the app is plain AVFoundation.
final class VirtualCameraSink {

    enum State: Equatable {
        /// No CamCycle device published — the extension is not installed.
        case notFound
        /// The device exists but the sink stream is not open, so no frames flow.
        case deviceOnly
        /// Frames are reaching the virtual camera.
        case connected
    }

    private(set) var state: State = .notFound
    var onStateChange: ((State) -> Void)?

    /// How many clients are reading the virtual camera, as the extension
    /// reports it. Nil while not connected, and for an extension older than
    /// 1.8, which does not report it.
    private(set) var consumerCount: Int?
    /// Main thread.
    var onConsumerCountChange: ((Int?) -> Void)?

    private var deviceID: CMIODeviceID?
    private var streamID: CMIOStreamID?
    private var queue: CMSimpleQueue?
    private var reconnectTimer: DispatchSourceTimer?
    private var consumerTimer: DispatchSourceTimer?

    private let lock = NSLock()
    private var droppedFrames = 0

    /// Host time of the last frame the extension accepted. When the queue stays
    /// full past `stallThreshold` the far end has stopped draining it — the
    /// extension was replaced or died — even though the device object may still
    /// be listed, so this is the liveness signal, not the device ID.
    private var lastAcceptedHostTime: UInt64 = 0
    private var stallReconnectScheduled = false
    private static let stallThresholdNanoseconds: UInt64 = 2_000_000_000

    private var deviceListListener: CMIOObjectPropertyListenerBlock?

    // MARK: Lifecycle

    /// Begins looking for the extension, retrying until it appears. The
    /// extension can take a few seconds to launch after activation, and it
    /// disappears while the user is uninstalling it.
    func start() {
        installDeviceListListener()
        connectIfPossible()
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.connectIfPossible() }
        timer.resume()
        reconnectTimer = timer

        // A property read is one round trip to the extension; twice a second
        // keeps the gap between an app opening the camera and frames arriving
        // short without a listener whose removal could race its callback.
        let consumers = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        consumers.schedule(deadline: .now(), repeating: .milliseconds(500), leeway: .milliseconds(100))
        consumers.setEventHandler { [weak self] in self?.refreshConsumerCount() }
        consumers.resume()
        consumerTimer = consumers
    }

    func stop() {
        reconnectTimer?.cancel()
        reconnectTimer = nil
        consumerTimer?.cancel()
        consumerTimer = nil
        removeDeviceListListener()
        disconnect()
    }

    /// Drops the current connection and rediscovers the device. Called when
    /// something external — the extension being replaced, the device list
    /// changing — makes the existing stream untrustworthy.
    func forceReconnect(reason: String) {
        log.info("reconnecting: \(reason, privacy: .public)")
        disconnect()
        connectIfPossible()
    }

    // MARK: Device list changes

    /// CoreMediaIO tells clients when devices come and go. An extension update
    /// looks like a removal followed by an addition, and the new device may
    /// reuse the old object ID, so the notification is the reliable cue.
    private func installDeviceListListener() {
        var address = Self.address(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        let listener: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.forceReconnect(reason: "device list changed")
        }
        let status = CMIOObjectAddPropertyListenerBlock(
            CMIOObjectID(kCMIOObjectSystemObject), &address, .global(qos: .utility), listener)
        if status == noErr {
            deviceListListener = listener
        } else {
            log.error("could not listen for device list changes: \(status)")
        }
    }

    private func removeDeviceListListener() {
        guard let deviceListListener else { return }
        var address = Self.address(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        CMIOObjectRemovePropertyListenerBlock(
            CMIOObjectID(kCMIOObjectSystemObject), &address, .global(qos: .utility), deviceListListener)
        self.deviceListListener = nil
    }

    private func disconnect() {
        lock.lock()
        defer { lock.unlock() }
        if let deviceID, let streamID {
            CMIODeviceStopStream(deviceID, streamID)
        }
        deviceID = nil
        streamID = nil
        queue = nil
        lastAcceptedHostTime = 0
        stallReconnectScheduled = false
        setState(.notFound)
        setConsumerCount(nil)
    }

    /// Called with `lock` held.
    private func setConsumerCount(_ count: Int?) {
        guard consumerCount != count else { return }
        consumerCount = count
        log.info("virtual camera readers: \(count.map(String.init) ?? "unknown", privacy: .public)")
        let handler = onConsumerCountChange
        DispatchQueue.main.async { handler?(count) }
    }

    private func refreshConsumerCount() {
        lock.lock()
        defer { lock.unlock() }
        guard let deviceID, state == .connected else {
            setConsumerCount(nil)
            return
        }
        let value = Self.stringProperty(deviceID, CamCycleConstants.consumerCountPropertySelector)
        setConsumerCount(value.flatMap { Int($0) })
    }

    private func setState(_ newState: State) {
        guard state != newState else { return }
        state = newState
        let handler = onStateChange
        DispatchQueue.main.async { handler?(newState) }
    }

    // MARK: Discovery

    private func connectIfPossible() {
        lock.lock()
        defer { lock.unlock() }

        // Already connected and the device is still present: nothing to do.
        if let deviceID, Self.deviceIDs().contains(deviceID) { return }
        if deviceID != nil {
            log.info("virtual camera disappeared; will retry")
            self.deviceID = nil
            streamID = nil
            queue = nil
            setState(.notFound)
            setConsumerCount(nil)
        }

        guard let device = Self.findCamCycleDevice() else {
            if state != .notFound { log.info("CamCycle device not published; waiting") }
            setState(.notFound)
            return
        }
        setState(.deviceOnly)

        guard let sink = Self.findSinkStream(of: device) else {
            log.error("found the CamCycle device but not its sink stream")
            return
        }

        guard let simpleQueue = Self.copyBufferQueue(of: sink) else { return }

        let startStatus = CMIODeviceStartStream(device, sink)
        guard startStatus == noErr else {
            log.error("CMIODeviceStartStream failed with status \(startStatus)")
            return
        }

        deviceID = device
        streamID = sink
        queue = simpleQueue
        lastAcceptedHostTime = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        log.info("connected to the CamCycle sink stream")
        setState(.connected)
    }

    private static func findCamCycleDevice() -> CMIODeviceID? {
        deviceIDs().first { device in
            stringProperty(device, CMIOObjectPropertySelector(kCMIODevicePropertyDeviceUID)) == CamCycleConstants.deviceUID
        }
    }

    /// Invoked by the stream after it drains a buffer. Nothing to do — frames
    /// are pushed as they arrive — but the callback must be non-nil: passing
    /// NULL means "unregister", and the call then succeeds with no queue.
    private static let queueAlteredProc: CMIODeviceStreamQueueAlteredProc = { _, _, _ in }

    private static func copyBufferQueue(of stream: CMIOStreamID) -> CMSimpleQueue? {
        var unmanagedQueue: Unmanaged<CMSimpleQueue>?
        let status = CMIOStreamCopyBufferQueue(stream, queueAlteredProc, nil, &unmanagedQueue)
        guard status == noErr else {
            log.error("CMIOStreamCopyBufferQueue failed with status \(status)")
            return nil
        }
        guard let queue = unmanagedQueue?.takeRetainedValue() else {
            log.error("CMIOStreamCopyBufferQueue returned no queue")
            return nil
        }
        return queue
    }

    private static func findSinkStream(of device: CMIODeviceID) -> CMIOStreamID? {
        let streams: [CMIOStreamID] = arrayProperty(device, CMIOObjectPropertySelector(kCMIODevicePropertyStreams))
        guard !streams.isEmpty else { return nil }

        for (index, stream) in streams.enumerated() {
            let name = stringProperty(stream, CMIOObjectPropertySelector(kCMIOObjectPropertyName)) ?? "<unnamed>"
            let direction: [UInt32] = arrayProperty(stream, CMIOObjectPropertySelector(kCMIOStreamPropertyDirection))
            log.info(
                "stream \(index): id=\(stream) name=\(name, privacy: .public) direction=\(direction.first.map(String.init) ?? "none", privacy: .public)"
            )
        }

        // Preferred: match the name the extension gave the stream.
        if let named = streams.first(where: {
            stringProperty($0, CMIOObjectPropertySelector(kCMIOObjectPropertyName)) == CamCycleConstants.sinkStreamLocalizedName
        }) {
            return named
        }

        // Fallback. Measured on macOS 26: the source stream reports direction 1
        // and the sink reports 0, which is the reverse of what the header
        // wording suggests, so this is deliberately keyed to the observed value.
        if let directed = streams.first(where: {
            arrayProperty($0, CMIOObjectPropertySelector(kCMIOStreamPropertyDirection)).first == UInt32(0)
        }) {
            return directed
        }

        // Last resort: the extension adds the source first, then the sink.
        return streams.count > 1 ? streams[1] : nil
    }

    private static func deviceIDs() -> [CMIODeviceID] {
        arrayProperty(CMIOObjectID(kCMIOObjectSystemObject), CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
    }

    // MARK: Frame delivery

    /// Enqueues one frame. Safe to call from the capture queue.
    ///
    /// Frames are dropped rather than buffered when the extension is behind —
    /// a stale frame is worse than a skipped one for live video.
    func send(_ sampleBuffer: CMSampleBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard let queue else { return }

        guard CMSimpleQueueGetCount(queue) < CMSimpleQueueGetCapacity(queue) else {
            droppedFrames += 1
            if droppedFrames % 120 == 1 {
                log.debug("sink queue full; dropped \(self.droppedFrames) frames so far")
            }
            noteStall()
            return
        }
        lastAcceptedHostTime = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)

        // The queue takes ownership of the retain; the extension releases it
        // after dequeuing. If the enqueue fails, nothing took ownership, so the
        // retain has to be balanced here.
        let retained = Unmanaged.passRetained(sampleBuffer)
        let status = CMSimpleQueueEnqueue(queue, element: retained.toOpaque())
        if status != noErr {
            retained.release()
            log.error("CMSimpleQueueEnqueue failed with status \(status)")
        }
    }

    /// Called with `lock` held. A full queue is normal for a frame or two; a
    /// full queue for seconds means nobody is on the other end any more.
    private func noteStall() {
        guard !stallReconnectScheduled, lastAcceptedHostTime != 0 else { return }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        guard now &- lastAcceptedHostTime > Self.stallThresholdNanoseconds else { return }
        stallReconnectScheduled = true
        // Reconnect off the capture thread; `forceReconnect` takes the lock.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.forceReconnect(reason: "extension stopped draining the sink")
        }
    }

    // MARK: CoreMediaIO property helpers

    private static func address(_ selector: CMIOObjectPropertySelector)
        -> CMIOObjectPropertyAddress
    {
        CMIOObjectPropertyAddress(
            mSelector: selector,
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func arrayProperty<T>(
        _ objectID: CMIOObjectID, _ selector: CMIOObjectPropertySelector
    ) -> [T] {
        var propertyAddress = address(selector)
        var dataSize: UInt32 = 0
        guard
            CMIOObjectGetPropertyDataSize(objectID, &propertyAddress, 0, nil, &dataSize) == noErr,
            dataSize >= UInt32(MemoryLayout<T>.size)
        else { return [] }

        let count = Int(dataSize) / MemoryLayout<T>.size
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize), alignment: MemoryLayout<T>.alignment)
        defer { raw.deallocate() }

        var dataUsed: UInt32 = 0
        guard
            CMIOObjectGetPropertyData(
                objectID, &propertyAddress, 0, nil, dataSize, &dataUsed, raw) == noErr
        else { return [] }

        return Array(
            UnsafeBufferPointer(start: raw.bindMemory(to: T.self, capacity: count), count: count))
    }

    private static func stringProperty(
        _ objectID: CMIOObjectID, _ selector: CMIOObjectPropertySelector
    ) -> String? {
        var propertyAddress = address(selector)
        var value: Unmanaged<CFString>?
        var dataUsed: UInt32 = 0
        let status = withUnsafeMutablePointer(to: &value) { pointer -> OSStatus in
            CMIOObjectGetPropertyData(
                objectID, &propertyAddress, 0, nil,
                UInt32(MemoryLayout<Unmanaged<CFString>?>.size), &dataUsed, pointer)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
