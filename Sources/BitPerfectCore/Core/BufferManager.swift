import Foundation
import AVFoundation

/// Manages audio buffer allocation and pooling for efficient playback.
public final class BufferManager {
    
    private let format: AVAudioFormat
    private let bufferSize: UInt32
    private let poolSize: Int
    
    private var bufferPool: [AudioBuffer] = []
    private var availableBuffers: [AudioBuffer] = []
    private var usedBuffers: [AudioBuffer] = []
    
    private let lock = NSLock()
    
    public var bufferCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return usedBuffers.count
    }
    
    public var isBufferReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !usedBuffers.isEmpty
    }
    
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
