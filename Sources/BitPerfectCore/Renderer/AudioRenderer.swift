import Foundation
import CoreAudio
import AVFoundation

/// Renders audio directly to hardware for bit-perfect playback.
///
/// `AudioRenderer` is the core component responsible for sending audio data to the hardware
/// device using CoreAudio's IOProc callback mechanism. It manages exclusive mode (hog mode),
/// sample rate configuration, and the real-time rendering pipeline.
///
/// # DevNote: Real-Time Audio Architecture
/// This class implements CoreAudio's IOProc pattern for real-time audio rendering.
/// The IOProc callback runs on a high-priority real-time thread with strict timing requirements:
///
/// **Critical Constraints:**
/// - No memory allocation allowed in callback
/// - No blocking operations (I/O, locks > 1μs)
/// - Must complete in < 10ms (target: < 1ms)
/// - No exceptions or error handling in callback
///
/// **Design Decisions:**
/// 1. **Buffer Pool**: Pre-allocated buffers prevent allocation in real-time thread
/// 2. **Lock-based sync**: NSLock in BufferManager for thread-safe queue access
/// 3. **Silence on underrun**: Fill with zeros instead of crashing
/// 4. **Graceful degradation**: Continue in shared mode if exclusive mode fails
///
/// **Thread Model:**
/// - Main thread: Initialization, configuration
/// - Feeder thread: Enqueues buffers from decoder
/// - IOProc thread: Dequeues buffers, sends to hardware (REAL-TIME)
///
/// - Important: Never call blocking operations from IOProc callback.
///   This will cause audio glitches (buffer underruns).
///
/// - SeeAlso: `BufferManager` for buffer pooling strategy
/// - SeeAlso: `DEVNOTES.md` for detailed real-time audio threading guidelines
public final class AudioRenderer {
    
    /// Currently configured audio device
    private var device: AudioDevice?
    
    /// CoreAudio IOProc callback ID (for cleanup)
    private var ioProcID: AudioDeviceIOProcID?
    
    /// Whether audio rendering is active
    private var isRunning = false
    
    /// Buffer pool manager (thread-safe)
    private var bufferManager: BufferManager?
    
    /// Current audio format (sample rate, channels, bit depth)
    private var format: AVAudioFormat?
    
    /// Device buffer size in frames
    private var deviceBufferFrameSize: UInt32 = AudioConstants.defaultDeviceBufferFrameSize
    
    /// Whether exclusive mode (hog mode) is active
    private var exclusiveMode = false
    
    /// Process ID that owns hog mode
    private var hogModePID: pid_t = 0
    
    /// The device's buffer size in frames
    public var bufferSize: AVAudioFrameCount {
        AVAudioFrameCount(deviceBufferFrameSize)
    }
    
    /// Whether the renderer is currently in exclusive mode (hog mode).
    ///
    /// Exclusive mode provides bit-perfect playback by preventing other applications
    /// from accessing the audio device and disabling system mixing.
    ///
    /// - Returns: `true` if exclusive mode is active, `false` if in shared mode
    public var isExclusiveMode: Bool {
        exclusiveMode
    }
    
    /// The actual sample rate currently configured on the device.
    ///
    /// This may differ from the requested sample rate if the device couldn't
    /// be reconfigured.
    ///
    /// - Returns: Current device sample rate in Hz, or 0 if device not configured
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
    ///
    /// This method configures the audio device, matches sample rates, allocates the buffer pool,
    /// and optionally enables exclusive mode for bit-perfect playback.
    ///
    /// # DevNote: Initialization Sequence
    /// The initialization order is critical:
    /// 1. Validate device is output-capable
    /// 2. Match device sample rate to format
    /// 3. Allocate buffer pool (may take several ms)
    /// 4. Enable exclusive mode (if requested)
    /// 5. Setup IOProc callback
    ///
    /// If any step fails, the renderer is left in an uninitialized state.
    /// The caller must handle errors and potentially retry or fall back.
    ///
    /// - Parameters:
    ///   - device: Audio device to render to (must be output device)
    ///   - format: Audio format (sample rate, channels, bit depth)
    ///   - useExclusiveMode: Whether to attempt exclusive mode (default: true)
    ///
    /// - Throws:
    ///   - `BitPerfectError.deviceNotAvailable` if device is not an output device
    ///   - `BitPerfectError.exclusiveModeUnavailable` if exclusive mode requested but unavailable
    ///   - Sample rate or IOProc setup errors
    ///
    /// - Important: Call `stop()` before calling `initialize()` again to avoid resource leaks.
    public func initialize(device: AudioDevice, format: AVAudioFormat, useExclusiveMode: Bool = true) throws {
        guard device.isOutput else {
            throw BitPerfectError.deviceNotAvailable
        }
        
        self.device = device
        self.format = format
        
        let sampleRateManager = SampleRateManager()
        try sampleRateManager.matchDeviceRate(device: device, to: format.sampleRate)
        
        // Get the device's actual IOBuffer size to match what IOProc will request
        self.deviceBufferFrameSize = try getDeviceBufferSize(device: device)
        print("🔧 Device IOBuffer size: \(deviceBufferFrameSize) frames")
        
        self.bufferManager = BufferManager(format: format, bufferSize: deviceBufferFrameSize, poolSize: AudioConstants.defaultBufferPoolSize)
        
        if useExclusiveMode {
            try enableExclusiveMode()
        }
        
        try setupIOProc()
    }
    
