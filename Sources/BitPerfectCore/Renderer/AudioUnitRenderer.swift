import Foundation
import CoreAudio
import AudioToolbox
import AVFoundation
import CBitPerfectAtomics

/// What the render callback needs, in plain memory, so the real-time thread touches
/// no Swift object (no retain, release, lock or allocation).
struct RenderContext {
    /// `bp_ring_buffer *` filled by the `StreamDecoder`.
    let ring: OpaquePointer
    /// `bp_atomic_int64 *`: client frames handed to the output so far.
    let framesPlayed: OpaquePointer
    /// `bp_atomic_int64 *`: callbacks that found the buffer short before the end.
    let underruns: OpaquePointer
    /// `bp_atomic_int64 *`: 1 once the decoder reached the end of the last file.
    let endOfStream: OpaquePointer
    let bytesPerFrame: UInt32
}

/// AudioUnit-based renderer for TRUE bit-perfect audio playback.
///
/// The file is read with `ExtAudioFile` in the client format chosen by `ClientFormat`
/// (no AVAudioFile, so no forced float conversion), and the AUHAL output unit runs in
/// exclusive (hog) mode when asked.
///
/// Real-time safety: a `StreamDecoder` thread decodes the file into a lock-free ring
/// buffer, and the render callback only copies from that buffer. No disk access,
/// decoding, lock or allocation happens on the audio thread.
///
/// Gapless playback: `queueNext(url:metadata:)` queues a file that reads into the same
/// samples as the current one. The decoder continues into it in the same buffer, so it
/// follows with no gap, and `advanceIfNextStarted()` makes it the current file once it
/// is heard.
///
/// Threading: `initialize`, `start`, `stop`, `seek`, `queueNext`, `advanceIfNextStarted`
/// and the properties are called from one control thread (the engine's).
public final class AudioUnitRenderer {
    
    // Device capability cache for this session (legacy, to be migrated to DeviceProfileManager).
    // Read and written from control threads only, under the lock.
    private static let deviceLimitationsLock = NSLock()
    private static var deviceLimitationsStorage: [String: Double] = [:]
    internal static var deviceLimitations: [String: Double] {
        deviceLimitationsLock.lock()
        defer { deviceLimitationsLock.unlock() }
        return deviceLimitationsStorage
    }
    
    private var audioUnit: AudioUnit?
    private var device: AudioDevice?
    /// The file playing now.
    private var current: OpenAudioFile?
    /// The file queued to follow it with no gap, if any.
    private var next: OpenAudioFile?
    private var nextMetadata: AudioMetadata?
    /// The client (playback) format, shared by the current and the queued file. Its rate
    /// differs from the file's own rate when the stream is resampled.
    private var fileFormat: AudioStreamBasicDescription
    private var isRunning = false
    private var exclusiveMode = false
    private var metadata: AudioMetadata?
    private var useExclusiveMode: Bool = true
    /// Set when the audio service stopped answering: releasing the output then makes no
    /// more Core Audio calls, which would only wait again (the output unit is leaked;
    /// exclusive mode ends when the app quits or the audio service restarts).
    private var serviceUnresponsive = false
    /// The stream frame where the current file starts. Frames are counted in one
    /// sequence across the files of a gapless run.
    private var trackStartFrame: Int64 = 0
    
    // Playback pipeline: decoder thread → ring buffer → render callback
    private var ring: RingBuffer?
    private var decoder: StreamDecoder?
    private var renderContext: UnsafeMutablePointer<RenderContext>?
    private let framesPlayed = AtomicInt64(0)
    private let underruns = AtomicInt64(0)
    private let endOfStream = AtomicInt64(0)
    /// The levels of the decoded audio, by stream frame; nil for a format it can't read.
    private var levelMeter: LevelMeter?
    /// 1 while levels are measured. Shared with the decoder; set by the engine.
    let metering = AtomicInt64(0)
    
    /// Called when playback is found to fail at the configured format, with a reason and
    /// the position to resume from. Nothing calls it at the moment: silence detection on
    /// the render thread could not tell a rejected S/PDIF rate from real silence (Core
    /// Audio cannot query what the far end of an S/PDIF link accepts), so it was removed.
    public var onPlaybackFailure: ((String, Double) -> Void)?
    
