import AudioToolbox
import CBitPerfectAtomics
import Foundation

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

/// The left and right levels of decoded audio, by stream frame. The decoder thread
/// measures what it decodes; any thread reads the levels of a frame. See `bp_levels.h`.
final class LevelMeter: @unchecked Sendable {
    let handle: OpaquePointer
    /// Frames per measured block: about 20 ms.
    let blockFrames: Int64

    /// A meter for packed, interleaved PCM in `format`, or nil for a layout it cannot
    /// read (then no levels are shown; playback is not affected).
    init?(format: AudioStreamBasicDescription) {
        let channels = format.mChannelsPerFrame
        guard format.mFormatID == kAudioFormatLinearPCM,
              channels > 0,
              format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0,
              format.mBytesPerFrame % channels == 0,
              format.mSampleRate > 0 else { return nil }
        let flags = format.mFormatFlags
        let kind: bp_sample_kind
        if flags & kAudioFormatFlagIsFloat != 0 {
            kind = BP_SAMPLES_FLOAT
        } else if flags & kAudioFormatFlagIsSignedInteger != 0 {
            kind = BP_SAMPLES_SIGNED_INT
        } else {
            kind = BP_SAMPLES_UNSIGNED_INT
        }
        let blockFrames = max(256, Int(format.mSampleRate / 50))
        // The decoder reads ahead `decodeAheadSeconds`; keep twice that, and more
        let slots = Int((AudioConstants.decodeAheadSeconds * 2 + 2) * 50)
        guard let handle = bp_level_meter_create(
            channels,
            format.mBytesPerFrame / channels,
            format.mBitsPerChannel,
            kind,
            flags & kAudioFormatFlagIsBigEndian != 0,
            flags & kAudioFormatFlagIsAlignedHigh != 0,
            UInt32(blockFrames),
            UInt32(slots)
        ) else { return nil }
        self.handle = handle
        self.blockFrames = Int64(blockFrames)
    }

    deinit {
        bp_level_meter_destroy(handle)
    }

    /// Decoder side: `frames` frames starting at stream frame `startFrame`.
    func measure(_ samples: UnsafeRawPointer, frames: Int, startFrame: Int64) {
        bp_level_meter_measure(handle, samples, frames, startFrame)
    }

    /// The loudest of the blocks covering `window` frames up to `frame`, or nil when
    /// none of them was measured.
    func levels(at frame: Int64, window: Int64) -> ChannelLevels? {
        var left: Float = 0
        var right: Float = 0
        var found = false
        let blocks = max(1, (window + blockFrames - 1) / blockFrames)
        for back in 0..<blocks {
            var l: Float = 0
            var r: Float = 0
            if bp_level_meter_read(handle, frame - back * blockFrames, &l, &r) {
                found = true
                left = max(left, l)
                right = max(right, r)
            }
        }
        return found ? ChannelLevels(left: left, right: right) : nil
    }
}
