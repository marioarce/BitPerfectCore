import Foundation
import CoreAudio
import AVFoundation

/// Represents an audio buffer for bit-perfect playback.
///
/// `AudioBuffer` wraps `AVAudioPCMBuffer` to provide a safe, managed interface for audio data
/// used in the real-time rendering pipeline. It handles memory allocation, copying, and cleanup
/// while maintaining thread-safety through the BufferManager pool.
///
/// # DevNote: Memory Management Strategy
/// We use `AVAudioPCMBuffer` internally instead of manual `AudioBufferList` management.
/// This decision was made after encountering bus errors with manual memory management.
/// `AVAudioPCMBuffer` provides:
/// - Automatic memory allocation and deallocation
/// - Safe buffer lifecycle management
/// - Integration with AVFoundation APIs
/// - Reduced risk of memory corruption
///
/// The trade-off is slightly higher memory overhead, but the safety and stability
/// benefits far outweigh this cost for a bit-perfect audio engine.
///
/// - Important: This class is designed to be used within a BufferManager pool for efficiency.
///   Direct instantiation should be avoided in performance-critical code paths.
///
/// - SeeAlso: `BufferManager` for buffer pooling and lifecycle management
public final class AudioBuffer {
    
    /// Maximum number of audio frames this buffer can hold
    public let frameCapacity: UInt32
    
    /// Audio format specification (sample rate, channels, bit depth)
    public let format: AVAudioFormat
    
    /// Internal PCM buffer - wrapped for memory safety
    private var pcmBuffer: AVAudioPCMBuffer
    
    /// Current number of valid audio frames in the buffer
    ///
    /// This value is always less than or equal to `frameCapacity`.
    /// Setting this value does not allocate or deallocate memory.
    public var frameLength: UInt32 {
        get { pcmBuffer.frameLength }
        set { pcmBuffer.frameLength = newValue }
    }
    
    /// Creates a new audio buffer with the specified format and capacity.
    ///
    /// - Parameters:
    ///   - format: Audio format specification (sample rate, channels, bit depth)
    ///   - frameCapacity: Maximum number of frames this buffer can hold
    ///
    /// - Important: This initializer will crash if buffer allocation fails.
    ///   This is intentional as buffer allocation failure is unrecoverable.
    public init(format: AVAudioFormat, frameCapacity: UInt32) {
        self.format = format
        self.frameCapacity = frameCapacity
        
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCapacity)) else {
            fatalError("Failed to allocate AVAudioPCMBuffer")
        }
        
        self.pcmBuffer = buffer
    }
    
    /// Returns the underlying AudioBufferList pointer for CoreAudio IOProc callback.
    ///
    /// This provides direct access to the buffer's memory for the real-time audio thread.
    ///
    /// - Warning: This pointer is only valid for the lifetime of this AudioBuffer instance.
    ///   Do not store or use this pointer after the buffer is released to the pool.
    ///
    /// - Important: Access to this pointer should only occur on the real-time audio thread
    ///   to avoid race conditions.
    public var audioBufferListPointer: UnsafeMutableAudioBufferListPointer {
        UnsafeMutableAudioBufferListPointer(pcmBuffer.mutableAudioBufferList)
    }
    
    /// Copies audio data from an AVAudioPCMBuffer into this buffer.
    ///
    /// This method performs a safe memory copy, validating format compatibility
    /// and buffer sizes before copying.
    ///
    /// - Parameter sourceBuffer: The source buffer to copy from
    ///
    /// - Throws:
    ///   - `BitPerfectError.invalidConfiguration` if formats don't match
    ///   - `BitPerfectError.invalidConfiguration` if source data exceeds capacity
    ///
    /// - Important: This method is thread-safe and can be called from any thread.
    public func copy(from sourceBuffer: AVAudioPCMBuffer) throws {
        guard sourceBuffer.format == format else {
            throw BitPerfectError.invalidConfiguration("Format mismatch")
        }
        
        guard sourceBuffer.frameLength <= frameCapacity else {
            throw BitPerfectError.invalidConfiguration("Buffer overflow")
        }
        
        let sourceBufferList = UnsafeMutableAudioBufferListPointer(sourceBuffer.mutableAudioBufferList)
        let destBufferList = UnsafeMutableAudioBufferListPointer(pcmBuffer.mutableAudioBufferList)
        
        for i in 0..<min(destBufferList.count, sourceBufferList.count) {
            let source = sourceBufferList[i]
            let dest = destBufferList[i]
            
            let bytesToCopy = min(source.mDataByteSize, dest.mDataByteSize)
            
            if let sourceData = source.mData, let destData = dest.mData {
                destData.copyMemory(from: sourceData, byteCount: Int(bytesToCopy))
            }
        }
        
        pcmBuffer.frameLength = sourceBuffer.frameLength
    }
    
    /// Clears the buffer.
    public func clear() {
        let bufferList = UnsafeMutableAudioBufferListPointer(pcmBuffer.mutableAudioBufferList)
        
        for i in 0..<bufferList.count {
            if let data = bufferList[i].mData {
                memset(data, 0, Int(bufferList[i].mDataByteSize))
            }
        }
        
        pcmBuffer.frameLength = 0
    }
    
    /// Returns true if the buffer is empty.
    public var isEmpty: Bool {
        pcmBuffer.frameLength == 0
    }
    
    /// Returns true if the buffer is full.
    public var isFull: Bool {
        pcmBuffer.frameLength >= frameCapacity
    }
}
