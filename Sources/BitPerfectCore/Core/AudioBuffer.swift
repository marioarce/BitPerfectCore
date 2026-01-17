import Foundation
import CoreAudio
import AVFoundation

/// Represents an audio buffer for bit-perfect playback.
public final class AudioBuffer {
    
    public let frameCapacity: UInt32
    public let format: AVAudioFormat
    private var pcmBuffer: AVAudioPCMBuffer
    
    public var frameLength: UInt32 {
        get { pcmBuffer.frameLength }
        set { pcmBuffer.frameLength = newValue }
    }
    
    public init(format: AVAudioFormat, frameCapacity: UInt32) {
        self.format = format
        self.frameCapacity = frameCapacity
        
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCapacity)) else {
            fatalError("Failed to allocate AVAudioPCMBuffer")
        }
        
        self.pcmBuffer = buffer
    }
    
    /// Returns the underlying AudioBufferList pointer.
    public var audioBufferListPointer: UnsafeMutableAudioBufferListPointer {
        UnsafeMutableAudioBufferListPointer(pcmBuffer.mutableAudioBufferList)
    }
    
    /// Copies data from an AVAudioPCMBuffer.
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
