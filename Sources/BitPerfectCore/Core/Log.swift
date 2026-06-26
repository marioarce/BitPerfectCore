import os.log

/// Centralized logging for BitPerfectCore.
///
/// Uses Apple's `os.Logger` for structured, performant logging that integrates
/// with Console.app and Instruments. Log messages are categorized by subsystem
/// component and can be filtered by log level.
///
/// # Usage
/// ```swift
/// Log.engine.info("Playback started")
/// Log.device.debug("Device buffer size: \(size) frames")
/// Log.renderer.error("Failed to initialize AudioUnit: \(status)")
/// ```
///
/// # Log Levels
/// - **debug**: Verbose diagnostics (disabled in release builds by default)
/// - **info**: General operational messages
/// - **warning**: Recoverable issues or degraded behavior
/// - **error**: Failures that affect functionality
/// - **fault**: Critical failures indicating programming errors
///
/// Consumers can view logs using Console.app with the subsystem filter
/// `com.bitperfect.core`.
public enum Log {

    /// Subsystem identifier for all BitPerfectCore logs.
    private static let subsystem = "com.bitperfect.core"

    /// Logs related to the playback engine and orchestration.
    public static let engine = Logger(subsystem: subsystem, category: "engine")

    /// Logs related to audio device management and enumeration.
    public static let device = Logger(subsystem: subsystem, category: "device")

    /// Logs related to audio rendering and real-time callbacks.
    public static let renderer = Logger(subsystem: subsystem, category: "renderer")

    /// Logs related to audio format decoding.
    public static let decoder = Logger(subsystem: subsystem, category: "decoder")

    /// Logs related to sample rate detection and configuration.
    public static let sampleRate = Logger(subsystem: subsystem, category: "sampleRate")

    /// Logs related to buffer management and pooling.
    public static let buffer = Logger(subsystem: subsystem, category: "buffer")

    /// Logs related to playlist and track management.
    public static let playlist = Logger(subsystem: subsystem, category: "playlist")

    /// Logs related to device profiles and capability detection.
    public static let profile = Logger(subsystem: subsystem, category: "profile")

    /// Logs related to playback settings and configuration persistence.
    public static let settings = Logger(subsystem: subsystem, category: "settings")
}
