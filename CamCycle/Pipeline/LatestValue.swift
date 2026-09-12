import os

/// A latest-wins slot shared between queues.
///
/// The pipeline never queues work between stages: a producer overwrites the
/// slot and a consumer reads whatever is there when it runs. `OSAllocatedUnfairLock`
/// keeps the critical section O(1) with no allocation, which is what lets the
/// processing queue touch these without ever waiting on anything.
///
/// The unchecked variants are used deliberately: the values stored here are
/// `CVPixelBuffer`s and other CoreFoundation types that are safe to hand across
/// threads but carry no `Sendable` conformance.
final class LatestValue<Value> {

    private let lock: OSAllocatedUnfairLock<Value>

    init(_ initial: Value) {
        lock = OSAllocatedUnfairLock(uncheckedState: initial)
    }

    func store(_ value: Value) {
        lock.withLockUnchecked { $0 = value }
    }

    func peek() -> Value {
        lock.withLockUnchecked { $0 }
    }

    func update(_ body: (inout Value) -> Void) {
        lock.withLockUnchecked { body(&$0) }
    }
}
