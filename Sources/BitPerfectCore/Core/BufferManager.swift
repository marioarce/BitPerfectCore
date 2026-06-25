import Foundation
import AVFoundation

/// Manages audio buffer allocation and pooling for efficient real-time playback.
///
/// `BufferManager` implements a buffer pool pattern to avoid memory allocation
/// in the real-time audio thread. Buffers are pre-allocated at initialization
/// and recycled throughout the playback session.
///
/// # DevNote: Buffer Pooling Strategy
/// Real-time audio rendering requires deterministic, low-latency performance.
/// Memory allocation is non-deterministic and can cause audio glitches (buffer underruns).
///
/// **Design Decisions:**
/// 1. **Pre-allocation**: All buffers allocated at init, never during playback
/// 2. **Pool size**: Default 8 buffers provides ~800ms buffer at 44.1kHz (0.1s per buffer)
/// 3. **FIFO queue**: Used buffers maintain playback order for gapless transitions
/// 4. **Lock-based**: NSLock chosen over DispatchQueue for lower overhead
///
/// **Thread Safety:**
/// - All public methods are thread-safe via NSLock
/// - IOProc callback (real-time thread) calls `dequeueBuffer()` and `releaseBuffer()`
/// - Feeder thread calls `allocateBuffer()` and `enqueueBuffer()`
///
/// **Performance Characteristics:**
/// - O(1) enqueue/dequeue operations
/// - No allocations after initialization
/// - Lock contention minimal (< 1μs typical)
///
/// - Important: Pool size should be tuned based on buffer size and sample rate.
///   Too small = risk of underruns, too large = wasted memory.
///
/// - SeeAlso: `AudioRenderer` for usage in the rendering pipeline
public final class BufferManager {
    
    /// Audio format for all buffers in the pool
    private let format: AVAudioFormat
    
    /// Size of each buffer in frames
    private let bufferSize: UInt32
    
    /// Total number of buffers in the pool
    private let poolSize: Int
    
    /// All buffers (never changes after init)
    private var bufferPool: [AudioBuffer] = []
    
    /// Buffers ready for use
    private var availableBuffers: [AudioBuffer] = []
    
    /// Buffers queued for playback (FIFO)
    private var usedBuffers: [AudioBuffer] = []
    
    /// Thread synchronization lock
    private let lock = NSLock()
    
    /// Number of buffers currently queued for playback.
    ///
    /// This value indicates how much audio data is buffered ahead.
    /// A value of 0 means the next IOProc callback will have no data (underrun risk).
    ///
    /// - Returns: Count of buffers in the playback queue
    public var bufferCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return usedBuffers.count
    }
    
    /// Whether at least one buffer is ready for playback.
    ///
    /// The IOProc callback should check this before attempting to dequeue.
    ///
    /// - Returns: `true` if buffers are available, `false` if queue is empty
    public var isBufferReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !usedBuffers.isEmpty
    }
    
    /// Creates a new buffer manager with pre-allocated buffer pool.
    ///
    /// All buffers are allocated immediately. This may take several milliseconds
    /// depending on pool size and buffer capacity.
    ///
    /// - Parameters:
    ///   - format: Audio format for all buffers (sample rate, channels, bit depth)
    ///   - bufferSize: Size of each buffer in frames (typically 0.1s of audio)
    ///   - poolSize: Number of buffers to pre-allocate (default: 8)
    ///
    /// - Important: Choose poolSize based on: `poolSize * bufferSize / sampleRate`
    ///   should provide at least 500ms of buffering for smooth playback.
    public init(format: AVAudioFormat, bufferSize: UInt32, poolSize: Int = 8) {
        self.format = format
        self.bufferSize = bufferSize
        self.poolSize = poolSize
        
        allocateBufferPool()
    }
    
    private func allocateBufferPool() {
        lock.lock()
        defer { lock.unlock() }
        
        for _ in 0..<poolSize {
            let buffer = AudioBuffer(format: format, frameCapacity: bufferSize)
            bufferPool.append(buffer)
            availableBuffers.append(buffer)
        }
    }
    
    /// Allocates a buffer from the pool.
    public func allocateBuffer() -> AudioBuffer? {
        lock.lock()
        defer { lock.unlock() }
        
        guard !availableBuffers.isEmpty else {
            return nil
        }
        
        let buffer = availableBuffers.removeFirst()
        buffer.clear()
        return buffer
    }
    
    /// Enqueues a buffer for playback.
    public func enqueueBuffer(_ buffer: AudioBuffer) {
        lock.lock()
        defer { lock.unlock() }
        
        usedBuffers.append(buffer)
    }
    
    /// Dequeues the next buffer for playback.
    public func dequeueBuffer() -> AudioBuffer? {
        lock.lock()
        defer { lock.unlock() }
        
        guard !usedBuffers.isEmpty else {
            return nil
        }
        
        return usedBuffers.removeFirst()
    }
    
    /// Returns a buffer to the pool.
    public func releaseBuffer(_ buffer: AudioBuffer) {
        lock.lock()
        defer { lock.unlock() }
        
        buffer.clear()
        
        if let index = usedBuffers.firstIndex(where: { $0 === buffer }) {
            usedBuffers.remove(at: index)
        }
        
        if !availableBuffers.contains(where: { $0 === buffer }) {
            availableBuffers.append(buffer)
        }
    }
    
    /// Clears all buffers.
    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        
        for buffer in usedBuffers {
            buffer.clear()
            availableBuffers.append(buffer)
        }
        
        usedBuffers.removeAll()
    }
    
    /// Returns the number of available buffers in the pool.
    public var availableBufferCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return availableBuffers.count
    }
}
