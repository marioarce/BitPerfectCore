import Foundation
import CBitPerfectAtomics

/// A single-producer, single-consumer byte ring buffer with no lock.
///
/// Owns the C buffer. The real-time side should not call through this class (that
/// would retain it); it uses `handle` with the `bp_ring_buffer_*` functions directly.
final class RingBuffer: @unchecked Sendable {
    /// The C buffer, for use from the render callback.
    let handle: OpaquePointer

    /// Creates a buffer of `capacity` bytes, or nil when the memory cannot be allocated.
    init?(capacity: Int) {
        guard capacity > 0, let handle = bp_ring_buffer_create(capacity) else { return nil }
        self.handle = handle
    }

    deinit {
        bp_ring_buffer_destroy(handle)
    }

    var capacity: Int { Int(bp_ring_buffer_capacity(handle)) }
    var readable: Int { Int(bp_ring_buffer_readable(handle)) }
    var writable: Int { Int(bp_ring_buffer_writable(handle)) }

    @discardableResult
    func write(_ source: UnsafeRawPointer, count: Int) -> Int {
        Int(bp_ring_buffer_write(handle, source, count))
    }

    @discardableResult
    func read(into destination: UnsafeMutableRawPointer, count: Int) -> Int {
        Int(bp_ring_buffer_read(handle, destination, count))
    }

    /// Empties the buffer. Only while neither side is reading or writing.
    func reset() {
        bp_ring_buffer_reset(handle)
    }
}

/// A 64-bit integer shared between threads with no lock.
final class AtomicInt64: @unchecked Sendable {
    /// The C atomic, for use from the render callback.
    let handle: OpaquePointer

    init(_ value: Int64 = 0) {
        guard let handle = bp_atomic_int64_create(value) else {
            fatalError("Could not allocate an atomic counter")
        }
        self.handle = handle
    }

    deinit {
        bp_atomic_int64_destroy(handle)
    }

    var value: Int64 {
        get { bp_atomic_int64_load(handle) }
        set { bp_atomic_int64_store(handle, newValue) }
    }

    @discardableResult
    func add(_ delta: Int64) -> Int64 {
        bp_atomic_int64_add(handle, delta)
    }
}
