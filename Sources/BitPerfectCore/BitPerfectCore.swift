/// BitPerfectCore — Bit-perfect audio playback engine for macOS.
///
/// A Swift library for lossless audio playback that preserves every bit of the original
/// recording from file to DAC, bypassing macOS audio processing via exclusive mode (hog mode)
/// and direct hardware format configuration.
///
/// # Key Components
///
/// - ``BitPerfectEngine``: Playback with automatic format matching and fallback, and
///   gapless transitions to the next track when the formats match.
/// - ``AudioUnitRenderer``: AUHAL renderer using ExtAudioFile for true bit-perfect output;
///   a decoder thread fills a lock-free ring buffer that the render callback copies from.
/// - ``RatePolicy``: The sample rate policy (native rate, never upsample by choice,
///   same-family downsampling only when the output forces it).
/// - ``PlaybackStatus``: What really reaches the output, and every deviation from the file.
/// - ``AudioDeviceManager``: Device enumeration and capability detection.
/// - ``SampleRateManager``: Device sample rate configuration and matching.
/// - ``FormatDetector`` / ``FormatDecoder``: Audio format detection and lossless decoding
///   (WAV, AIFF, FLAC, ALAC).
/// - ``PlaylistManager``: Queue management with repeat/shuffle support.
/// - ``DeviceProfileManager``: Persistent device capability profiles (Core Data).
///
/// # Supported Formats
///
/// BitPerfectCore supports lossless formats only:
/// - **WAV** (PCM)
/// - **AIFF** (PCM)
/// - **FLAC** (compressed lossless)
/// - **ALAC** (Apple Lossless, in M4A container)
///
/// # Usage
///
/// ```swift
/// import BitPerfectCore
///
/// let engine = BitPerfectEngine()
/// let device = try AudioDeviceManager().defaultOutputDevice()
/// try engine.configure(device: device)
/// engine.play(url: audioFileURL, useExclusiveMode: true) { error in
///     if let error = error { print(error) }
/// }
/// print(engine.playbackStatus?.summary ?? "")
/// ```
///
/// # Logging
///
/// BitPerfectCore uses Apple's unified logging (`os_log`, available on macOS 10.15) with
/// subsystem `com.perfecta-labs.bitperfectcore`.
/// Filter logs in Console.app by subsystem or by category (engine, renderer, device, etc.).

/// Library version information.
public enum BPCInfo {
    /// The current version of BitPerfectCore.
    public static let version = "0.5.0"
}
