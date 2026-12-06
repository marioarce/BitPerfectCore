import Foundation
import CoreAudio

/// Represents an audio device on the system.
public struct AudioDevice: Identifiable, Equatable, Hashable {
    public let id: AudioDeviceID
    public let name: String
    public let manufacturer: String
    public let uid: String
    public let supportedSampleRates: [Double]
    public let supportedBitDepths: [Int]
    public let channels: Int
    public let isDefault: Bool
    public let isInput: Bool
    public let isOutput: Bool
    
    public init(
        id: AudioDeviceID,
        name: String,
        manufacturer: String,
        uid: String,
        supportedSampleRates: [Double],
        supportedBitDepths: [Int],
        channels: Int,
        isDefault: Bool,
        isInput: Bool,
        isOutput: Bool
    ) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.uid = uid
        self.supportedSampleRates = supportedSampleRates
        self.supportedBitDepths = supportedBitDepths
        self.channels = channels
        self.isDefault = isDefault
        self.isInput = isInput
        self.isOutput = isOutput
    }
    
    /// Returns true if the device supports the specified sample rate.
    public func supports(sampleRate: Double) -> Bool {
        supportedSampleRates.contains { abs($0 - sampleRate) < AudioConstants.sampleRateComparisonTolerance }
    }
    
    /// Returns true if the device supports the specified bit depth.
    public func supports(bitDepth: Int) -> Bool {
        supportedBitDepths.contains(bitDepth)
    }
    
    /// Returns true if the device can be used for bit-perfect playback.
    ///
    /// Built-in speakers and headphone outputs apply processing, and virtual or
    /// aggregate devices (for example conferencing drivers) pass audio through other
    /// software, so none of them can deliver the file's samples unchanged.
    public var isBitPerfectCapable: Bool {
        isOutput && !supportedSampleRates.isEmpty && !supportedBitDepths.isEmpty && !isBuiltIn && !isVirtual
    }
    
    /// True for virtual and aggregate devices, which route audio through software.
    public var isVirtual: Bool {
        guard let transport = transportType else { return false }
        return transport == kAudioDeviceTransportTypeVirtual
            || transport == kAudioDeviceTransportTypeAggregate
            || transport == kAudioDeviceTransportTypeAutoAggregate
    }
    
    /// Detects if this is a built-in Mac device (speakers/headphone jack).
    /// Built-in devices typically operate in 32-bit float and cannot achieve true bit-perfect playback.
    /// Note: Digital/optical outputs are NOT considered built-in even if part of "Built-in Output".
    public var isBuiltIn: Bool {
        // Check data source - if it's digital/optical, it's NOT built-in for audio purposes
        if let dataSource = getDataSource() {
            let sourceLower = dataSource.lowercased()
            if sourceLower.contains("optical") || sourceLower.contains("digital") {
                return false
            }
        }
        
        // Built-in devices have specific UIDs containing "BuiltIn"
        if uid.contains("BuiltIn") {
            return true
        }
        
        // Also check for Apple Inc. manufacturer with built-in device names
        if manufacturer == "Apple Inc." {
            let builtInNames = ["Built-in", "MacBook", "Internal"]
            return builtInNames.contains { name.contains($0) }
        }
        
        return false
    }
    
    /// Gets the device's current data source (e.g., "Optical", "Internal Speakers").
    public func getDataSource() -> String? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: AudioConstants.propertyElementMain
        )
        
        var dataSource: UInt32 = 0
        var dataSize = UInt32(MemoryLayout<UInt32>.size)
        
        let status = AudioObjectGetPropertyData(
            id,
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &dataSource
        )
        
        guard status == noErr else {
            return nil
        }
        
        // Try to get the data source name
        propertyAddress.mSelector = kAudioDevicePropertyDataSourceNameForIDCFString
        
        var sourceID = dataSource
        var nameRef: Unmanaged<CFString>?
        
        let nameStatus: OSStatus = withUnsafeMutablePointer(to: &sourceID) { sourcePtr in
            withUnsafeMutablePointer(to: &nameRef) { namePtr in
                var translation = AudioValueTranslation(
                    mInputData: sourcePtr,
                    mInputDataSize: UInt32(MemoryLayout<UInt32>.size),
                    mOutputData: namePtr,
                    mOutputDataSize: UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
                )
                
                dataSize = UInt32(MemoryLayout<AudioValueTranslation>.size)
                
                return AudioObjectGetPropertyData(
                    id,
                    &propertyAddress,
                    0,
                    nil,
                    &dataSize,
                    &translation
                )
            }
        }
        
        if nameStatus == noErr, let cfString = nameRef?.takeUnretainedValue() {
            return cfString as String
        }
        return nil
    }
    
    /// Gets the device's current physical stream format.
    public func getCurrentStreamFormat() throws -> AudioStreamBasicDescription {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: AudioConstants.propertyElementMain
        )
        
        var streamFormat = AudioStreamBasicDescription()
        var dataSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        
        let status = AudioObjectGetPropertyData(
            id,
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &streamFormat
        )
        
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to get stream format: \(status)")
        }
        
        return streamFormat
    }
}

