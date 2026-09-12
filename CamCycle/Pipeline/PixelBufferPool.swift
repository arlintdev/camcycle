import CoreVideo

/// A `CVPixelBufferPool` with a ceiling.
///
/// Buffers handed to the extension come back only when it releases them. If
/// it stops draining — mid-update, or hung — an unbounded pool would keep
/// allocating a fresh 1.4 MB IOSurface for every frame. The allocation
/// threshold turns that into a dropped frame instead, which is the right
/// outcome for live video and costs nothing when everything is healthy.
final class PixelBufferPool {

    private let pool: CVPixelBufferPool
    private let auxiliaryAttributes: CFDictionary

    init?(attributes: [String: Any], minimumCount: Int, allocationThreshold: Int) {
        let poolAttributes: [String: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey as String: minimumCount
        ]
        var created: CVPixelBufferPool?
        let status = CVPixelBufferPoolCreate(
            kCFAllocatorDefault, poolAttributes as CFDictionary, attributes as CFDictionary, &created)
        guard status == kCVReturnSuccess, let created else { return nil }
        pool = created
        auxiliaryAttributes = [
            kCVPixelBufferPoolAllocationThresholdKey as String: allocationThreshold
        ] as CFDictionary
    }

    /// A buffer from the pool, or nil once `allocationThreshold` buffers are
    /// outstanding.
    func makeBuffer() -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
            kCFAllocatorDefault, pool, auxiliaryAttributes, &buffer)
        guard status == kCVReturnSuccess else { return nil }
        return buffer
    }
}
