import os

/// Centralized logging for BitPerfectCore.
///
/// Uses Apple's unified logging (`os_log`) for structured, performant logging
/// that integrates with Console.app and Instruments. Log messages are categorized
/// by subsystem component and can be filtered by log level.
///
/// Compatible with macOS 10.15+ (uses `OSLog` + `os_log`, not `os.Logger`).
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
///
/// Consumers can view logs using Console.app with the subsystem filter
/// `com.perfecta-labs.bitperfectcore`.
public enum Log {

    /// Subsystem identifier for all BitPerfectCore logs.
    private static let subsystem = "com.perfecta-labs.bitperfectcore"

    /// Logs related to the playback engine and orchestration.
    public static let engine = LogCategory(subsystem: subsystem, category: "engine")

    /// Logs related to audio device management and enumeration.
    public static let device = LogCategory(subsystem: subsystem, category: "device")

    /// Logs related to audio rendering and real-time callbacks.
    public static let renderer = LogCategory(subsystem: subsystem, category: "renderer")

    /// Logs related to audio format decoding.
    public static let decoder = LogCategory(subsystem: subsystem, category: "decoder")

    /// Logs related to sample rate detection and configuration.
    public static let sampleRate = LogCategory(subsystem: subsystem, category: "sampleRate")

    /// Logs related to buffer management and pooling.
    public static let buffer = LogCategory(subsystem: subsystem, category: "buffer")

    /// Logs related to playlist and track management.
    public static let playlist = LogCategory(subsystem: subsystem, category: "playlist")

    /// Logs related to device profiles and capability detection.
    public static let profile = LogCategory(subsystem: subsystem, category: "profile")

    /// Logs related to playback settings and configuration persistence.
    public static let settings = LogCategory(subsystem: subsystem, category: "settings")
}

/// Lightweight wrapper around `OSLog` providing level-based logging methods.
///
/// Uses `os_log` (available since macOS 10.12) instead of `os.Logger` (macOS 11+)
/// to maintain backward compatibility with macOS 10.15 Catalina.
public struct LogCategory {

    private let log: OSLog

    init(subsystem: String, category: String) {
        self.log = OSLog(subsystem: subsystem, category: category)
    }

    /// Log a debug-level message (suppressed in release by default).
    public func debug(_ message: String) {
        os_log(.debug, log: log, "[BPC] %{public}s", message)
    }

    /// Log an informational message.
    public func info(_ message: String) {
        os_log(.info, log: log, "[BPC] %{public}s", message)
    }

    /// Log a warning (recoverable issue).
    public func warning(_ message: String) {
        os_log(.default, log: log, "[BPC][warning] %{public}s", message)
    }

    /// Log an error (functionality affected).
    public func error(_ message: String) {
        os_log(.error, log: log, "[BPC] %{public}s", message)
    }
}