extension AudioDevice: CustomStringConvertible {
    public var description: String {
        """
        AudioDevice(
            name: "\(name)",
            manufacturer: "\(manufacturer)",
            channels: \(channels),
            sampleRates: \(supportedSampleRates.map { "\($0)Hz" }.joined(separator: ", ")),
            bitDepths: \(supportedBitDepths.map { "\($0)-bit" }.joined(separator: ", ")),
            default: \(isDefault)
        )
        """
    }
}

/// Audio device capabilities.
public struct AudioDeviceCapabilities {
    public let minSampleRate: Double
    public let maxSampleRate: Double
    public let minBitDepth: Int
    public let maxBitDepth: Int
    public let supportsExclusiveMode: Bool
    public let bufferSizeRange: ClosedRange<UInt32>
    
    public init(
        minSampleRate: Double,
        maxSampleRate: Double,
        minBitDepth: Int,
        maxBitDepth: Int,
        supportsExclusiveMode: Bool,
        bufferSizeRange: ClosedRange<UInt32>
    ) {
        self.minSampleRate = minSampleRate
        self.maxSampleRate = maxSampleRate
        self.minBitDepth = minBitDepth
        self.maxBitDepth = maxBitDepth
        self.supportsExclusiveMode = supportsExclusiveMode
        self.bufferSizeRange = bufferSizeRange
    }
}

// MARK: - Device Profile Extensions

extension AudioDevice {
    /// Get the device's model UID (kAudioDevicePropertyModelUID)
    /// More useful for USB DACs - returns actual model identifier
    /// For S/PDIF, often returns generic "AppleDigitalOut"
    public var modelUID: String? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyModelUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        
        var cfString: CFString?
        var propertySize = UInt32(MemoryLayout<CFString?>.size)
        
        let status = withUnsafeMutablePointer(to: &cfString) { ptr in
            AudioObjectGetPropertyData(
                id,
                &propertyAddress,
                0,
                nil,
                &propertySize,
                ptr
            )
        }
        
        guard status == noErr, let string = cfString else {
            return nil
        }
        
        return string as String
    }
    
    /// Get the device's transport type
    public var transportType: UInt32? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        
        var transport: UInt32 = 0
        var propertySize = UInt32(MemoryLayout<UInt32>.size)
        
        let status = AudioObjectGetPropertyData(
            id,
            &propertyAddress,
            0,
            nil,
            &propertySize,
            &transport
        )
        
        guard status == noErr else {
            return nil
        }
        
        return transport
    }
    
    /// Detect the output type of this device
    public var outputType: DeviceProfile.OutputType {
        // 1. Check data source string (most reliable for built-in devices)
        if let dataSource = getDataSource()?.lowercased() {
            if dataSource.contains("optical") || dataSource.contains("digital") {
                return .spdifOptical
            }
            if dataSource.contains("headphone") {
                return .builtInHeadphones
            }
            if dataSource.contains("speaker") || dataSource.contains("internal") {
                return .builtInSpeakers
            }
        }
        
        // 2. Check transport type
        if let transport = transportType {
            if transport == kAudioDeviceTransportTypeUSB {
                return .usbDAC
            }
            if transport == kAudioDeviceTransportTypeDisplayPort ||
               transport == kAudioDeviceTransportTypeHDMI {
                return .hdmi
            }
            if transport == kAudioDeviceTransportTypeAirPlay {
                return .airPlay
            }
        }
        
        // 3. Check name patterns
        let nameLower = name.lowercased()
        if nameLower.contains("airplay") {
            return .airPlay
        }
        if nameLower.contains("hdmi") {
            return .hdmi
        }
        
        return .unknown
    }
    
    /// Whether this device is S/PDIF (Optical or Coaxial)
    public var isSPDIF: Bool {
        let type = outputType
        return type == .spdifOptical || type == .spdifCoaxial
    }
}
