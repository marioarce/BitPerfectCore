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
    /// The file's own sample rate. `fileFormat` holds the client (playback) format,
    /// whose rate differs when the stream is resampled.
    private var sourceSampleRate: Double = 0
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
    
    /// What is actually being played compared with the file, set by `initialize`.
    /// Nil until initialization succeeds.
    public private(set) var status: PlaybackStatus?
    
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
        self.status = nil
        
        // Log device information
        Log.renderer.info("Audio device: \(device.name) (\(device.manufacturer))")
        Log.renderer.debug("UID: \(device.uid) | ID: \(device.id) | Channels: \(device.channels)")
        Log.renderer.debug("Default: \(device.isDefault) | Built-in: \(device.isBuiltIn)")
        
        // Show current data source if available
        if let dataSource = device.getDataSource() {
            let sourceLower = dataSource.lowercased()
            let outputType: String
            if sourceLower.contains("optical") || sourceLower.contains("digital") {
                outputType = "Digital/Optical (S/PDIF)"
            } else if sourceLower.contains("internal") || sourceLower.contains("speaker") {
                outputType = "Built-in Analog"
            } else if sourceLower.contains("headphone") {
                outputType = "Headphone Jack"
            } else {
                outputType = dataSource
            }
            Log.renderer.info("Output type: \(outputType)")
        }
        
        Log.renderer.debug("Supported rates: \(device.supportedSampleRates.map { "\($0)Hz" }.joined(separator: ", "))")
        Log.renderer.debug("Supported depths: \(device.supportedBitDepths.map { "\($0)-bit" }.joined(separator: ", "))")
        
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
        
        self.sourceSampleRate = fileASBD.mSampleRate
        Log.renderer.info("File format: \(fileASBD.mSampleRate)Hz, \(fileASBD.mBitsPerChannel)-bit, \(fileASBD.mChannelsPerFrame)ch")
        Log.renderer.debug("Format ID: \(fileASBD.mFormatID) | Flags: \(fileASBD.mFormatFlags)")
        
        // CRITICAL: For compressed formats (FLAC, ALAC), we need the decompressed PCM format
        // For uncompressed formats (WAV, AIFF), we use the file format directly
        let (selectedFormat, bitDepthSource) = ClientFormat.make(
            fileFormat: fileASBD,
            metadataBitDepth: metadata?.bitDepth
        )
        var clientFormat = selectedFormat

        switch bitDepthSource {
        case .fileFormat:
            Log.renderer.info("Uncompressed PCM - using native format")
        case .fileBitsPerChannel:
            Log.renderer.debug("Using file format bit depth: \(clientFormat.mBitsPerChannel)-bit")
        case .formatFlags:
            Log.renderer.debug("Using source bit depth from the format flags: \(clientFormat.mBitsPerChannel)-bit")
        case .metadata:
            Log.renderer.debug("Using metadata bit depth: \(clientFormat.mBitsPerChannel)-bit")
        case .defaultForCompressed:
            Log.renderer.warning("Source bit depth unknown, decoding to \(AudioConstants.defaultCompressedFormatBitDepth)-bit so nothing is truncated")
        }
        if bitDepthSource != .fileFormat {
            Log.renderer.info("Compressed format - decompressing to PCM")
            Log.renderer.debug("Decompressed: \(clientFormat.mSampleRate)Hz, \(clientFormat.mBitsPerChannel)-bit, \(clientFormat.mChannelsPerFrame)ch")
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
                // Compatibility mode or a verified limit takes precedence. Use the policy's
                // choice under that limit, so the result is always a rate the device supports.
                finalTargetRate = recommendedRate
                Log.renderer.info("Explicit target rate \(requestedRate)Hz limited to \(finalTargetRate)Hz by device capability")
            } else {
                finalTargetRate = requestedRate
                Log.renderer.debug("Using explicitly requested target rate: \(requestedRate)Hz")
            }
        } else {
            // Use helper recommendation
            finalTargetRate = recommendedRate
        }
        
        // Apply sample rate conversion if needed
        if finalTargetRate != fileRate {
            Log.renderer.info("Sample rate conversion: \(fileRate)Hz → \(finalTargetRate)Hz")
            if let limitation = helper.getLimitationDescription(for: device) {
                Log.renderer.debug("Reason: \(limitation)")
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
            Log.renderer.debug("Adjusted frame count for downsampling: \(frameLength) frames")
        }
        
        self.totalFrames = frameLength
        self.currentFrame = 0
        
        Log.renderer.info("File length: \(frameLength) frames (\(Double(frameLength) / clientFormat.mSampleRate) seconds)")
        
        // Set device physical format to match file format (sample rate + bit depth + channels)
        // This is the proper way to configure the device for bit-perfect playback
        let sampleRateManager = SampleRateManager()
        Log.renderer.info("Configuring device physical format: \(clientFormat.mSampleRate)Hz, \(clientFormat.mBitsPerChannel)-bit, \(clientFormat.mChannelsPerFrame)ch")
        
        let actualDeviceFormat = try sampleRateManager.setDevicePhysicalFormat(device.id, format: clientFormat)
        
        // The format above is the stream's virtual format (what the HAL takes from apps).
        // The bit depth that reaches the DAC is the stream's physical format: ask for the
        // file's own depth at the playback rate.
        let wireBitDepth = SourceBitDepth.of(fileASBD).map(UInt32.init) ?? clientFormat.mBitsPerChannel
        let physicalFormat = sampleRateManager.setStreamPhysicalFormat(
            device.id,
            sampleRate: clientFormat.mSampleRate,
            bitDepth: wireBitDepth,
            channels: clientFormat.mChannelsPerFrame
        )
        
        // CRITICAL: Verify actual hardware format after setting
        // Query the actual hardware format to ensure it matches what we requested
        let verifiedFormat = try verifyActualHardwareFormat(deviceId: device.id)
        
        if verifiedFormat.mSampleRate != clientFormat.mSampleRate {
            Log.renderer.error("Device format mismatch: requested \(clientFormat.mSampleRate)Hz, actual \(verifiedFormat.mSampleRate)Hz")
            
            // Throw error to trigger immediate fallback (don't wait for silent buffer detection)
            throw BitPerfectError.deviceFormatRejected(
                requested: clientFormat.mSampleRate,
                actual: verifiedFormat.mSampleRate
            )
        }
        
        Log.renderer.info("Hardware format verified: \(verifiedFormat.mSampleRate)Hz matches requested format")
        
        // CRITICAL: If device changed bit depth, we must update our client format to match
        if actualDeviceFormat.mBitsPerChannel != clientFormat.mBitsPerChannel {
            Log.renderer.info("Adjusting client format: \(clientFormat.mBitsPerChannel)-bit to \(actualDeviceFormat.mBitsPerChannel)-bit")
            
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
            
            Log.renderer.debug("ExtAudioFile client format updated to match device")
        }
        
        // When the output forces resampling, use the converter's highest quality
        if !RatePolicy.ratesMatch(clientFormat.mSampleRate, fileASBD.mSampleRate) {
            applyMaximumConverterQuality(to: file)
        }
        
        // Update fileFormat to match the actual format we're using
        self.fileFormat = clientFormat
        
        // Enable exclusive mode for bit-perfect playback
        if useExclusiveMode {
            try enableExclusiveMode()
        }
        
        // Setup AudioUnit with native format
        try setupAudioUnit()
        
        // Record what is really being played, so the listener can be told the truth
        let playbackStatus = PlaybackStatus.evaluate(
            source: .init(sampleRate: fileASBD.mSampleRate, bitDepth: PlaybackStatus.sourceBitDepth(of: fileASBD)),
            stream: .init(sampleRate: clientFormat.mSampleRate, bitDepth: Int(clientFormat.mBitsPerChannel)),
            device: .init(
                sampleRate: verifiedFormat.mSampleRate,
                bitDepth: Self.wireBitDepth(physical: physicalFormat, virtual: actualDeviceFormat)
            ),
            isExclusive: exclusiveMode,
            isBuiltInOutput: device.isBuiltIn,
            deviceVolume: DeviceVolume.scalar(of: device.id, channels: clientFormat.mChannelsPerFrame),
            isMuted: DeviceVolume.isMuted(device.id)
        )
        self.status = playbackStatus
        Log.renderer.info("Playback status: \(playbackStatus.summary)")
    }
    
    /// The bit depth on the wire: the physical format's when the device exposes it,
    /// otherwise the virtual format's.
    private static func wireBitDepth(physical: AudioStreamBasicDescription?, virtual: AudioStreamBasicDescription) -> Int? {
        if let physical = physical, physical.mBitsPerChannel > 0 {
            return Int(physical.mBitsPerChannel)
        }
        return virtual.mBitsPerChannel > 0 ? Int(virtual.mBitsPerChannel) : nil
    }
    
    /// Sets ExtAudioFile's sample rate converter to its highest quality. The default
    /// quality is lower; this is only used when resampling is forced by the output.
    private func applyMaximumConverterQuality(to file: ExtAudioFileRef) {
        var converter: AudioConverterRef?
        var size = UInt32(MemoryLayout<AudioConverterRef?>.size)
        var status = ExtAudioFileGetProperty(file, kExtAudioFileProperty_AudioConverter, &size, &converter)
        guard status == noErr, let audioConverter = converter else {
            Log.renderer.warning("Could not access the sample rate converter: \(status)")
            return
        }
        
        var quality = UInt32(kAudioConverterQuality_Max)
        status = AudioConverterSetProperty(
            audioConverter,
            kAudioConverterSampleRateConverterQuality,
            UInt32(MemoryLayout<UInt32>.size),
            &quality
        )
        guard status == noErr else {
            Log.renderer.warning("Could not set the sample rate converter quality: \(status)")
            return
        }
        
        // Setting a nil converter config makes ExtAudioFile apply the converter change
        var config: CFArray? = nil
        status = withUnsafeMutablePointer(to: &config) { configPointer in
            ExtAudioFileSetProperty(
                file,
                kExtAudioFileProperty_ConverterConfig,
                UInt32(MemoryLayout<CFArray?>.size),
                configPointer
            )
        }
        if status == noErr {
            Log.renderer.info("Sample rate converter quality: maximum")
        } else {
            Log.renderer.warning("Could not apply the sample rate converter settings: \(status)")
        }
    }
    
    private func setupAudioUnit() throws {
        // Format has already been adjusted for optical output if needed
        // Just set up AudioUnit with the configured format
        try setupAudioUnitWithFormat(fileFormat)
        
        let fmt = fileFormat
        Log.renderer.info("AudioUnit configured: \(fmt.mSampleRate)Hz, \(fmt.mBitsPerChannel)-bit, \(fmt.mChannelsPerFrame)ch")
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
        
        Log.renderer.info("AudioUnit initialized")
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
        
        
        renderCallbackCount += 1  // Always increment
        
        // Read audio data directly from file in native format (bit-perfect)
        var frameCount = inNumberFrames
        let status = ExtAudioFileRead(file, &frameCount, ioData)
        
        if status != noErr {
            // Fill with silence on error
            for i in 0..<bufferList.count {
                if let data = bufferList[i].mData {
                    memset(data, 0, Int(bufferList[i].mDataByteSize))
                }
            }
            return noErr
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
            mElement: AudioConstants.propertyElementMain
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
            Log.renderer.info("Exclusive mode enabled")
        } else {
            Log.renderer.warning("Could not enable exclusive mode: \(status)")
        }
    }
    
    /// Verify the actual hardware format by querying the device directly
    /// This ensures the device actually accepted our requested format
    private func verifyActualHardwareFormat(deviceId: AudioDeviceID) throws -> AudioStreamBasicDescription {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: AudioConstants.propertyElementMain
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
        
        Log.renderer.debug("verifyActualHardwareFormat status: \(status)")
        
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to query actual hardware format: \(status)")
        }
        
        return actualFormat
    }
    
    /// Store device limitation in cache for persistent learning
    public func cacheDeviceLimitation(maxSampleRate: Double) {
        guard let device = device else { return }
        Self.deviceLimitations[device.uid] = maxSampleRate
        Log.renderer.info("Cached device limitation: \(device.name) max \(maxSampleRate)Hz")
    }
    
    private func disableExclusiveMode() {
        guard let device = device, exclusiveMode else { return }
        
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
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
        Log.renderer.info("Exclusive mode disabled")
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
        Log.renderer.info("AudioUnit playback started: \(self.status?.summary ?? "status unknown")")
    }
    
    public func stop() {
        guard let audioUnit = audioUnit, isRunning else { return }
        
        AudioOutputUnitStop(audioUnit)
        isRunning = false
        Log.renderer.info("AudioUnit playback stopped")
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
        
        // ExtAudioFileSeek takes a position in the file's own frames, while currentFrame
        // and totalFrames count client (playback) frames, which differ when resampling.
        let fileFrame: Int64
        if sourceSampleRate > 0, !RatePolicy.ratesMatch(sourceSampleRate, fileFormat.mSampleRate) {
            fileFrame = Int64((Double(clampedFrame) * sourceSampleRate / fileFormat.mSampleRate).rounded())
        } else {
            fileFrame = clampedFrame
        }
        
        // Seek in the file
        let status = ExtAudioFileSeek(file, fileFrame)
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to seek: \(status)")
        }
        
        // Update position
        positionLock.lock()
        currentFrame = clampedFrame
        positionLock.unlock()
        
        Log.renderer.debug("Seeked to \(time)s (frame \(clampedFrame))")
    }
}
