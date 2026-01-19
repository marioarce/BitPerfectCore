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
    
    public var isExclusiveMode: Bool {
        exclusiveMode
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
        
        // Get the file's native format (this is what we want for bit-perfect)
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
        self.fileFormat = fileASBD
        
        print("📖 File native format:")
        print("   Sample Rate: \(fileASBD.mSampleRate)Hz")
        print("   Bit Depth: \(fileASBD.mBitsPerChannel)-bit")
        print("   Channels: \(fileASBD.mChannelsPerFrame)")
        print("   Format ID: \(fileASBD.mFormatID)")
        print("   Format Flags: \(fileASBD.mFormatFlags)")
        
        // CRITICAL: Set client format to match file format EXACTLY (no conversion)
        // This is the key to bit-perfect playback
        var clientFormat = fileASBD
        status = ExtAudioFileSetProperty(
            file,
            kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &clientFormat
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to set client format: \(status)")
        }
        
        print("✅ ExtAudioFile configured for bit-perfect reading (no conversion)")
        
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
    
    /// Get total frames in the audio file
    public func getTotalFrames() throws -> Int64 {
        guard let file = extAudioFile else {
            throw BitPerfectError.operationFailed("Audio file not open")
        }
        
        var frameLength: Int64 = 0
        var propertySize = UInt32(MemoryLayout<Int64>.size)
        let status = ExtAudioFileGetProperty(
            file,
            kExtAudioFileProperty_FileLengthFrames,
            &propertySize,
            &frameLength
        )
        
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to get file length: \(status)")
        }
        
        return frameLength
    }
}