    /// What is actually being played compared with the file, set by `initialize`.
    /// Nil until initialization succeeds.
    public private(set) var status: PlaybackStatus?
    
    public var isExclusiveMode: Bool {
        exclusiveMode
    }
    
    /// The position in the current file. Right after a gapless join, until
    /// `advanceIfNextStarted()` notices it, it stays at the end of the current file.
    public var currentPosition: TimeInterval {
        var frames = max(framesPlayed.value - trackStartFrame, 0)
        if let current = current, current.clientFrames > 0 {
            frames = min(frames, current.clientFrames)
        }
        return Double(frames) / fileFormat.mSampleRate
    }

    /// The left and right levels of what the output is playing now (the RMS of its
    /// ~20 ms block), or nil while metering is off, the output is stopped or nothing was
    /// measured for this point yet.
    public func channelLevels() -> ChannelLevels? {
        guard isRunning, metering.value == 1, let meter = levelMeter else { return nil }
        return meter.levels(at: framesPlayed.value, window: 1)
    }

    /// The file playing now.
    public var currentURL: URL? {
        current?.url
    }

    /// The file queued to follow the current one with no gap, if any.
    public var queuedURL: URL? {
        next?.url
    }
    
    /// True once every frame of the file has been handed to the output.
    public var hasReachedEnd: Bool {
        endOfStream.value == 1 && (ring?.readable ?? 0) == 0
    }
    
    /// How many times the output asked for audio before the decoder had it ready
    /// (each one is an audible dropout).
    public var underrunCount: Int64 {
        underruns.value
    }
    
    /// The length of the current file.
    public var duration: TimeInterval {
        guard let current = current, current.clientFrames > 0 else { return 0 }
        return Double(current.clientFrames) / fileFormat.mSampleRate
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
    ///
    /// Calling it again (for example to retry at another rate) first releases everything
    /// the previous call set up, and a failed call releases what it had set up.
    ///
    /// Exclusive mode taken with `takeExclusiveMode(of:)` on the same device is kept.
    public func initialize(device: AudioDevice, fileURL: URL, metadata: AudioMetadata? = nil, useExclusiveMode: Bool = true, targetSampleRate: Double? = nil) throws {
        cleanup(keepingExclusiveMode: exclusiveMode && self.device?.id == device.id)
        do {
            try configure(
                device: device,
                fileURL: fileURL,
                metadata: metadata,
                useExclusiveMode: useExclusiveMode,
                targetSampleRate: targetSampleRate
            )
        } catch {
            if case BitPerfectError.deviceNotResponding = error {
                serviceUnresponsive = true
            }
            cleanup()
            throw error
        }
    }
    
    private func configure(device: AudioDevice, fileURL: URL, metadata: AudioMetadata?, useExclusiveMode: Bool, targetSampleRate: Double?) throws {
        self.device = device
        self.metadata = metadata
        self.useExclusiveMode = useExclusiveMode
        self.status = nil
        
        // Exclusive mode first, so no other app's audio runs on the device while its
        // rate and format change. On macOS 10.15 a USB DAC drops out briefly at each
        // format change, and a request for exclusive mode arriving during that dropout
        // could leave coreaudiod deadlocked.
        if useExclusiveMode && !exclusiveMode {
            try enableExclusiveMode()
        }
        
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
        
        // Open audio file with ExtAudioFile API, and read the file's native format
        let file = try OpenAudioFile(url: fileURL)
        self.current = file
        let fileASBD = file.dataFormat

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
        
        // Set client format for ExtAudioFile (with downsampling if applicable). The
        // length is read after it, in client frames.
        try file.setClientFormat(clientFormat)
        let frameLength = file.clientFrames

        Log.renderer.info("File length: \(frameLength) frames (\(Double(frameLength) / clientFormat.mSampleRate) seconds)")
        
        // Set device physical format to match file format (sample rate + bit depth + channels)
        // This is the proper way to configure the device for bit-perfect playback
        let sampleRateManager = SampleRateManager()
        Log.renderer.info("Configuring device physical format: \(clientFormat.mSampleRate)Hz, \(clientFormat.mBitsPerChannel)-bit, \(clientFormat.mChannelsPerFrame)ch")
        
        let actualDeviceFormat = try sampleRateManager.setDevicePhysicalFormat(device.id, format: clientFormat, deviceName: device.name)
        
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
            try file.setClientFormat(clientFormat)

            Log.renderer.debug("ExtAudioFile client format updated to match device")
        }

        // When the output forces resampling, use the converter's highest quality
        if !RatePolicy.ratesMatch(clientFormat.mSampleRate, fileASBD.mSampleRate) {
            applyMaximumConverterQuality(to: file.ref)
        }

        // Update fileFormat to match the actual format we're using
        self.fileFormat = clientFormat

        // The decoder thread and ring buffer the render callback reads from
        try preparePipeline(file: file.ref, format: clientFormat)
        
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
        if let error = HALStatus.noAnswerError(status, device: device.name, step: "selecting the output device") {
            throw error
        }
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
        guard let renderContext = renderContext else {
            throw BitPerfectError.operationFailed("Playback buffer not prepared")
        }
        var callbackStruct = AURenderCallbackStruct(
            inputProc: Self.renderProc,
            inputProcRefCon: UnsafeMutableRawPointer(renderContext)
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
        if let error = HALStatus.noAnswerError(status, device: device.name, step: "preparing the output") {
            throw error
        }
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to initialize AudioUnit: \(status)")
        }
        
        Log.renderer.info("AudioUnit initialized")
    }
    
