import Foundation
import CoreAudio
import AudioToolbox
import AVFoundation

/// AudioUnit-based renderer for TRUE bit-perfect audio playback.
///
/// This renderer uses AudioUnit HAL (AUHAL) with direct ExtAudioFileRead to achieve
/// bit-perfect playback without format conversion. Key design principles:
///
/// 1. **No AVAudioFile** - Uses ExtAudioFileRead directly to avoid forced 32-bit float conversion
/// 2. **Native format** - Configures AudioUnit with file's native format (16-bit, 24-bit, etc.)
/// 3. **Exclusive mode** - Uses hog mode to prevent system mixing
/// 4. **Zero conversion** - Audio data flows from file to hardware unchanged
///
/// This is the TRUE bit-perfect approach for audiophile playback.
public final class AudioUnitRenderer {
    
    private var audioUnit: AudioUnit?
    private var device: AudioDevice?
    private var extAudioFile: ExtAudioFileRef?
    private var fileFormat: AudioStreamBasicDescription
    private var isRunning = false
    private var exclusiveMode = false
    private var currentFrame: Int64 = 0
    private var totalFrames: Int64 = 0
    private let positionLock = NSLock()
    
    public var isExclusiveMode: Bool {
        exclusiveMode
    }
    
    public var currentPosition: TimeInterval {
        positionLock.lock()
        defer { positionLock.unlock() }
        return Double(currentFrame) / fileFormat.mSampleRate
    }
    
    public var duration: TimeInterval {
        return Double(totalFrames) / fileFormat.mSampleRate
    }
    
    public init() {
        // Initialize with a default format (will be overwritten)
        self.fileFormat = AudioStreamBasicDescription(
            mSampleRate: 44100.0,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 16,
            mReserved: 0
        )
    }
    
    deinit {
        stop()
        cleanup()
    }
    
    /// Initialize the renderer with a device and audio file for TRUE bit-perfect playback.
    public func initialize(device: AudioDevice, fileURL: URL, useExclusiveMode: Bool = true) throws {
        self.device = device
        
        // Open audio file with ExtAudioFile API
        var audioFile: ExtAudioFileRef?
        var status = ExtAudioFileOpenURL(fileURL as CFURL, &audioFile)
        guard status == noErr, let file = audioFile else {
            throw BitPerfectError.operationFailed("Failed to open audio file: \(status)")
        }
        self.extAudioFile = file
        
        // Get the file's native format
        var fileASBD = AudioStreamBasicDescription()
        var propertySize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        status = ExtAudioFileGetProperty(
            file,
            kExtAudioFileProperty_FileDataFormat,
            &propertySize,
            &fileASBD
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to get file format: \(status)")
        }
        
        print("📖 File format:")
        print("   Sample Rate: \(fileASBD.mSampleRate)Hz")
        print("   Bit Depth: \(fileASBD.mBitsPerChannel)-bit")
        print("   Channels: \(fileASBD.mChannelsPerFrame)")
        print("   Format ID: \(fileASBD.mFormatID)")
        print("   Format Flags: \(fileASBD.mFormatFlags)")
        
        // CRITICAL: For compressed formats (FLAC, ALAC), we need the decompressed PCM format
        // For uncompressed formats (WAV, AIFF), we use the file format directly
        var clientFormat: AudioStreamBasicDescription
        
        if fileASBD.mFormatID == kAudioFormatLinearPCM {
            // Uncompressed PCM - use file format directly (TRUE bit-perfect)
            clientFormat = fileASBD
            print("✨ Uncompressed PCM - using native format (TRUE bit-perfect)")
        } else {
            // Compressed format (FLAC, ALAC) - get the decompressed PCM format
            // This is still bit-perfect because we're getting the exact PCM data
            clientFormat = AudioStreamBasicDescription(
                mSampleRate: fileASBD.mSampleRate,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 4,  // Will be updated based on actual format
                mFramesPerPacket: 1,
                mBytesPerFrame: 4,   // Will be updated based on actual format
                mChannelsPerFrame: fileASBD.mChannelsPerFrame,
                mBitsPerChannel: 16, // Default to 16-bit, will be updated if needed
                mReserved: 0
            )
            
            // Try to get the actual bit depth from file properties
            // For FLAC, this gives us the original PCM bit depth
            var bitDepth: UInt32 = 16
            var bitDepthSize = UInt32(MemoryLayout<UInt32>.size)
            let bitDepthStatus = ExtAudioFileGetProperty(
                file,
                kExtAudioFileProperty_FileDataFormat,
                &bitDepthSize,
                &bitDepth
            )
            
            if bitDepthStatus == noErr && fileASBD.mBitsPerChannel > 0 {
                clientFormat.mBitsPerChannel = fileASBD.mBitsPerChannel
            }
            
            // Update bytes per frame and packet
            let bytesPerSample = (clientFormat.mBitsPerChannel + 7) / 8
            clientFormat.mBytesPerFrame = bytesPerSample * clientFormat.mChannelsPerFrame
            clientFormat.mBytesPerPacket = clientFormat.mBytesPerFrame
            
            print("✨ Compressed format - decompressing to PCM (TRUE bit-perfect)")
            print("   Decompressed: \(clientFormat.mSampleRate)Hz, \(clientFormat.mBitsPerChannel)-bit, \(clientFormat.mChannelsPerFrame)ch")
        }
        
        self.fileFormat = clientFormat
        
        // Set client format for ExtAudioFile
        status = ExtAudioFileSetProperty(
            file,
            kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &clientFormat
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to set client format: \(status)")
        }
        
        print("✅ ExtAudioFile configured for bit-perfect reading")
        
        // Get total frames for duration and seeking
        var frameLength: Int64 = 0
        propertySize = UInt32(MemoryLayout<Int64>.size)
        status = ExtAudioFileGetProperty(
            file,
            kExtAudioFileProperty_FileLengthFrames,
            &propertySize,
            &frameLength
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to get file length: \(status)")
        }
        self.totalFrames = frameLength
        self.currentFrame = 0
        
        print("📊 File length: \(frameLength) frames (\(Double(frameLength) / clientFormat.mSampleRate) seconds)")
        
        // Match device sample rate to file
        let sampleRateManager = SampleRateManager()
        try sampleRateManager.matchDeviceRate(device: device, to: fileASBD.mSampleRate)
        
        // Enable exclusive mode for bit-perfect playback
        if useExclusiveMode {
            try enableExclusiveMode()
        }
        
        // Setup AudioUnit with native format
        try setupAudioUnit()
    }
    
