import Foundation
import CoreAudio
import AVFoundation

/// Renders audio directly to hardware for bit-perfect playback.
public final class AudioRenderer {
    
    private var device: AudioDevice?
    private var ioProcID: AudioDeviceIOProcID?
    private var isRunning = false
    private var bufferManager: BufferManager?
    private var format: AVAudioFormat?
    private var exclusiveMode = false
    private var hogModePID: pid_t = 0
    
    public var isExclusiveMode: Bool {
        exclusiveMode
    }
    
    public var actualSampleRate: Double {
        guard let device = device else { return 0 }
        do {
            let sampleRateManager = SampleRateManager()
            return try sampleRateManager.getCurrentSampleRate(device: device)
        } catch {
            return 0
        }
    }
    
    public init() {}
    
    deinit {
        try? stop()
        try? releaseExclusiveMode()
    }
    
    /// Initializes the renderer with a device and format.
    public func initialize(device: AudioDevice, format: AVAudioFormat, useExclusiveMode: Bool = true) throws {
        guard device.isOutput else {
            throw BitPerfectError.deviceNotAvailable
        }
        
        self.device = device
        self.format = format
        
        let sampleRateManager = SampleRateManager()
        try sampleRateManager.matchDeviceRate(device: device, to: format.sampleRate)
        
        let bufferSize = UInt32(format.sampleRate * 0.1)
        self.bufferManager = BufferManager(format: format, bufferSize: bufferSize, poolSize: 8)
        
        if useExclusiveMode {
            try enableExclusiveMode()
        }
        
        try setupIOProc()
    }
    
    /// Enables exclusive mode (hog mode) for the device.
    private func enableExclusiveMode() throws {
        guard let device = device else {
            throw BitPerfectError.deviceNotConfigurable
        }
        
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var pid = pid_t(getpid())
        let status = AudioObjectSetPropertyData(
            device.id,
            &propertyAddress,
            0,
            nil,
            UInt32(MemoryLayout<pid_t>.size),
            &pid
        )
        
        if status == noErr {
            exclusiveMode = true
            hogModePID = pid
        } else if status == kAudioHardwareIllegalOperationError {
            exclusiveMode = false
        } else {
            throw BitPerfectError.exclusiveModeUnavailable
        }
    }
    
    /// Releases exclusive mode.
    private func releaseExclusiveMode() throws {
        guard let device = device, exclusiveMode else { return }
        
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var pid = pid_t(-1)
        let status = AudioObjectSetPropertyData(
            device.id,
            &propertyAddress,
            0,
            nil,
            UInt32(MemoryLayout<pid_t>.size),
            &pid
        )
        
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to release exclusive mode: \(status)")
        }
        
        exclusiveMode = false
        hogModePID = 0
    }
    
    /// Sets up the IOProc callback.
    private func setupIOProc() throws {
        guard let device = device else {
            throw BitPerfectError.deviceNotConfigurable
        }
        
        let context = Unmanaged.passUnretained(self).toOpaque()
        
        var procID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcID(
            device.id,
            { (deviceID, now, inputData, inputTime, outputData, outputTime, clientData) -> OSStatus in
                guard let clientData = clientData else { return noErr }
                let renderer = Unmanaged<AudioRenderer>.fromOpaque(clientData).takeUnretainedValue()
                return renderer.renderCallback(outputData: outputData, outputTime: outputTime)
            },
            context,
            &procID
        )
        
        guard status == noErr, let procID = procID else {
            throw BitPerfectError.operationFailed("Failed to create IOProc: \(status)")
        }
        
        self.ioProcID = procID
    }
    
    /// IOProc callback for rendering audio.
    private func renderCallback(outputData: UnsafeMutablePointer<AudioBufferList>?, outputTime: UnsafePointer<AudioTimeStamp>?) -> OSStatus {
        guard let outputData = outputData else { return noErr }
        guard let bufferManager = bufferManager else { return noErr }
        
        let outputBufferList = UnsafeMutableAudioBufferListPointer(outputData)
        
        guard let buffer = bufferManager.dequeueBuffer() else {
            for i in 0..<outputBufferList.count {
                if let data = outputBufferList[i].mData {
                    memset(data, 0, Int(outputBufferList[i].mDataByteSize))
                }
            }
            return noErr
        }
        
        let sourceBufferList = buffer.audioBufferListPointer
        
        for i in 0..<min(outputBufferList.count, sourceBufferList.count) {
            let sourceBuffer = sourceBufferList[i]
            let destBuffer = outputBufferList[i]
            
            let bytesToCopy = min(sourceBuffer.mDataByteSize, destBuffer.mDataByteSize)
            
            if let sourceData = sourceBuffer.mData, let destData = destBuffer.mData {
                destData.copyMemory(from: sourceData, byteCount: Int(bytesToCopy))
            }
        }
        
        bufferManager.releaseBuffer(buffer)
        
        return noErr
    }
    
    /// Starts audio rendering.
    public func start() throws {
        guard let device = device else {
            throw BitPerfectError.deviceNotConfigurable
        }
        
        guard !isRunning else { return }
        
        guard let procID = ioProcID else {
            throw BitPerfectError.operationFailed("IOProc not initialized")
        }
        
        let status = AudioDeviceStart(device.id, procID)
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to start audio device: \(status)")
        }
        
        isRunning = true
    }
    
    /// Stops audio rendering.
    public func stop() throws {
        guard let device = device else { return }
        guard isRunning else { return }
        
        guard let procID = ioProcID else { return }
        
        let status = AudioDeviceStop(device.id, procID)
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to stop audio device: \(status)")
        }
        
        isRunning = false
        
        if let procID = ioProcID {
            AudioDeviceDestroyIOProcID(device.id, procID)
            ioProcID = nil
        }
    }
    
    /// Enqueues an audio buffer for rendering.
    public func enqueueBuffer(_ pcmBuffer: AVAudioPCMBuffer) throws {
        guard let bufferManager = bufferManager else {
            throw BitPerfectError.operationFailed("BufferManager not initialized")
        }
        
        guard let buffer = bufferManager.allocateBuffer() else {
            throw BitPerfectError.bufferUnderrun
        }
        
        try buffer.copy(from: pcmBuffer)
        bufferManager.enqueueBuffer(buffer)
    }
    
    /// Clears all queued buffers.
    public func clearBuffers() {
        bufferManager?.clear()
    }
}

/// Audio format configuration.
public struct AudioFormat {
    public let sampleRate: Double
    public let bitDepth: Int
    public let channels: Int
    public let isInterleaved: Bool
    
    public init(sampleRate: Double, bitDepth: Int, channels: Int, isInterleaved: Bool = false) {
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.channels = channels
        self.isInterleaved = isInterleaved
    }
}