    /// Gets the device's IOBuffer size in frames.
    private func getDeviceBufferSize(device: AudioDevice) throws -> UInt32 {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var bufferSize: UInt32 = 0
        var dataSize = UInt32(MemoryLayout<UInt32>.size)
        
        let status = AudioObjectGetPropertyData(
            device.id,
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &bufferSize
        )
        
        guard status == noErr else {
            print("⚠️ Failed to get device buffer size, using default: \(AudioConstants.defaultDeviceBufferFrameSize) frames")
            return AudioConstants.defaultDeviceBufferFrameSize
        }
        
        return bufferSize
    }
    
    /// Configures the device's physical stream format to match the audio data format.
    private func configureDeviceStreamFormat(device: AudioDevice, format: AVAudioFormat) throws {
        guard let streamDesc = format.streamDescription.pointee as AudioStreamBasicDescription? else {
            throw BitPerfectError.operationFailed("Invalid audio format")
        }
        
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var streamFormat = streamDesc
        let status = AudioObjectSetPropertyData(
            device.id,
            &propertyAddress,
            0,
            nil,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &streamFormat
        )
        
        if status != noErr {
            print("⚠️ Failed to set device stream format: \(status)")
            // Don't throw - continue with device's current format
        } else {
            print("✅ Device stream format configured: \(streamDesc.mBitsPerChannel)-bit, \(streamDesc.mFormatFlags)")
        }
    }
    
    /// Enables exclusive mode (hog mode) for the device.
    ///
    /// # DevNote: Exclusive Mode (Hog Mode)
    /// Hog mode gives this process exclusive access to the audio device:
    /// - No other apps can use the device
    /// - System sounds are disabled
    /// - No mixing or processing by CoreAudio
    /// - True bit-perfect output
    ///
    /// **Graceful Degradation:**
    /// If hog mode fails with `kAudioHardwareIllegalOperationError`, we continue
    /// in shared mode rather than failing completely. This happens when:
    /// - Another app already has hog mode
    /// - Device doesn't support hog mode
    /// - System policy prevents hog mode
    ///
    /// The user is notified via the `isExclusiveMode` property.
    ///
    /// - Throws: `BitPerfectError.exclusiveModeUnavailable` for unexpected errors
    ///
    /// - Important: Always call `releaseExclusiveMode()` in deinit to free the device.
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
    private var callbackCount = 0
    private func renderCallback(outputData: UnsafeMutablePointer<AudioBufferList>?, outputTime: UnsafePointer<AudioTimeStamp>?) -> OSStatus {
        callbackCount += 1
        
        if callbackCount == 1 {
            print("🎵 IOProc: FIRST CALLBACK RECEIVED!")
        }
        
        if callbackCount <= 10 {
            print("🎵 IOProc callback #\(callbackCount)")
        }
        
        guard let outputData = outputData else {
            if callbackCount <= 10 {
                print("❌ IOProc: outputData is nil")
            }
            return noErr
        }
        guard let bufferManager = bufferManager else {
            if callbackCount <= 10 {
                print("❌ IOProc: bufferManager is nil")
            }
            return noErr
        }
        
        let outputBufferList = UnsafeMutableAudioBufferListPointer(outputData)
        
        if callbackCount <= 10 {
            print("   Output buffers: \(outputBufferList.count)")
            for i in 0..<outputBufferList.count {
                print("   Buffer[\(i)]: mNumberChannels=\(outputBufferList[i].mNumberChannels), mDataByteSize=\(outputBufferList[i].mDataByteSize)")
            }
        }
        
        guard let buffer = bufferManager.dequeueBuffer() else {
            if callbackCount <= 10 {
                print("⚠️ IOProc: Buffer underrun - filling with silence")
            }
            for i in 0..<outputBufferList.count {
                if let data = outputBufferList[i].mData {
                    memset(data, 0, Int(outputBufferList[i].mDataByteSize))
                }
            }
            return noErr
        }
        
        if callbackCount <= 10 {
            print("✅ IOProc: Buffer dequeued successfully")
        }
        
        let sourceBufferList = buffer.audioBufferListPointer
        
        for i in 0..<min(outputBufferList.count, sourceBufferList.count) {
            let sourceBuffer = sourceBufferList[i]
            
            let bytesToCopy = min(sourceBuffer.mDataByteSize, outputBufferList[i].mDataByteSize)
            
            if callbackCount <= 10 {
                print("   Copying \(bytesToCopy) bytes to buffer[\(i)]")
            }
            
            if let sourceData = sourceBuffer.mData, let destData = outputBufferList[i].mData {
                destData.copyMemory(from: sourceData, byteCount: Int(bytesToCopy))
                // CRITICAL: Set the byte size in the AudioBufferList so CoreAudio knows how much data to play
                outputBufferList[i].mDataByteSize = UInt32(bytesToCopy)
                
                if callbackCount <= 10 {
                    print("   ✅ Buffer[\(i)] mDataByteSize set to \(bytesToCopy)")
                }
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
    private var enqueueCount = 0
    public func enqueueBuffer(_ pcmBuffer: AVAudioPCMBuffer) throws {
        guard let bufferManager = bufferManager else {
            throw BitPerfectError.operationFailed("BufferManager not initialized")
        }
        
        guard let buffer = bufferManager.allocateBuffer() else {
            throw BitPerfectError.bufferUnderrun
        }
        
        try buffer.copy(from: pcmBuffer)
        bufferManager.enqueueBuffer(buffer)
        
        enqueueCount += 1
        if enqueueCount <= 5 {
            print("📥 Buffer enqueued #\(enqueueCount): \(pcmBuffer.frameLength) frames")
        }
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