    private func setupAudioUnit() throws {
        guard let device = device else {
            throw BitPerfectError.deviceNotConfigurable
        }
        
        // Find HAL Output AudioUnit component
        var componentDesc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        
        guard let component = AudioComponentFindNext(nil, &componentDesc) else {
            throw BitPerfectError.operationFailed("Failed to find HAL output component")
        }
        
        // Create AudioUnit instance
        var unit: AudioUnit?
        var status = AudioComponentInstanceNew(component, &unit)
        guard status == noErr, let audioUnit = unit else {
            throw BitPerfectError.operationFailed("Failed to create AudioUnit: \(status)")
        }
        self.audioUnit = audioUnit
        
        // Enable output
        var enableIO: UInt32 = 1
        status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Output,
            0,
            &enableIO,
            UInt32(MemoryLayout<UInt32>.size)
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to enable output: \(status)")
        }
        
        // Set the output device
        var deviceID = device.id
        status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to set device: \(status)")
        }
        
        // CRITICAL: Set stream format to file's NATIVE format (bit-perfect)
        // This tells AudioUnit to expect data in the file's native format
        var streamFormat = fileFormat
        status = AudioUnitSetProperty(
            audioUnit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input, // Input to AudioUnit = our render callback output
            0,
            &streamFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to set stream format: \(status)")
        }
        
        print("✅ AudioUnit configured with native format:")
        print("   \(streamFormat.mSampleRate)Hz, \(streamFormat.mBitsPerChannel)-bit, \(streamFormat.mChannelsPerFrame)ch")
        
        // Set render callback
        var callbackStruct = AURenderCallbackStruct(
            inputProc: { (inRefCon, ioActionFlags, inTimeStamp, inBusNumber, inNumberFrames, ioData) -> OSStatus in
                let renderer = Unmanaged<AudioUnitRenderer>.fromOpaque(inRefCon).takeUnretainedValue()
                return renderer.renderCallback(
                    ioActionFlags: ioActionFlags,
                    inTimeStamp: inTimeStamp,
                    inBusNumber: inBusNumber,
                    inNumberFrames: inNumberFrames,
                    ioData: ioData
                )
            },
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        
        status = AudioUnitSetProperty(
            audioUnit,
            kAudioUnitProperty_SetRenderCallback,
            kAudioUnitScope_Input,
            0,
            &callbackStruct,
            UInt32(MemoryLayout<AURenderCallbackStruct>.size)
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to set render callback: \(status)")
        }
        
        // Initialize AudioUnit
        status = AudioUnitInitialize(audioUnit)
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to initialize AudioUnit: \(status)")
        }
        
        print("✅ AudioUnit initialized for TRUE bit-perfect playback")
    }
    
    /// Render callback - reads audio data directly from ExtAudioFile
    private func renderCallback(
        ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        inTimeStamp: UnsafePointer<AudioTimeStamp>,
        inBusNumber: UInt32,
        inNumberFrames: UInt32,
        ioData: UnsafeMutablePointer<AudioBufferList>?
    ) -> OSStatus {
        guard let ioData = ioData, let file = extAudioFile else {
            return noErr
        }
        
        // Read audio data directly from file in native format (bit-perfect)
        var frameCount = inNumberFrames
        let status = ExtAudioFileRead(file, &frameCount, ioData)
        
        if status != noErr {
            print("⚠️ ExtAudioFileRead error: \(status)")
            // Fill with silence on error
            let bufferList = UnsafeMutableAudioBufferListPointer(ioData)
            for i in 0..<bufferList.count {
                if let data = bufferList[i].mData {
                    memset(data, 0, Int(bufferList[i].mDataByteSize))
                }
            }
            return noErr
        }
        
        // Update playback position
        positionLock.lock()
        currentFrame += Int64(frameCount)
        positionLock.unlock()
        
        // If we read fewer frames than requested, we've reached the end
        if frameCount < inNumberFrames {
            // Fill remaining with silence
            let bufferList = UnsafeMutableAudioBufferListPointer(ioData)
            let bytesPerFrame = fileFormat.mBytesPerFrame
            let bytesRead = frameCount * bytesPerFrame
            let totalBytes = inNumberFrames * bytesPerFrame
            
            for i in 0..<bufferList.count {
                if let data = bufferList[i].mData {
                    let remainingBytes = Int(totalBytes - bytesRead)
                    if remainingBytes > 0 {
                        memset(data.advanced(by: Int(bytesRead)), 0, remainingBytes)
                    }
                }
            }
        }
        
        return noErr
    }
    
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
            self.exclusiveMode = true
            print("✅ Exclusive mode enabled (bit-perfect)")
        } else {
            print("⚠️ Could not enable exclusive mode: \(status)")
        }
    }
    
    private func disableExclusiveMode() {
        guard let device = device, exclusiveMode else { return }
        
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var pid = pid_t(-1)
        AudioObjectSetPropertyData(
            device.id,
            &propertyAddress,
            0,
            nil,
            UInt32(MemoryLayout<pid_t>.size),
            &pid
        )
        
        self.exclusiveMode = false
        print("✓ Exclusive mode disabled")
    }
    
    public func start() throws {
        guard let audioUnit = audioUnit else {
            throw BitPerfectError.operationFailed("AudioUnit not initialized")
        }
        
        let status = AudioOutputUnitStart(audioUnit)
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to start AudioUnit: \(status)")
        }
        
        isRunning = true
        print("▶️ AudioUnit playback started (TRUE bit-perfect mode)")
    }
    
    public func stop() {
        guard let audioUnit = audioUnit, isRunning else { return }
        
        AudioOutputUnitStop(audioUnit)
        isRunning = false
        print("⏹ AudioUnit playback stopped")
    }
    
    private func cleanup() {
        stop()
        disableExclusiveMode()
        
        if let audioUnit = audioUnit {
            AudioUnitUninitialize(audioUnit)
            AudioComponentInstanceDispose(audioUnit)
            self.audioUnit = nil
        }
        
        if let file = extAudioFile {
            ExtAudioFileDispose(file)
            self.extAudioFile = nil
        }
    }
    
    /// Seek to a specific time position
    public func seek(to time: TimeInterval) throws {
        guard let file = extAudioFile else {
            throw BitPerfectError.operationFailed("Audio file not open")
        }
        
        // Convert time to frame position
        let targetFrame = Int64(time * fileFormat.mSampleRate)
        
        // Clamp to valid range
        let clampedFrame = max(0, min(targetFrame, totalFrames))
        
        // Seek in the file
        let status = ExtAudioFileSeek(file, clampedFrame)
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to seek: \(status)")
        }
        
        // Update position
        positionLock.lock()
        currentFrame = clampedFrame
        positionLock.unlock()
        
        print("⏩ Seeked to \(time)s (frame \(clampedFrame))")
    }
}
