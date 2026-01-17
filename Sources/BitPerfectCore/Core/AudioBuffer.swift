import Foundation
import CoreAudio
import AVFoundation

/// Represents an audio buffer for bit-perfect playback.
public final class AudioBuffer {
    
    public let frameCapacity: UInt32
    public let format: AVAudioFormat
    private var audioBufferList: UnsafeMutableAudioBufferListPointer
    private var storage: UnsafeMutableRawPointer
    
    public var frameLength: UInt32 = 0
    
    public init(format: AVAudioFormat, frameCapacity: UInt32) {
        self.format = format
        self.frameCapacity = frameCapacity
        
        let channelCount = Int(format.channelCount)
        let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
        let bufferSize = Int(frameCapacity) * bytesPerFrame
        
        let bufferListSize = MemoryLayout<AudioBufferList>.size + (channelCount - 1) * MemoryLayout<AudioBuffer>.size
        storage = UnsafeMutableRawPointer.allocate(byteCount: bufferListSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        
        let bufferListPointer = storage.bindMemory(to: AudioBufferList.self, capacity: 1)
        audioBufferList = UnsafeMutableAudioBufferListPointer(bufferListPointer)
        
        audioBufferList.count = channelCount
        
        for i in 0..<channelCount {
            let buffer = UnsafeMutableRawPointer.allocate(
                byteCount: bufferSize,
                alignment: MemoryLayout<Float>.alignment
            )
            audioBufferList[i] = CoreAudio.AudioBuffer(
                mNumberChannels: format.isInterleaved ? UInt32(channelCount) : 1,
                mDataByteSize: UInt32(bufferSize),
                mData: buffer
            )
        }
    }
    
    deinit {
        for i in 0..<audioBufferList.count {
            audioBufferList[i].mData?.deallocate()
        }
        storage.deallocate()
    }
    
    /// Returns the underlying AudioBufferList pointer.
    public var audioBufferListPointer: UnsafeMutableAudioBufferListPointer {
        audioBufferList
    }
    
    /// Copies data from an AVAudioPCMBuffer.
    public func copy(from pcmBuffer: AVAudioPCMBuffer) throws {
        guard pcmBuffer.format == format else {
            throw BitPerfectError.invalidConfiguration("Format mismatch")
        }
        
        guard pcmBuffer.frameLength <= frameCapacity else {
            throw BitPerfectError.invalidConfiguration("Buffer overflow")
        }
        
        let sourceBufferList = UnsafeMutableAudioBufferListPointer(pcmBuffer.mutableAudioBufferList)
        
        for i in 0..<min(audioBufferList.count, sourceBufferList.count) {
            let sourceBuffer = sourceBufferList[i]
            let destBuffer = audioBufferList[i]
            
            let bytesToCopy = min(sourceBuffer.mDataByteSize, destBuffer.mDataByteSize)
            
            if let sourceData = sourceBuffer.mData, let destData = destBuffer.mData {
                destData.copyMemory(from: sourceData, byteCount: Int(bytesToCopy))
            }
            
            audioBufferList[i].mDataByteSize = bytesToCopy
        }
        
        frameLength = pcmBuffer.frameLength
    }
    
    /// Clears the buffer.
    public func clear() {
        for i in 0..<audioBufferList.count {
            if let data = audioBufferList[i].mData {
                memset(data, 0, Int(audioBufferList[i].mDataByteSize))
            }
        }
        frameLength = 0
    }
    
    /// Returns true if the buffer is empty.
    public var isEmpty: Bool {
        frameLength == 0
    }
    
    /// Returns true if the buffer is full.
    public var isFull: Bool {
        frameLength >= frameCapacity
    }
}
