import Foundation

/// Playback settings for BitPerfectCore
/// These settings control playback behavior and device compatibility
public struct PlaybackSettings: Codable {
    
    // MARK: - Compatible Mode
    
    /// Enable compatible mode for digital outputs (S/PDIF)
    /// When enabled, limits digital outputs to 48kHz to ensure compatibility
    /// with devices that may not support higher sample rates
    /// Default: false (off)
    public var digitalOutCompatibleMode: Bool
    
    /// Maximum sample rate for digital outputs when compatible mode is enabled
    /// Default: 48000.0 (48kHz - standard S/PDIF rate)
    public var digitalOutMaxSampleRate: Double
    
    // MARK: - Initialization
    
    public init(
        digitalOutCompatibleMode: Bool = false,
        digitalOutMaxSampleRate: Double = AudioConstants.spdifFallbackSampleRate
    ) {
        self.digitalOutCompatibleMode = digitalOutCompatibleMode
        self.digitalOutMaxSampleRate = digitalOutMaxSampleRate
    }
    
    // MARK: - Default Settings
    
    /// Default playback settings
    public static let `default` = PlaybackSettings()
}

// MARK: - Settings Manager

/// Manager for playback settings with persistence
public class PlaybackSettingsManager {
    
    // MARK: - Singleton
    
    public static let shared = PlaybackSettingsManager()
    
    // MARK: - Properties
    
    private let userDefaults = UserDefaults.standard
    private let settingsKey = "com.perfecta-labs.bitperfectcore.playbackSettings"
    
    /// Current playback settings
    public var settings: PlaybackSettings {
        get {
            loadSettings()
        }
        set {
            saveSettings(newValue)
        }
    }
    
    // MARK: - Initialization
    
    private init() {
        // Load settings on initialization
        _ = settings
    }
    
    // MARK: - Persistence
    
    private func loadSettings() -> PlaybackSettings {
        guard let data = userDefaults.data(forKey: settingsKey) else {
            return .default
        }
        
        do {
            let decoder = JSONDecoder()
            return try decoder.decode(PlaybackSettings.self, from: data)
        } catch {
            Log.settings.warning("Failed to load playback settings: \(error.localizedDescription)")
            return .default
        }
    }
    
    private func saveSettings(_ settings: PlaybackSettings) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            let data = try encoder.encode(settings)
            userDefaults.set(data, forKey: settingsKey)
            Log.settings.debug("Saved playback settings")
        } catch {
            Log.settings.warning("Failed to save playback settings: \(error.localizedDescription)")
        }
    }
    
    // MARK: - Convenience Methods
    
    /// Update compatible mode setting
    public func setCompatibleMode(_ enabled: Bool) {
        var current = settings
        current.digitalOutCompatibleMode = enabled
        settings = current
        Log.settings.info("Compatible mode: \(enabled ? "ON" : "OFF")")
    }
    
    /// Update digital out max sample rate
    public func setDigitalOutMaxSampleRate(_ rate: Double) {
        var current = settings
        current.digitalOutMaxSampleRate = rate
        settings = current
        Log.settings.info("Digital out max sample rate: \(rate)Hz")
    }
}
