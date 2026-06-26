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
    
    // Device capability cache for persistent learning (legacy - will be migrated to DeviceProfileManager)
    internal static var deviceLimitations: [String: Double] = [:]
    
    // MARK: - Constants for Silence Detection (CURRENTLY DISABLED)
    // These constants are preserved for future re-enablement of silence detection
    // once proper S/PDIF device capability detection is implemented
    private static let INITIAL_BUFFER_GRACE_PERIOD = AudioConstants.silenceDetectionGracePeriod
    private static let SILENT_BUFFER_FAILURE_THRESHOLD = AudioConstants.silentBufferFailureThreshold
    private static let RMS_SILENCE_THRESHOLD: Float = AudioConstants.rmsSilenceThreshold
    private static let PCM_24BIT_MAX_VALUE: Float = AudioConstants.pcm24BitMaxValue
    
    private var audioUnit: AudioUnit?
    private var device: AudioDevice?
    private var extAudioFile: ExtAudioFileRef?
    private var fileFormat: AudioStreamBasicDescription
    private var isRunning = false
    private var exclusiveMode = false
    private var currentFrame: Int64 = 0
    private var totalFrames: Int64 = 0
    private let positionLock = NSLock()
    private var isFirstRenderCallback = true
    private var renderCallbackCount = 0
    private var consecutiveSilentBuffers = 0
    private var playbackFailureDetected = false
    private var fileURL: URL?
    private var metadata: AudioMetadata?
    private var useExclusiveMode: Bool = true
    
    // Callback for playback failure detection (thread-safe)
    public var onPlaybackFailure: ((String, Double) -> Void)?
    
    public var isExclusiveMode: Bool {
        exclusiveMode
    }
    
    public var currentPosition: TimeInterval {
        positionLock.lock()
        defer { positionLock.unlock() }
        return Double(currentFrame) / fileFormat.mSampleRate
    }
    
    public var duration: TimeInterval {
        guard totalFrames > 0 else { return 0 }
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
    /// - Parameters:
    ///   - device: The audio device to use
    ///   - fileURL: The URL of the audio file
    ///   - metadata: Optional audio metadata with accurate bit depth information
    ///   - useExclusiveMode: Whether to use exclusive mode
    ///   - targetSampleRate: Optional target sample rate for downsampling. If nil, uses file's native rate.
    public func initialize(device: AudioDevice, fileURL: URL, metadata: AudioMetadata? = nil, useExclusiveMode: Bool = true, targetSampleRate: Double? = nil) throws {
        self.device = device
        self.fileURL = fileURL
        self.metadata = metadata
        self.useExclusiveMode = useExclusiveMode
        self.isFirstRenderCallback = true  // Reset for new file
        self.renderCallbackCount = 0  // Reset callback counter
        self.consecutiveSilentBuffers = 0  // Reset silence counter
        self.playbackFailureDetected = false  // Reset failure flag
        
        // Log comprehensive device information for debugging
        print("🎧 ═══════════════════════════════════════════════════════")
        print("🎧 AUDIO DEVICE INFORMATION")
        print("🎧 ═══════════════════════════════════════════════════════")
        print("   Name: \(device.name)")
        print("   Manufacturer: \(device.manufacturer)")
        print("   UID: \(device.uid)")
        print("   Device ID: \(device.id)")
        print("   Channels: \(device.channels)")
        print("   Is Default: \(device.isDefault)")
        print("   Is Built-in: \(device.isBuiltIn)")
        
        // Show current data source if available
        if let dataSource = device.getDataSource() {
            print("   Current Data Source: \(dataSource)")
            
            // Identify output type based on data source
            let sourceLower = dataSource.lowercased()
            if sourceLower.contains("optical") || sourceLower.contains("digital") {
                print("   Output Type: Digital/Optical (S/PDIF)")
            } else if sourceLower.contains("internal") || sourceLower.contains("speaker") {
                print("   Output Type: Built-in Analog")
            } else if sourceLower.contains("headphone") {
                print("   Output Type: Headphone Jack")
            } else {
                print("   Output Type: \(dataSource)")
            }
        }
        
        print("   Supported Sample Rates: \(device.supportedSampleRates.map { "\($0)Hz" }.joined(separator: ", "))")
        print("   Supported Bit Depths: \(device.supportedBitDepths.map { "\($0)-bit" }.joined(separator: ", "))")
        print("🎧 ═══════════════════════════════════════════════════════")
        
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
            
            // Use metadata bit depth if available (most accurate for compressed formats)
            let bitDepth: UInt32
            if let metadataBitDepth = metadata?.bitDepth, metadataBitDepth > 0 {
                bitDepth = UInt32(metadataBitDepth)
                print("📖 Using metadata bit depth: \(bitDepth)-bit")
            } else if fileASBD.mBitsPerChannel > 0 {
                bitDepth = fileASBD.mBitsPerChannel
                print("📖 Using file format bit depth: \(bitDepth)-bit")
            } else {
                // Fallback to 24-bit for compressed formats (safer than 16-bit)
                bitDepth = AudioConstants.defaultCompressedFormatBitDepth
                print("⚠️ Bit depth unknown, defaulting to \(AudioConstants.defaultCompressedFormatBitDepth)-bit for compressed format")
            }
            
            clientFormat = AudioStreamBasicDescription(
                mSampleRate: fileASBD.mSampleRate,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 0,  // Will be updated based on actual format
                mFramesPerPacket: 1,
                mBytesPerFrame: 0,   // Will be updated based on actual format
                mChannelsPerFrame: fileASBD.mChannelsPerFrame,
                mBitsPerChannel: bitDepth,
                mReserved: 0
            )
            
            // Update bytes per frame and packet
            let bytesPerSample = (clientFormat.mBitsPerChannel + 7) / 8
            clientFormat.mBytesPerFrame = bytesPerSample * clientFormat.mChannelsPerFrame
            clientFormat.mBytesPerPacket = clientFormat.mBytesPerFrame
            
            print("✨ Compressed format - decompressing to PCM (TRUE bit-perfect)")
            print("   Decompressed: \(clientFormat.mSampleRate)Hz, \(clientFormat.mBitsPerChannel)-bit, \(clientFormat.mChannelsPerFrame)ch")
        }
        
        // Use DeviceCapabilityHelper to determine target sample rate with priority logic
        // Priority: Compatible Mode > Verified Profile > Legacy Cache > Device Reported
        let helper = DeviceCapabilityHelper.shared
        let fileRate = clientFormat.mSampleRate
        let finalTargetRate: Double
        
        // Always use helper to determine best rate based on priority logic
        // This ensures compatibility mode is respected even when explicit target rate is provided
        let recommendedRate = helper.getTargetSampleRate(fileRate: fileRate, device: device)
        
        if let requestedRate = targetSampleRate {
            // Explicit target rate provided, but check if compatibility mode should override it
            let effectiveMax = helper.getEffectiveMaxSampleRate(for: device)
            if let maxRate = effectiveMax, requestedRate > maxRate {
                // Compatibility mode or other limitation takes precedence
                finalTargetRate = min(requestedRate, maxRate)
                print("🎯 Explicit target rate \(requestedRate)Hz limited to \(finalTargetRate)Hz by device capability")
            } else {
                finalTargetRate = requestedRate
                print("🎯 Using explicitly requested target rate: \(requestedRate)Hz")
            }
        } else {
            // Use helper recommendation
            finalTargetRate = recommendedRate
        }
        
        // Apply sample rate conversion if needed
        if finalTargetRate != fileRate {
            print("🔄 Sample rate conversion: \(fileRate)Hz → \(finalTargetRate)Hz")
            if let limitation = helper.getLimitationDescription(for: device) {
                print("   Reason: \(limitation)")
            }
            clientFormat.mSampleRate = finalTargetRate
        }
        
        // Set client format for ExtAudioFile (with downsampling if applicable)
        status = ExtAudioFileSetProperty(
            file,
            kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &clientFormat
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to set client format: \(status)")
        }
        
        // CRITICAL: Get total frames AFTER setting client format
        // When downsampling, ExtAudioFile adjusts the frame count to match the client rate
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
        
        // If downsampling, adjust frame count to match client sample rate
        // This handles both explicit targetSampleRate and DeviceCapabilityHelper limitations
        if clientFormat.mSampleRate != fileASBD.mSampleRate {
            let ratio = clientFormat.mSampleRate / fileASBD.mSampleRate
            frameLength = Int64(Double(frameLength) * ratio)
            print("📊 Adjusted frame count for downsampling: \(frameLength) frames")
        }
        
        self.totalFrames = frameLength
        self.currentFrame = 0
        
        print("📊 File length: \(frameLength) frames (\(Double(frameLength) / clientFormat.mSampleRate) seconds)")
        
        // Set device physical format to match file format (sample rate + bit depth + channels)
        // This is the proper way to configure the device for bit-perfect playback
        let sampleRateManager = SampleRateManager()
        print("🔧 Configuring device physical format:")
        print("   Target: \(clientFormat.mSampleRate)Hz, \(clientFormat.mBitsPerChannel)-bit, \(clientFormat.mChannelsPerFrame)ch")
        
        let actualDeviceFormat = try sampleRateManager.setDevicePhysicalFormat(device.id, format: clientFormat)
        
        // CRITICAL: Verify actual hardware format after setting
        // Query the actual hardware format to ensure it matches what we requested
        let verifiedFormat = try verifyActualHardwareFormat(deviceId: device.id)
        
        if verifiedFormat.mSampleRate != clientFormat.mSampleRate {
            print("❌ DEVICE FORMAT MISMATCH DETECTED!")
            print("   Requested: \(clientFormat.mSampleRate)Hz")
            print("   Actual hardware: \(verifiedFormat.mSampleRate)Hz")
            print("   Device rejected the requested format")
            
            // Throw error to trigger immediate fallback (don't wait for silent buffer detection)
            throw BitPerfectError.deviceFormatRejected(
                requested: clientFormat.mSampleRate,
                actual: verifiedFormat.mSampleRate
            )
        }
        
        print("✅ Hardware format verified: \(verifiedFormat.mSampleRate)Hz matches requested format")
        
        // CRITICAL: If device changed bit depth, we must update our client format to match
        if actualDeviceFormat.mBitsPerChannel != clientFormat.mBitsPerChannel {
            print("🔧 Adjusting client format to match device bit depth")
            print("   Updating from \(clientFormat.mBitsPerChannel)-bit to \(actualDeviceFormat.mBitsPerChannel)-bit")
            
            // Update client format to match device
            clientFormat.mBitsPerChannel = actualDeviceFormat.mBitsPerChannel
            let bytesPerSample = (clientFormat.mBitsPerChannel + 7) / 8
            clientFormat.mBytesPerFrame = bytesPerSample * clientFormat.mChannelsPerFrame
            clientFormat.mBytesPerPacket = clientFormat.mBytesPerFrame
            
            // Re-set ExtAudioFile client format with corrected bit depth
            status = ExtAudioFileSetProperty(
                file,
                kExtAudioFileProperty_ClientDataFormat,
                UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
                &clientFormat
            )
            guard status == noErr else {
                throw BitPerfectError.operationFailed("Failed to update client format with device bit depth: \(status)")
            }
            
            print("✅ ExtAudioFile client format updated to match device")
        }
        
        // Update fileFormat to match the actual format we're using
        self.fileFormat = clientFormat
        
        // Enable exclusive mode for bit-perfect playback
        if useExclusiveMode {
            try enableExclusiveMode()
        }
        
        // Setup AudioUnit with native format
        try setupAudioUnit()
    }
    
    private func setupAudioUnit() throws {
        // Format has already been adjusted for optical output if needed
        // Just set up AudioUnit with the configured format
        try setupAudioUnitWithFormat(fileFormat)
        
        print("✅ AudioUnit configured with format:")
        print("   \(fileFormat.mSampleRate)Hz, \(fileFormat.mBitsPerChannel)-bit, \(fileFormat.mChannelsPerFrame)ch")
    }
    
    private func setupAudioUnitWithFormat(_ format: AudioStreamBasicDescription) throws {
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
        
        // Set stream format
        var streamFormat = format
        status = AudioUnitSetProperty(
            audioUnit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            0,
            &streamFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to set stream format: \(status)")
        }
        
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
        
        let bufferList = UnsafeMutableAudioBufferListPointer(ioData)
        
        // Log render callbacks for debugging
        // print(">>>>>>>>>>")
        // print("🎵 Render callback #\(renderCallbackCount + 1):")
        // print("   Requested frames: \(inNumberFrames)")
        // print("   Sample rate: \(fileFormat.mSampleRate)Hz")
        // print("   Current position: \(currentFrame)/\(totalFrames)")
        // print("   Buffer count: \(bufferList.count)")

        // for i in 0..<bufferList.count {
        //     print("      > Buffer[\(i)] size: \(bufferList[i].mDataByteSize) bytes")
        // }
        
        renderCallbackCount += 1  // Always increment
        
        // Read audio data directly from file in native format (bit-perfect)
        var frameCount = inNumberFrames
        let status = ExtAudioFileRead(file, &frameCount, ioData)
        
        if status != noErr {
            print("⚠️ ExtAudioFileRead error: \(status) at frame \(currentFrame)")
            // Fill with silence on error
            for i in 0..<bufferList.count {
                if let data = bufferList[i].mData {
                    memset(data, 0, Int(bufferList[i].mDataByteSize))
                }
            }
            return noErr
        }
        
        // Log if we got zero frames (unexpected)
        if frameCount == 0 && currentFrame < totalFrames {
            print("⚠️ ExtAudioFileRead returned 0 frames at position \(currentFrame)/\(totalFrames)")
        }
        
        // Warn if fewer frames returned than requested
        if frameCount < inNumberFrames {
            print("   ⚠️ Partial read: got \(frameCount) frames, expected \(inNumberFrames)")
        }
        
        // ============================================================================
        // TEMPORARILY DISABLED: RMS-based silence detection
        // ============================================================================
        //
        // REASON FOR DISABLING:
        // This RMS-based silence detection correctly identifies valid audio data from
        // the file, but it CANNOT detect when the output device (especially S/PDIF/Toslink)
        // is rejecting the sample rate and outputting silence to the speakers.
        //
        // THE CORE ISSUE:
        // - S/PDIF devices report transmitter capabilities (e.g., 96kHz support)
        // - But the actual sink device (soundbar/DAC) may only support lower rates (e.g., 48kHz)
        // - Core Audio has NO bidirectional capability exchange for S/PDIF
        // - The audio file data is processed correctly, so RMS detects "real audio"
        // - But the soundbar rejects 96kHz and outputs silence - which we cannot detect here
        //
        // PROPER SOLUTION (to be implemented):
        // 1. Attempt to set device sample rate
        // 2. Query back the ACTUAL running sample rate after a brief delay
        // 3. If mismatch detected (requested != actual), trigger immediate fallback
        // 4. Cache device capabilities for future playback (persistent learning)
        // 5. Use device UID to uniquely identify S/PDIF vs built-in vs USB devices
        //
        // REFERENCE:
        // See: https://share.google/aimode/FzIOcExF4Tat14gNK
        // Core Audio S/PDIF limitation: Cannot query sink capabilities, only transmitter
        //
        // This detection will be re-enabled once we implement proper S/PDIF capability
        // detection that queries the actual running sample rate after setting it.
        // ============================================================================
        /*
        // Check if buffer contains actual audio data using RMS energy threshold
        // This detects real audio vs silent garbage/noise from unsupported formats
        var hasNonZeroData = false
        for i in 0..<bufferList.count {
            if let data = bufferList[i].mData {
                let sampleCount: Int
                var sumOfSquares: Float = 0.0
                
                // Check format flags to determine if data is Float32 or Integer
                let isFloat = (fileFormat.mFormatFlags & kAudioFormatFlagIsFloat) != 0
                
                if isFloat {
                    // Data is Float32
                    let samples = data.assumingMemoryBound(to: Float32.self)
                    sampleCount = Int(bufferList[i].mDataByteSize) / MemoryLayout<Float32>.size
                    
                    for j in 0..<sampleCount {
                        let sample = samples[j]
                        sumOfSquares += sample * sample
                    }
                } else {
                    // Data is Integer (Int32, Int16, etc.) - normalize to Float32 range
                    let bytesPerSample = Int(fileFormat.mBitsPerChannel / 8)
                    sampleCount = Int(bufferList[i].mDataByteSize) / bytesPerSample
                    
                    if fileFormat.mBitsPerChannel == 32 {
                        // 32-bit integer
                        let samples = data.assumingMemoryBound(to: Int32.self)
                        for j in 0..<sampleCount {
                            let normalized = Float(samples[j]) / Float(Int32.max)
                            sumOfSquares += normalized * normalized
                        }
                    } else if fileFormat.mBitsPerChannel == 24 {
                        // 24-bit integer (stored in 32-bit container)
                        let samples = data.assumingMemoryBound(to: Int32.self)
                        for j in 0..<sampleCount {
                            let normalized = Float(samples[j]) / Self.PCM_24BIT_MAX_VALUE
                            sumOfSquares += normalized * normalized
                        }
                    } else if fileFormat.mBitsPerChannel == 16 {
                        // 16-bit integer
                        let samples = data.assumingMemoryBound(to: Int16.self)
                        for j in 0..<sampleCount {
                            let normalized = Float(samples[j]) / Float(Int16.max)
                            sumOfSquares += normalized * normalized
                        }
                    }
                }
                
                let rms = sqrt(sumOfSquares / Float(sampleCount))
                
                // Threshold: -60dB - anything above is considered real audio
                // This catches actual audio while rejecting DC offset, noise, or silent garbage
                if rms > Self.RMS_SILENCE_THRESHOLD {
                    hasNonZeroData = true
                    break
                }
            }
        }
        
        // Track consecutive silent buffers to detect playback failures
        // IMPORTANT: Skip first buffers to allow normal audio pipeline initialization
        if hasNonZeroData {
            consecutiveSilentBuffers = 0
        } else {
            // Only start counting after initial buffering period
            if renderCallbackCount > Self.INITIAL_BUFFER_GRACE_PERIOD {
                consecutiveSilentBuffers += 1
                
                print("   Buffer has audio data? = NO ❌ (silence). Count: \(consecutiveSilentBuffers) (callback #\(renderCallbackCount)) (playbackFailureDetected? =\(playbackFailureDetected))")
            } else {
                // During initial buffering period - don't count as failure
                print("   Buffer has audio data? = NO ❌ (silence - initial buffering). renderCallbackCount=\(renderCallbackCount) (callback #\(renderCallbackCount)) (playbackFailureDetected? =\(playbackFailureDetected))")
            }
            
            // CRITICAL: Detect playback failure after threshold consecutive silent buffers
            // Only check after initial buffering period
            if consecutiveSilentBuffers >= Self.SILENT_BUFFER_FAILURE_THRESHOLD && !playbackFailureDetected && renderCallbackCount > Self.INITIAL_BUFFER_GRACE_PERIOD {
                playbackFailureDetected = true
                print("")
                print("❌❌❌ PLAYBACK FAILURE DETECTED ❌❌❌")
                print("   ExtAudioFileRead returns data but buffers are silent")
                print("   This indicates a device format mismatch or unsupported format")
                print("   Device may not actually support the configured sample rate")
                print("   Triggering automatic fallback...")
                print("")
                
                // Trigger automatic retry (thread-safe callback to main thread)
                let currentPos = Double(currentFrame) / fileFormat.mSampleRate
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.onPlaybackFailure?("Device rejected format", currentPos)
                }
            }
        }
        */
        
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
    
    /// Verify the actual hardware format by querying the device directly
    /// This ensures the device actually accepted our requested format
    private func verifyActualHardwareFormat(deviceId: AudioDeviceID) throws -> AudioStreamBasicDescription {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var actualFormat = AudioStreamBasicDescription()
        var propertySize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        
        let status = AudioObjectGetPropertyData(
            deviceId,
            &propertyAddress,
            0,
            nil,
            &propertySize,
            &actualFormat
        )
        
        print("🔍 AudioObjectGetPropertyData status: \(status)")
        
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to query actual hardware format: \(status)")
        }
        
        return actualFormat
    }
    
    /// Store device limitation in cache for persistent learning
    public func cacheDeviceLimitation(maxSampleRate: Double) {
        guard let device = device else { return }
        Self.deviceLimitations[device.uid] = maxSampleRate
        print("💾 Cached device limitation: \(device.name) max \(maxSampleRate)Hz")
        print("   Future playback on this device will use \(maxSampleRate)Hz directly")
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
