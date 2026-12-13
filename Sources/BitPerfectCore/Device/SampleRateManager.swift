import Foundation
import CoreAudio
import AVFoundation

/// Manages sample rate configuration for audio devices.
public final class SampleRateManager {
    
    public init() {}
    
    /// Detects the sample rate from an audio file URL.
    public func detectSourceRate(from url: URL) throws -> Double {
        guard let audioFile = try? AVAudioFile(forReading: url) else {
            throw BitPerfectError.operationFailed("Could not open audio file")
        }
        
        return audioFile.fileFormat.sampleRate
    }
    
    /// Matches the device format to the source format (sample rate + bit depth).
    /// This is the proper way to configure a device for bit-perfect playback.
    public func matchDeviceRate(device: AudioDevice, to sampleRate: Double) throws {
        Log.sampleRate.info("Setting device sample rate to \(sampleRate)Hz")
        Log.sampleRate.debug("Device supported rates: \(device.supportedSampleRates)")
        
        guard device.supports(sampleRate: sampleRate) else {
            Log.sampleRate.error("Sample rate \(sampleRate)Hz not supported by device")
            throw BitPerfectError.unsupportedSampleRate(
                requested: sampleRate,
                supported: device.supportedSampleRates
            )
        }
        
        // Note: This only sets sample rate, not complete format
        // For bit-perfect playback, use setDevicePhysicalFormat instead
        try setDeviceSampleRate(device.id, sampleRate: sampleRate, deviceName: device.name)
        Log.sampleRate.info("Device sample rate set to \(sampleRate)Hz")
    }
    
    /// Validates that a device supports the specified sample rate.
    public func validateCompatibility(device: AudioDevice, sampleRate: Double) -> Bool {
        device.supports(sampleRate: sampleRate)
    }
    
    /// Finds the rate to play a file at on a device, following `RatePolicy`:
    /// the native rate if supported, otherwise a same-family rate below it, otherwise
    /// the highest rate below it, and only as a last resort the lowest supported rate.
    public func findNearestSupportedRate(device: AudioDevice, requestedRate: Double) -> Double? {
        RatePolicy.targetRate(fileRate: requestedRate, supportedRates: device.supportedSampleRates)
    }
    
    /// Matches the device sample rate to the source, with automatic downsampling if needed.
    /// Returns the actual sample rate that will be used (may differ from requested if downsampled).
    public func matchDeviceRateWithDownsampling(device: AudioDevice, requestedRate: Double) throws -> Double {
        // Check if the requested rate is supported
        if device.supports(sampleRate: requestedRate) {
            try setDeviceSampleRate(device.id, sampleRate: requestedRate, deviceName: device.name)
            return requestedRate
        }
        
        // Find nearest supported rate
        guard let targetRate = findNearestSupportedRate(device: device, requestedRate: requestedRate) else {
            throw BitPerfectError.unsupportedSampleRate(
                requested: requestedRate,
                supported: device.supportedSampleRates
            )
        }
        
        Log.sampleRate.info("Sample rate \(requestedRate)Hz not supported, downsampling to \(targetRate)Hz")
        try setDeviceSampleRate(device.id, sampleRate: targetRate, deviceName: device.name)
        return targetRate
    }
    
    /// Gets the current sample rate of a device.
    public func getCurrentSampleRate(device: AudioDevice) throws -> Double {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        
        var sampleRate: Double = 0
        var dataSize = UInt32(MemoryLayout<Double>.size)
        
        let status = AudioObjectGetPropertyData(
            device.id,
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &sampleRate
        )
        
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to get current sample rate: \(status)")
        }
        