    /// Prepares the ring buffer, the decoder and the render context for a file whose
    /// client format is already set.
    private func preparePipeline(file: ExtAudioFileRef, format: AudioStreamBasicDescription) throws {
        let bytesPerFrame = Int(format.mBytesPerFrame)
        let frames = max(Int(format.mSampleRate * AudioConstants.decodeAheadSeconds), StreamDecoder.chunkFrames)
        guard bytesPerFrame > 0, let ring = RingBuffer(capacity: frames * bytesPerFrame) else {
            throw BitPerfectError.operationFailed("Could not allocate the playback buffer")
        }
        
        framesPlayed.value = 0
        underruns.value = 0
        endOfStream.value = 0
        trackStartFrame = 0

        let context = UnsafeMutablePointer<RenderContext>.allocate(capacity: 1)
        context.initialize(to: RenderContext(
            ring: ring.handle,
            framesPlayed: framesPlayed.handle,
            underruns: underruns.handle,
            endOfStream: endOfStream.handle,
            bytesPerFrame: UInt32(bytesPerFrame)
        ))
        
        self.ring = ring
        self.renderContext = context
        let meter = LevelMeter(format: format)
        if meter == nil {
            Log.renderer.debug("No channel levels for this format")
        }
        self.levelMeter = meter
        self.decoder = StreamDecoder(file: file, format: format, ring: ring, endOfStream: endOfStream, levelMeter: meter, metering: metering)
        Log.renderer.debug("Playback buffer: \(frames) frames (\(AudioConstants.decodeAheadSeconds)s)")
    }
    
