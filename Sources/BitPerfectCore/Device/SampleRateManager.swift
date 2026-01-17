import Foundation
import CoreAudio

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
    
    /// Matches the device sample rate to the source sample rate.
    public func matchDeviceRate(device: AudioDevice, to sampleRate: Double) throws {
        guard device.supports(sampleRate: sampleRate) else {
            throw BitPerfectError.unsupportedSampleRate(
                requested: sampleRate,
                supported: device.supportedSampleRates
            )
        }
        
        try setDeviceSampleRate(device.id, sampleRate: sampleRate)
    }
    
    /// Validates that a device supports the specified sample rate.
    public func validateCompatibility(device: AudioDevice, sampleRate: Double) -> Bool {
        device.supports(sampleRate: sampleRate)
    }
    
    /// Gets the current sample rate of a device.
    public func getCurrentSampleRate(device: AudioDevice) throws -> Double {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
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
            mElement: kAudioObjectPropertyElementMain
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
                let commonRates: [Double] = [44100, 48000, 88200, 96000, 176400, 192000, 352800, 384000]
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
    
    private func setDeviceSampleRate(_ deviceID: AudioDeviceID, sampleRate: Double) throws {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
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
        
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to set sample rate: \(status)")
        }
        
        Thread.sleep(forTimeInterval: 0.1)
        
        let actualRate = try getCurrentSampleRate(device: AudioDevice(
            id: deviceID,
            name: "",
            manufacturer: "",
            uid: "",
            supportedSampleRates: [],
            supportedBitDepths: [],
            channels: 0,
            isDefault: false,
            isInput: false,
            isOutput: false
        ))
        
        guard abs(actualRate - sampleRate) < 0.1 else {
            throw BitPerfectError.operationFailed("Sample rate mismatch: requested \(sampleRate)Hz, got \(actualRate)Hz")
        }
    }
}

import AVFoundation
