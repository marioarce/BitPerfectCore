import Foundation

/// Helper for determining effective device capabilities
/// Implements priority logic for max sample rate determination
public class DeviceCapabilityHelper {
    
    // MARK: - Singleton
    
    public static let shared = DeviceCapabilityHelper()
    
    private init() {}
    
    // MARK: - Priority Logic
    
    /// Get the effective max sample rate for a device using priority logic
    ///
    /// Priority order:
    /// 1. Compatible Mode (if enabled and device is S/PDIF)
    /// 2. Verified max rate from Device Capability Test
    /// 3. Cached limitation from previous playback failures (legacy)
    /// 4. No limitation known - use device's reported max
    ///
    /// - Parameters:
    ///   - device: The audio device
    ///   - settings: Current playback settings
    ///   - legacyCache: Legacy device limitations cache (optional)
    /// - Returns: Effective max sample rate, or nil if no limitation
    public func getEffectiveMaxSampleRate(
        for device: AudioDevice,
        settings: PlaybackSettings = PlaybackSettingsManager.shared.settings,
        legacyCache: [String: Double]? = nil
    ) -> Double? {
        // Priority 1: Compatible Mode (if enabled and device is S/PDIF)
        if settings.digitalOutCompatibleMode && device.isSPDIF {
            Log.device.info("Using Compatible Mode: \(settings.digitalOutMaxSampleRate)Hz for \(device.name)")
            return settings.digitalOutMaxSampleRate
        }
        
        // Priority 2: Verified max rate from Device Capability Test
        if let profile = DeviceProfileManager.shared.getProfile(for: device),
           let verifiedMax = profile.effectiveMaxSampleRate {
            Log.device.info("Using verified max rate: \(verifiedMax)Hz for \(device.name)")
            return verifiedMax
        }
        
        // Priority 3: Cached limitation from previous playback failures (legacy)
        let cache = legacyCache ?? AudioUnitRenderer.deviceLimitations
        if let cachedMax = cache[device.uid] {
            Log.device.debug("Using legacy cached max rate: \(cachedMax)Hz for \(device.name)")
            return cachedMax
        }
        
        // Priority 4: No limitation known - use device's reported max
        Log.device.debug("No limitation known for \(device.name) - using device reported max")
        return nil
    }
    
    /// Determine if a device needs capability verification
    ///
    /// - Parameter device: The audio device
    /// - Returns: True if device needs verification
    public func needsVerification(_ device: AudioDevice) -> Bool {
        // Only S/PDIF devices need verification
        guard device.isSPDIF else {
            return false
        }
        
        return DeviceProfileManager.shared.needsVerification(device)
    }
    
    /// Get the target sample rate for playback
    ///
    /// Takes into account:
    /// - File's native sample rate
    /// - Device's supported sample rates
    /// - Device's effective max sample rate (from priority logic)
    ///
    /// - Parameters:
    ///   - fileRate: The file's native sample rate
    ///   - device: The audio device
    ///   - settings: Current playback settings
    /// - Returns: Target sample rate for playback
    public func getTargetSampleRate(
        fileRate: Double,
        device: AudioDevice,
        settings: PlaybackSettings = PlaybackSettingsManager.shared.settings
    ) -> Double {
        // Get effective max rate using priority logic
        let effectiveMax = getEffectiveMaxSampleRate(for: device, settings: settings)
        
        guard let targetRate = RatePolicy.targetRate(
            fileRate: fileRate,
            supportedRates: device.supportedSampleRates,
            maxRate: effectiveMax
        ) else {
            Log.device.warning("Device reports no usable sample rate, using file rate: \(fileRate)Hz")
            return fileRate
        }
        
        if RatePolicy.ratesMatch(targetRate, fileRate) {
            Log.device.debug("Using native sample rate: \(fileRate)Hz")
        } else if targetRate < fileRate {
            Log.device.info("Downsampling forced by the output: \(fileRate)Hz → \(targetRate)Hz")
        } else {
            Log.device.warning("Upsampling forced by the output (no rate at or below the file's): \(fileRate)Hz → \(targetRate)Hz")
        }
        return targetRate
    }
    
    /// Check if downsampling will occur
    ///
    /// - Parameters:
    ///   - fileRate: The file's native sample rate
    ///   - device: The audio device
    ///   - settings: Current playback settings
    /// - Returns: True if downsampling will occur
    public func willDownsample(
        fileRate: Double,
        device: AudioDevice,
        settings: PlaybackSettings = PlaybackSettingsManager.shared.settings
    ) -> Bool {
        let targetRate = getTargetSampleRate(fileRate: fileRate, device: device, settings: settings)
        return targetRate < fileRate
    }
    
    /// Get a user-friendly description of the sample rate limitation
    ///
    /// - Parameters:
    ///   - device: The audio device
    ///   - settings: Current playback settings
    /// - Returns: Description string, or nil if no limitation
    public func getLimitationDescription(
        for device: AudioDevice,
        settings: PlaybackSettings = PlaybackSettingsManager.shared.settings
    ) -> String? {
        guard let maxRate = getEffectiveMaxSampleRate(for: device, settings: settings) else {
            return nil
        }
        
        if settings.digitalOutCompatibleMode && device.isSPDIF {
            return "Compatible Mode: Limited to \(Int(maxRate / 1000))kHz"
        }
        
        if let profile = DeviceProfileManager.shared.getProfile(for: device),
           profile.effectiveMaxSampleRate != nil {
            return "Verified: Max \(Int(maxRate / 1000))kHz"
        }
        
        return "Limited to \(Int(maxRate / 1000))kHz"
    }
}
