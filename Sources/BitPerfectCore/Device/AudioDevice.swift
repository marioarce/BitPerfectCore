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
        supportedSampleRates.contains(sampleRate)
    }
    
    /// Returns true if the device supports the specified bit depth.
    public func supports(bitDepth: Int) -> Bool {
        supportedBitDepths.contains(bitDepth)
    }
    
    /// Returns true if the device can be used for bit-perfect playback.
    public var isBitPerfectCapable: Bool {
        isOutput && !supportedSampleRates.isEmpty && !supportedBitDepths.isEmpty
    }
    
    /// Detects if this is an optical digital output (Toslink/SPDIF).
    /// Optical outputs are bit-perfect capable even when part of "Built-in Output".
    public var isOpticalOutput: Bool {
        // Check data source for optical/digital indicators
        if let dataSource = getDataSource() {
            let sourceLower = dataSource.lowercased()
            if sourceLower.contains("optical") || sourceLower.contains("digital") {
                print("🔍 Detected optical output via data source: \(dataSource)")
                return true
            }
        }
        
        return false
    }
    
    /// Detects if this is a built-in Mac device (speakers/headphone jack).
    /// Built-in devices typically operate in 32-bit float and cannot achieve true bit-perfect playback.
    /// Note: Optical output is NOT considered built-in for audio purposes.
    public var isBuiltIn: Bool {
        // If it's optical output, it's NOT built-in for our purposes
        if isOpticalOutput {
            return false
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
    private func getDataSource() -> String? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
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
        var translation = AudioValueTranslation(
            mInputData: &sourceID,
            mInputDataSize: UInt32(MemoryLayout<UInt32>.size),
            mOutputData: &nameRef,
            mOutputDataSize: UInt32(MemoryLayout<CFString>.size)
        )
        
        dataSize = UInt32(MemoryLayout<AudioValueTranslation>.size)
        
        let nameStatus = AudioObjectGetPropertyData(
            id,
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &translation
        )
        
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
            mElement: kAudioObjectPropertyElementMain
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
