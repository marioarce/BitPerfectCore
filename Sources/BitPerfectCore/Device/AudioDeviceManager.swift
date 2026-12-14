import Foundation
import CoreAudio
import Combine

/// Manages audio devices on the system.
public final class AudioDeviceManager {
    
    private let deviceChangeSubject = PassthroughSubject<AudioDeviceChange, Never>()
    
    public init() {}
    
    /// Publisher that emits device change events.
    public var deviceChangePublisher: AnyPublisher<AudioDeviceChange, Never> {
        deviceChangeSubject.eraseToAnyPublisher()
    }
    
    /// Enumerates all available audio devices.
    public func enumerateDevices() throws -> [AudioDevice] {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        
        var dataSize: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize
        )
        
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to get device list size: \(status)")
        }
        
        let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: deviceCount)
        
        status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &deviceIDs
        )
        
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to get device list: \(status)")
        }
        
        // There may be no default output (no output at all, or another app holds the
        // only one in exclusive mode): the devices are still listed, none as default.
        let defaultOutputID = try? getDefaultOutputDeviceID()
        
        return deviceIDs.compactMap { deviceID in
            try? createAudioDevice(from: deviceID, isDefault: deviceID == defaultOutputID)
        }
    }
    
    /// Returns the default output audio device.
    public func defaultOutputDevice() throws -> AudioDevice {
        let deviceID = try getDefaultOutputDeviceID()
        return try createAudioDevice(from: deviceID, isDefault: true)
    }
    
    /// Returns the default input audio device.
    public func defaultInputDevice() throws -> AudioDevice {
        let deviceID = try getDefaultInputDeviceID()
        return try createAudioDevice(from: deviceID, isDefault: true)
    }
    
    /// Returns a device by its ID.
    public func device(withID id: AudioDeviceID) throws -> AudioDevice {
        // A device can be looked up even while the system has no default output
        let defaultOutputID = try? getDefaultOutputDeviceID()
        return try createAudioDevice(from: id, isDefault: id == defaultOutputID)
    }
    
    /// Returns a device by its UID.
    public func device(withUID uid: String) throws -> AudioDevice? {
        let devices = try enumerateDevices()
        return devices.first { $0.uid == uid }
    }
    
    /// Sets the default output device.
    public func setDefaultOutputDevice(_ device: AudioDevice) throws {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        
        var deviceID = device.id
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &deviceID
        )
        
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to set default output device: \(status)")
        }
    }
    
    // MARK: - Private Methods
    
    private func getDefaultOutputDeviceID() throws -> AudioDeviceID {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        
        var deviceID = AudioDeviceID()
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &deviceID
        )
        
        // noErr can still hand back kAudioObjectUnknown or a device that has gone away
        guard status == noErr, isLiveDevice(deviceID) else {
            throw BitPerfectError.deviceNotFound
        }
        
        return deviceID
    }
    
    private func getDefaultInputDeviceID() throws -> AudioDeviceID {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        
        var deviceID = AudioDeviceID()
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &deviceID
        )
        
        // noErr can still hand back kAudioObjectUnknown or a device that has gone away
        guard status == noErr, isLiveDevice(deviceID) else {
            throw BitPerfectError.deviceNotFound
        }
        
        return deviceID
    }
    
    /// True when the ID names an audio object that exists right now.
    private func isLiveDevice(_ deviceID: AudioDeviceID) -> Bool {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown) else { return false }
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        return AudioObjectHasProperty(deviceID, &propertyAddress)
    }
    
    private func createAudioDevice(from deviceID: AudioDeviceID, isDefault: Bool) throws -> AudioDevice {
        // Some drivers end the name with a space ("CA CXA81 2.0 ")
        let name = try getDeviceName(deviceID).trimmingCharacters(in: .whitespacesAndNewlines)
        let manufacturer = try getDeviceManufacturer(deviceID)
        let uid = try getDeviceUID(deviceID)
        let sampleRates = try getSupportedSampleRates(deviceID)
        let bitDepths = try getSupportedBitDepths(deviceID)
        let channels = try getDeviceChannels(deviceID)
        let isInput = try hasInputStream(deviceID)
        let isOutput = try hasOutputStream(deviceID)
        
        return AudioDevice(
            id: deviceID,
            name: name,
            manufacturer: manufacturer,
            uid: uid,
            supportedSampleRates: sampleRates,
            supportedBitDepths: bitDepths,
            channels: channels,
            isDefault: isDefault,
            isInput: isInput,
            isOutput: isOutput
        )
    }
    
    private func getDeviceName(_ deviceID: AudioDeviceID) throws -> String {
        try getStringProperty(deviceID, selector: kAudioObjectPropertyName)
    }
    
    private func getDeviceManufacturer(_ deviceID: AudioDeviceID) throws -> String {
        try getStringProperty(deviceID, selector: kAudioObjectPropertyManufacturer)
    }
    
    private func getDeviceUID(_ deviceID: AudioDeviceID) throws -> String {
        try getStringProperty(deviceID, selector: kAudioDevicePropertyDeviceUID)
    }
    
    private func getStringProperty(_ deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) throws -> String {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        
        var dataSize: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(
            deviceID,
            &propertyAddress,
            0,
            nil,
            &dataSize
        )
        
        guard status == noErr else {
            return "Unknown"
        }
        
        var name: CFString? = nil
        let nameStatus = withUnsafeMutablePointer(to: &name) { ptr in
            AudioObjectGetPropertyData(
                deviceID,
                &propertyAddress,
                0,
                nil,
                &dataSize,
                ptr
            )
        }
        
        guard nameStatus == noErr, let resolvedName = name else {
            return "Unknown"
        }
        
        return resolvedName as String
    }
    
    private func getSupportedSampleRates(_ deviceID: AudioDeviceID) throws -> [Double] {
        // Try to get available sample rates from device
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        
        var dataSize: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(
            deviceID,
            &propertyAddress,
            0,
            nil,
            &dataSize
        )
        
        // If device doesn't support querying available rates, return common rates
        guard status == noErr, dataSize > 0 else {
            return AudioConstants.fallbackSampleRates
        }
        
        let rangeCount = Int(dataSize) / MemoryLayout<AudioValueRange>.size
        var ranges = [AudioValueRange](repeating: AudioValueRange(mMinimum: 0, mMaximum: 0), count: rangeCount)
        
        status = AudioObjectGetPropertyData(
            deviceID,
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &ranges
        )
        
        guard status == noErr else {
            return AudioConstants.fallbackSampleRates
        }
        
        // Extract discrete sample rates from ranges
        var sampleRates = Set<Double>()
        for range in ranges {
            // If min == max, it's a discrete rate
            if range.mMinimum == range.mMaximum {
                sampleRates.insert(range.mMinimum)
            } else {
                // For ranges, add common rates within the range
                let commonRates = AudioConstants.commonSampleRates
                for rate in commonRates {
                    if rate >= range.mMinimum && rate <= range.mMaximum {
                        sampleRates.insert(rate)
                    }
                }
            }
        }
        
        return sampleRates.sorted()
    }
    
    private func getSupportedBitDepths(_ deviceID: AudioDeviceID) throws -> [Int] {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyAvailablePhysicalFormats,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: AudioConstants.propertyElementMain
        )

        // Get output stream IDs first
        var streamsAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: AudioConstants.propertyElementMain
        )

        var dataSize: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(deviceID, &streamsAddress, 0, nil, &dataSize)
        guard status == noErr, dataSize > 0 else {
            return AudioConstants.fallbackBitDepths
        }

        let streamCount = Int(dataSize) / MemoryLayout<AudioStreamID>.size
        var streamIDs = [AudioStreamID](repeating: 0, count: streamCount)
        status = AudioObjectGetPropertyData(deviceID, &streamsAddress, 0, nil, &dataSize, &streamIDs)
        guard status == noErr else {
            return AudioConstants.fallbackBitDepths
        }

        var bitDepths = Set<Int>()
        for streamID in streamIDs {
            var formatSize: UInt32 = 0
            status = AudioObjectGetPropertyDataSize(streamID, &propertyAddress, 0, nil, &formatSize)
            guard status == noErr, formatSize > 0 else { continue }

            let formatCount = Int(formatSize) / MemoryLayout<AudioStreamRangedDescription>.size
            var formats = [AudioStreamRangedDescription](
                repeating: AudioStreamRangedDescription(),
                count: formatCount
            )
            status = AudioObjectGetPropertyData(streamID, &propertyAddress, 0, nil, &formatSize, &formats)
            guard status == noErr else { continue }

            for fmt in formats {
                let bits = Int(fmt.mFormat.mBitsPerChannel)
                if bits > 0 {
                    bitDepths.insert(bits)
                }
            }
        }

        return bitDepths.isEmpty ? AudioConstants.fallbackBitDepths : bitDepths.sorted()
    }
    
    private func getDeviceChannels(_ deviceID: AudioDeviceID) throws -> Int {
        let channels = streamChannels(deviceID, scope: kAudioDevicePropertyScopeOutput) ?? 0
        return channels > 0 ? channels : 2
    }
    
    /// The number of channels of the device's streams in `scope`, or nil when it cannot
    /// be read. The stream configuration is an `AudioBufferList` with one buffer per
    /// stream, so it is read into a block of the size the device reports.
    private func streamChannels(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: AudioConstants.propertyElementMain
        )
        
        var dataSize: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(deviceID, &propertyAddress, 0, nil, &dataSize)
        guard status == noErr, dataSize >= UInt32(MemoryLayout<AudioBufferList>.size) else {
            return nil
        }
        
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }
        
        status = AudioObjectGetPropertyData(deviceID, &propertyAddress, 0, nil, &dataSize, raw)
        guard status == noErr else {
            return nil
        }
        
        let buffers = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
    
    private func hasInputStream(_ deviceID: AudioDeviceID) throws -> Bool {
        try hasStream(deviceID, scope: kAudioDevicePropertyScopeInput)
    }
    
    private func hasOutputStream(_ deviceID: AudioDeviceID) throws -> Bool {
        try hasStream(deviceID, scope: kAudioDevicePropertyScopeOutput)
    }
    
    /// Whether the device has channels in `scope`. A device without streams there
    /// still reports an empty configuration (a buffer list with no buffers), so the
    /// channels are counted: the built-in microphone is not an output.
    private func hasStream(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) throws -> Bool {
        (streamChannels(deviceID, scope: scope) ?? 0) > 0
    }
}

/// Represents a change in audio device configuration.
public enum AudioDeviceChange {
    case deviceAdded(AudioDevice)
    case deviceRemoved(AudioDeviceID)
    case defaultDeviceChanged(AudioDevice)
    case deviceConfigurationChanged(AudioDevice)
}