    /// The render callback. It runs on the real-time audio thread, so it only copies
    /// from the ring buffer and updates C atomics: no Swift object, lock, allocation,
    /// disk access or logging.
    private static let renderProc: AURenderCallback = { inRefCon, ioActionFlags, _, _, inNumberFrames, ioData in
        let context = inRefCon.assumingMemoryBound(to: RenderContext.self).pointee
        guard let ioData = ioData else { return noErr }
        let buffers = UnsafeMutableAudioBufferListPointer(ioData)
        guard buffers.count > 0, let destination = buffers[0].mData else { return noErr }
        
        let bytesPerFrame = Int(context.bytesPerFrame)
        let wanted = min(Int(inNumberFrames) * bytesPerFrame, Int(buffers[0].mDataByteSize))
        let copied = bp_ring_buffer_read(context.ring, destination, wanted)
        
        if copied < wanted {
            // Short: silence for the rest. Before the end of the file this is a dropout.
            memset(destination + copied, 0, wanted - copied)
            if bp_atomic_int64_load(context.endOfStream) == 0 {
                bp_atomic_int64_add(context.underruns, 1)
            }
            if copied == 0 {
                ioActionFlags.pointee.insert(.unitRenderAction_OutputIsSilence)
            }
        }
        
        // The client format is interleaved, so there is one buffer; silence any other.
        for index in 1..<buffers.count {
            if let data = buffers[index].mData {
                memset(data, 0, Int(buffers[index].mDataByteSize))
            }
        }
        
        bp_atomic_int64_add(context.framesPlayed, Int64(copied / bytesPerFrame))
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
        } else if let error = HALStatus.noAnswerError(status, device: device.name, step: "taking exclusive mode") {
            // Going on in shared mode would only wait again on every next call
            serviceUnresponsive = true
            throw error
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
        Self.deviceLimitationsLock.lock()
        Self.deviceLimitationsStorage[device.uid] = maxSampleRate
        Self.deviceLimitationsLock.unlock()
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
    
    /// Reads the device again and updates `status`: its nominal rate, its bit depth on
    /// the wire, who holds exclusive mode, its volume and its mute state. Call it when
    /// the device reports a change during playback, so the status stays true.
    @discardableResult
    public func refreshStatus() -> PlaybackStatus? {
        refreshStatus(source: nil)
    }
    
    /// Like `refreshStatus()`, with the source format of a new current file when the
    /// file changed.
    @discardableResult
    private func refreshStatus(source: PlaybackStatus.Format?) -> PlaybackStatus? {
        guard let device = device, let previous = status else { return nil }
        
        let sampleRateManager = SampleRateManager()
        let rate = (try? sampleRateManager.getCurrentSampleRate(device: device)) ?? previous.device.sampleRate
        let physical = sampleRateManager.getStreamPhysicalFormat(device.id)
        let wireDepth = physical.flatMap { $0.mBitsPerChannel > 0 ? Int($0.mBitsPerChannel) : nil } ?? previous.device.bitDepth
        
        // Another process can take exclusive mode away; then there is nothing to release
        let holdsExclusive = exclusiveMode && DeviceMonitor.hogModeOwner(device.id) == getpid()
        if exclusiveMode && !holdsExclusive {
            Log.renderer.warning("Exclusive mode was lost on \(device.name)")
            exclusiveMode = false
        }
        
        let refreshed = PlaybackStatus.evaluate(
            source: source ?? previous.source,
            stream: previous.stream,
            device: .init(sampleRate: rate, bitDepth: wireDepth),
            isExclusive: holdsExclusive,
            isBuiltInOutput: device.isBuiltIn,
            deviceVolume: DeviceVolume.scalar(of: device.id, channels: fileFormat.mChannelsPerFrame),
            isMuted: DeviceVolume.isMuted(device.id)
        )
        if refreshed.summary != previous.summary || refreshed.notes != previous.notes {
            Log.renderer.info("Playback status changed: \(refreshed.summary)")
        }
        status = refreshed
        return refreshed
    }
    
    // MARK: - Gapless
    
    /// Queues a file to play right after the current one, with no gap, replacing any
    /// file queued before.
    ///
    /// The file is queued only when it reads into the same samples as the current one
    /// (`ClientFormat.canFollow`): the output then needs no change, and the file is read
    /// in the format the output is already playing. Otherwise nothing is queued and it
    /// returns false: the caller starts the file once the current one has ended, after
    /// reconfiguring the output.
    ///
    /// When the current file has already been decoded to its end, a file queued before
    /// is already in the buffer: replacing it decodes again from the current position,
    /// which is heard like a seek.
    @discardableResult
    public func queueNext(url: URL, metadata: AudioMetadata? = nil) throws -> Bool {
        guard let current = current, decoder != nil else {
            throw BitPerfectError.operationFailed("No file is playing")
        }
        
        let file = try OpenAudioFile(url: url)
        guard ClientFormat.canFollow(
            file.dataFormat,
            nextMetadataBitDepth: metadata?.bitDepth,
            current: current.dataFormat,
            currentMetadataBitDepth: self.metadata?.bitDepth
        ) else {
            Log.renderer.info("\(url.lastPathComponent) (\(file.formatDescription)) cannot follow \(current.url.lastPathComponent) (\(current.formatDescription)) without reconfiguring the output")
            return false
        }
        
        // Read it in exactly the format the output is playing
        try file.setClientFormat(fileFormat)
        if !RatePolicy.ratesMatch(fileFormat.mSampleRate, file.dataFormat.mSampleRate) {
            applyMaximumConverterQuality(to: file.ref)
        }
        
        replaceNext(with: file, metadata: metadata)
        Log.renderer.info("Queued to follow without a gap: \(url.lastPathComponent)")
        return true
    }
    
    /// Drops the file queued to follow the current one, if any.
    public func clearNext() {
        guard next != nil else { return }
        replaceNext(with: nil, metadata: nil)
        Log.renderer.info("Cleared the queued file")
    }
    
    private func replaceNext(with file: OpenAudioFile?, metadata: AudioMetadata?) {
        guard let decoder = decoder else { return }
        let wasDecoding = decoder.isRunning
        // Stopped first: the decoder only moves on to a queued file while it runs
        decoder.stop()
        
        if decoder.hasJoinedQueuedFile {
            // The buffer already holds the start of the file queued before: decode again
            // from the current position, with the new file queued. The seek restarts the
            // decoder if the output is running; otherwise the next start does.
            let position = currentPosition
            next = file
            nextMetadata = metadata
            do {
                try seek(to: position)
            } catch {
                Log.renderer.error("Could not refill the buffer after changing the queued file: \(error.localizedDescription)")
            }
            return
        }
        
        decoder.queue(file?.ref)
        // Replaced after the decoder let go of it, so closing the old file is safe
        next = file
        nextMetadata = metadata
        if wasDecoding {
            decoder.start()
        }
    }
    
    /// Makes the queued file the current one once it is heard (the output has taken its
    /// first frame), and returns true then. Call it regularly while playing; the render
    /// thread cannot call out.
    @discardableResult
    public func advanceIfNextStarted() -> Bool {
        guard let decoder = decoder, let following = next else { return false }
        let join = decoder.joinFrame.value
        guard join >= 0, framesPlayed.value >= join else { return false }
        
        // The decoder has moved on, so the finished file is no longer read and closes here
        current = following
        metadata = nextMetadata
        next = nil
        nextMetadata = nil
        trackStartFrame = join
        decoder.joinFrame.value = -1
        
        refreshStatus(source: .init(
            sampleRate: following.dataFormat.mSampleRate,
            bitDepth: PlaybackStatus.sourceBitDepth(of: following.dataFormat)
        ))
        Log.renderer.info("Now playing, with no gap: \(following.url.lastPathComponent) (\(status?.summary ?? "status unknown"))")
        return true
    }
    
    /// Stops playback and releases the output unit, the file and exclusive mode now,
    /// rather than when the renderer is deallocated.
    public func close() {
        cleanup()
    }
    
    public func start() throws {
        guard let audioUnit = audioUnit else {
            throw BitPerfectError.operationFailed("AudioUnit not initialized")
        }
        
        // Have audio ready before the first callback, then keep decoding ahead
        if let decoder = decoder, !decoder.isRunning {
            decoder.prefill(frames: Int(fileFormat.mSampleRate * AudioConstants.prefillSeconds))
            decoder.start()
        }
        
        let status = AudioOutputUnitStart(audioUnit)
        if let error = HALStatus.noAnswerError(status, device: device?.name ?? "Output", step: "starting the output") {
            serviceUnresponsive = true
            throw error
        }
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
        let dropouts = underruns.value
        if dropouts > 0 {
            Log.renderer.warning("AudioUnit playback stopped after \(dropouts) buffer underrun(s)")
        } else {
            Log.renderer.info("AudioUnit playback stopped")
        }
    }
    
    /// Takes the device in exclusive mode now, before anything changes its rate or
    /// format, so no other app's audio runs on it while it changes. `initialize` on the
    /// same device keeps it, and `close()` releases it.
    ///
    /// - Throws: `BitPerfectError.deviceNotResponding` when the audio service does not
    ///   answer. When the device refuses, playback goes on in shared mode and the status
    ///   says so.
    public func takeExclusiveMode(of device: AudioDevice) throws {
        if exclusiveMode, self.device?.id == device.id {
            return
        }
        disableExclusiveMode()
        self.device = device
        try enableExclusiveMode()
    }
    
    /// The audio service stopped answering a call made outside the renderer: releasing
    /// the output must not call it again.
    func audioServiceStoppedAnswering() {
        serviceUnresponsive = true
    }
    
    /// Releases everything `initialize` set up, and exclusive mode unless asked to keep
    /// it. Safe to call more than once.
    private func cleanup(keepingExclusiveMode: Bool = false) {
        if serviceUnresponsive {
            abandonOutput()
        }
        stop()
        
        // Dispose the output unit first, so the render callback can no longer run
        if let audioUnit = audioUnit {
            AudioUnitUninitialize(audioUnit)
            AudioComponentInstanceDispose(audioUnit)
            self.audioUnit = nil
        }
        
        decoder?.stop()
        decoder = nil
        if let context = renderContext {
            context.deinitialize(count: 1)
            context.deallocate()
            renderContext = nil
        }
        ring = nil
        
        if !keepingExclusiveMode {
            disableExclusiveMode()
        }
        
        // Closed last: the decoder that read them is gone
        next = nil
        nextMetadata = nil
        current = nil
        trackStartFrame = 0
    }
    
    /// Lets go of the output unit and exclusive mode without calling the audio service,
    /// which no longer answers. The render callback's memory is kept (leaked), since a
    /// stuck output unit may still call it.
    private func abandonOutput() {
        if audioUnit != nil {
            Log.renderer.warning("The audio service does not answer: the output is let go without releasing it")
        }
        audioUnit = nil
        isRunning = false
        exclusiveMode = false
        renderContext = nil
        if let ring = ring {
            Self.abandonedRings.append(ring)
        }
        ring = nil
    }
    
    /// Ring buffers of outputs let go while the audio service was stuck: kept alive,
    /// since their render callback may still run.
    private static var abandonedRings: [RingBuffer] = []
    
    /// Seeks to a position in the current file. A file queued to follow it stays queued.
    public func seek(to time: TimeInterval) throws {
        guard let current = current else {
            throw BitPerfectError.operationFailed("Audio file not open")
        }
        
        // Convert time to frame position
        let targetFrame = Int64(time * fileFormat.mSampleRate)
        
        // Clamp to valid range
        let clampedFrame = max(0, min(targetFrame, current.clientFrames))
        
        // ExtAudioFileSeek takes a position in the file's own frames, while the position
        // and the length count client (playback) frames, which differ when resampling.
        let sourceSampleRate = current.dataFormat.mSampleRate
        let fileFrame: Int64
        if sourceSampleRate > 0, !RatePolicy.ratesMatch(sourceSampleRate, fileFormat.mSampleRate) {
            fileFrame = Int64((Double(clampedFrame) * sourceSampleRate / fileFormat.mSampleRate).rounded())
        } else {
            fileFrame = clampedFrame
        }
        
        // Pause output and decoding, move the file, drop what was decoded ahead, then
        // resume. Seeking is a user action, so the short gap is expected.
        let wasRunning = isRunning
        stop()
        decoder?.stop()
        
        do {
            try current.seek(toFileFrame: fileFrame)
        } catch {
            // The file did not move: keep playing from where it was
            if wasRunning { try? start() }
            throw error
        }
        
        // The decoder may already have read into the queued file: rewind it too
        if let next = next {
            do {
                try next.seek(toFileFrame: 0)
            } catch {
                Log.renderer.warning("Could not rewind the queued file, dropping it: \(error.localizedDescription)")
                self.next = nil
                nextMetadata = nil
            }
        }
        
        ring?.reset()
        decoder?.reposition(file: current.ref, streamFrame: clampedFrame, next: next?.ref)
        trackStartFrame = 0
        framesPlayed.value = clampedFrame
        
        if wasRunning {
            try start()
        }
        
        Log.renderer.debug("Seeked to \(time)s (frame \(clampedFrame))")
    }
}