        return sampleRate
    }
    
    /// Gets the available sample rates for a device.
    public func getAvailableSampleRates(device: AudioDevice) throws -> [Double] {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        
        var dataSize: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(
            device.id,
            &propertyAddress,
            0,
            nil,
            &dataSize
        )
        
        guard status == noErr else {
            return device.supportedSampleRates
        }
        
        let rangeCount = Int(dataSize) / MemoryLayout<AudioValueRange>.size
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: rangeCount)
        
        status = AudioObjectGetPropertyData(
            device.id,
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &ranges
        )
        
        guard status == noErr else {
            return device.supportedSampleRates
        }
        
        var sampleRates = Set<Double>()
        for range in ranges {
            if range.mMinimum == range.mMaximum {
                sampleRates.insert(range.mMinimum)
            } else {
                let commonRates = AudioConstants.commonSampleRates
                for rate in commonRates {
                    if rate >= range.mMinimum && rate <= range.mMaximum {
                        sampleRates.insert(rate)
                    }
                }
            }
        }
        
        return Array(sampleRates).sorted()
    }
    
    // MARK: - Private Methods
    
    /// - Throws: `BitPerfectError.deviceNotResponding` when the audio service does not
    ///   answer; `deviceName` names the device in it.
    public func setDeviceSampleRate(_ deviceID: AudioDeviceID, sampleRate: Double, deviceName: String? = nil) throws {
        // Every change makes a USB DAC drop out for a moment: none when nothing changes
        if let current = nominalSampleRate(of: deviceID), RatePolicy.ratesMatch(current, sampleRate) {
            Log.sampleRate.debug("Device already at \(sampleRate)Hz, left unchanged")
            return
        }
        
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        
        var rate = sampleRate
        let status = AudioObjectSetPropertyData(
            deviceID,
            &propertyAddress,
            0,
            nil,
            UInt32(MemoryLayout<Double>.size),
            &rate
        )
        
        if let error = HALStatus.noAnswerError(status, device: deviceName ?? "Output \(deviceID)", step: "setting the sample rate") {
            throw error
        }
        guard status == noErr else {
            Log.sampleRate.error("Failed to set device sample rate to \(sampleRate)Hz: OSStatus \(status)")
            throw BitPerfectError.operationFailed("Failed to set device sample rate: \(status)")
        }
        
        // Wait until the device reports the new rate, rather than a fixed delay
        let reported = PropertyWait.until(deviceID, propertyAddress) {
            guard let current = self.nominalSampleRate(of: deviceID) else { return false }
            return RatePolicy.ratesMatch(current, sampleRate)
        }
        if !reported {
            Log.sampleRate.warning("The device did not report \(sampleRate)Hz within \(AudioConstants.deviceConfigTimeout)s")
        }
        settle(deviceID)
    }
    
    /// The device's nominal sample rate, if it can be read.
    private func nominalSampleRate(of deviceID: AudioDeviceID) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        var rate: Double = 0
        var size = UInt32(MemoryLayout<Double>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate) == noErr else {
            return nil
        }
        return rate
    }
    
    /// Reads back the actual physical format the device is using
    /// This helps detect when a device silently rejects a format
    public func getDevicePhysicalFormat(_ deviceID: AudioDeviceID) -> AudioStreamBasicDescription? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: AudioConstants.propertyElementMain
        )
        
        var actualFormat = AudioStreamBasicDescription()
        var propertySize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        
        let status = AudioObjectGetPropertyData(
            deviceID,
            &propertyAddress,
            0,
            nil,
            &propertySize,
            &actualFormat
        )
        
        guard status == noErr else {
            Log.sampleRate.warning("Failed to get device physical format: \(status)")
            return nil
        }
        
        return actualFormat
    }
    
    /// Sets the complete physical format of the device (sample rate + bit depth + channels)
    /// This is the proper way to configure a device for bit-perfect playback
    /// Returns the actual format the device accepted (may differ from requested)
    ///
    /// - Throws: `BitPerfectError.deviceNotResponding` when the audio service does not
    ///   answer; `deviceName` names the device in it.
    public func setDevicePhysicalFormat(_ deviceID: AudioDeviceID, format: AudioStreamBasicDescription, deviceName: String? = nil) throws -> AudioStreamBasicDescription {
        // Every change makes a USB DAC drop out for a moment: none when the device is
        // already in the format it gave for this request before (it may answer a
        // 24-bit request with 32 bits, for example)
        if let current = getDevicePhysicalFormat(deviceID),
           Self.sameFormat(current, format) || Self.sameFormat(current, Self.answer(of: deviceID, to: format)) {
            Log.sampleRate.info("Device format already \(current.mSampleRate)Hz, \(current.mBitsPerChannel)-bit, \(current.mChannelsPerFrame)ch, left unchanged")
            return current
        }
        
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: AudioConstants.propertyElementMain
        )
        
        var deviceFormat = format
        let status = AudioObjectSetPropertyData(
            deviceID,
            &propertyAddress,
            0,
            nil,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &deviceFormat
        )
        
        if let error = HALStatus.noAnswerError(status, device: deviceName ?? "Output \(deviceID)", step: "setting the stream format") {
            throw error
        }
        guard status == noErr else {
            Log.sampleRate.error("Failed to set device physical format: \(status)")
            Log.sampleRate.error("Requested: \(format.mSampleRate)Hz, \(format.mBitsPerChannel)-bit, \(format.mChannelsPerFrame)ch")
            throw BitPerfectError.operationFailed("Failed to set device physical format: \(status)")
        }
        
        // Wait until the device reports the requested rate, rather than a fixed delay
        PropertyWait.until(deviceID, propertyAddress) {
            guard let current = self.getDevicePhysicalFormat(deviceID) else { return false }
            return RatePolicy.ratesMatch(current.mSampleRate, format.mSampleRate)
        }
        settle(deviceID)
        
        // CRITICAL: Read back the actual format to verify device accepted it
        if let actualFormat = getDevicePhysicalFormat(deviceID) {
            Log.sampleRate.info("Device physical format set")
            Log.sampleRate.debug("Requested: \(format.mSampleRate)Hz, \(format.mBitsPerChannel)-bit, \(format.mChannelsPerFrame)ch")
            Log.sampleRate.debug("Actual:    \(actualFormat.mSampleRate)Hz, \(actualFormat.mBitsPerChannel)-bit, \(actualFormat.mChannelsPerFrame)ch")
            
            // Warn if device changed the format
            if actualFormat.mSampleRate != format.mSampleRate {
                Log.sampleRate.warning("Device changed sample rate from \(format.mSampleRate)Hz to \(actualFormat.mSampleRate)Hz")
                Log.sampleRate.warning("This device may not support the requested sample rate")
            }
            if actualFormat.mBitsPerChannel != format.mBitsPerChannel {
                Log.sampleRate.warning("Device changed bit depth from \(format.mBitsPerChannel)-bit to \(actualFormat.mBitsPerChannel)-bit")
            }
            
            Self.remember(actualFormat, of: deviceID, answering: format)
            return actualFormat
        } else {
            Log.sampleRate.info("Device physical format set: \(format.mSampleRate)Hz, \(format.mBitsPerChannel)-bit, \(format.mChannelsPerFrame)ch")
            return format
        }
    }

    /// Waits for the device to stop reporting changes after one was made.
    private func settle(_ deviceID: AudioDeviceID) {
        let started = DispatchTime.now()
        let quiet = PropertyWait.untilQuiet(deviceID)
        let waited = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1e9
        if quiet {
            Log.sampleRate.debug("Device settled after \(String(format: "%.2f", waited))s")
        } else {
            Log.sampleRate.warning("Device still reporting changes after \(String(format: "%.2f", waited))s, going on")
        }
    }
    
    // MARK: - Formats the devices gave

    private static let answersLock = NSLock()
    /// The format each device took when asked for a format, by device and request.
    private static var answers: [String: AudioStreamBasicDescription] = [:]
    
    private static func key(_ deviceID: AudioDeviceID, _ format: AudioStreamBasicDescription) -> String {
        "\(deviceID) \(format.mSampleRate) \(format.mFormatID) \(format.mFormatFlags) \(format.mBitsPerChannel) \(format.mChannelsPerFrame)"
    }
    
    private static func remember(_ answer: AudioStreamBasicDescription, of deviceID: AudioDeviceID, answering request: AudioStreamBasicDescription) {
        answersLock.lock()
        answers[key(deviceID, request)] = answer
        answersLock.unlock()
    }
    
    private static func answer(of deviceID: AudioDeviceID, to request: AudioStreamBasicDescription) -> AudioStreamBasicDescription? {
        answersLock.lock()
        defer { answersLock.unlock() }
        return answers[key(deviceID, request)]
    }
    
    /// Whether two formats describe the same samples: rate, encoding, depth, channels.
    static func sameFormat(_ a: AudioStreamBasicDescription, _ b: AudioStreamBasicDescription?) -> Bool {
        guard let b = b else { return false }
        return RatePolicy.ratesMatch(a.mSampleRate, b.mSampleRate)
            && a.mFormatID == b.mFormatID
            && a.mFormatFlags == b.mFormatFlags
            && a.mBitsPerChannel == b.mBitsPerChannel
            && a.mChannelsPerFrame == b.mChannelsPerFrame
            && a.mBytesPerFrame == b.mBytesPerFrame
    }

    // MARK: - Physical Stream Format

    /// Sets the physical format of the device's first output stream: the bit depth and
    /// rate the samples have on the wire. Best effort: returns the physical format read
    /// back from the stream (which may differ from the request), or nil when the device
    /// does not expose it.
    @discardableResult
    public func setStreamPhysicalFormat(
        _ deviceID: AudioDeviceID,
        sampleRate: Double,
        bitDepth: UInt32,
        channels: UInt32
    ) -> AudioStreamBasicDescription? {
        guard let streamID = firstOutputStream(of: deviceID) else {
            Log.sampleRate.warning("No output stream found, physical format left unchanged")
            return nil
        }

        let available = availablePhysicalFormats(of: streamID)
        let current = streamPhysicalFormat(streamID)
        if let chosen = PhysicalFormat.choose(from: available, sampleRate: sampleRate, bitDepth: bitDepth, channels: channels),
           let current = current, Self.sameFormat(current, chosen) {
            // Every change makes a USB DAC drop out for a moment: none when nothing changes
            Log.sampleRate.info("Physical format already \(current.mSampleRate)Hz, \(current.mBitsPerChannel)-bit, left unchanged")
        } else if var format = PhysicalFormat.choose(from: available, sampleRate: sampleRate, bitDepth: bitDepth, channels: channels) {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioStreamPropertyPhysicalFormat,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: AudioConstants.propertyElementMain
            )
            let status = AudioObjectSetPropertyData(
                streamID,
                &address,
                0,
                nil,
                UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
                &format
            )
            if status == noErr {
                let requested = format
                PropertyWait.until(streamID, address) {
                    guard let current = self.streamPhysicalFormat(streamID) else { return false }
                    return RatePolicy.ratesMatch(current.mSampleRate, requested.mSampleRate)
                        && current.mBitsPerChannel == requested.mBitsPerChannel
                }
                settle(deviceID)
                Log.sampleRate.info("Requested physical format: \(format.mSampleRate)Hz, \(format.mBitsPerChannel)-bit")
            } else {
                Log.sampleRate.warning("Could not set the physical format: \(status)")
            }
        } else {
            Log.sampleRate.warning("No physical format runs at \(sampleRate)Hz, physical format left unchanged")
        }

        let actual = streamPhysicalFormat(streamID)
        if let actual = actual {
            Log.sampleRate.info("Physical format on the wire: \(actual.mSampleRate)Hz, \(actual.mBitsPerChannel)-bit")
        }
        return actual
    }

    /// The physical format of the device's first output stream, if it can be read.
    public func getStreamPhysicalFormat(_ deviceID: AudioDeviceID) -> AudioStreamBasicDescription? {
        firstOutputStream(of: deviceID).flatMap(streamPhysicalFormat)
    }

    private func firstOutputStream(of deviceID: AudioDeviceID) -> AudioStreamID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: AudioConstants.propertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr, dataSize > 0 else {
            return nil
        }
        var streams = [AudioStreamID](repeating: 0, count: Int(dataSize) / MemoryLayout<AudioStreamID>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &streams) == noErr else {
            return nil
        }
        return streams.first
    }

    private func availablePhysicalFormats(of streamID: AudioStreamID) -> [AudioStreamRangedDescription] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyAvailablePhysicalFormats,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(streamID, &address, 0, nil, &dataSize) == noErr, dataSize > 0 else {
            return []
        }
        var formats = [AudioStreamRangedDescription](
            repeating: AudioStreamRangedDescription(),
            count: Int(dataSize) / MemoryLayout<AudioStreamRangedDescription>.size
        )
        guard AudioObjectGetPropertyData(streamID, &address, 0, nil, &dataSize, &formats) == noErr else {
            return []
        }
        return formats
    }

    private func streamPhysicalFormat(_ streamID: AudioStreamID) -> AudioStreamBasicDescription? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyPhysicalFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(streamID, &address, 0, nil, &size, &format) == noErr else {
            return nil
        }
        return format
    }
}
