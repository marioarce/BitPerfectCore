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
