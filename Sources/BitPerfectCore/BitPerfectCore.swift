/// BitPerfectCore — Bit-perfect audio playback engine for macOS.
///
/// A Swift library for lossless audio playback that preserves every bit of the original
/// recording from file to DAC, bypassing macOS audio processing via exclusive mode (hog mode)
/// and direct hardware format configuration.
///
/// # Key Components
///
/// - ``BitPerfectEngine``: Single-track playback with automatic format matching and fallback.
/// - ``GaplessEngine``: Playlist playback with seamless track transitions.
/// - ``AudioRenderer``: Low-level IOProc-based renderer with buffer pooling.
/// - ``AudioUnitRenderer``: AUHAL renderer using ExtAudioFile for true bit-perfect output.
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
/// engine.device = device
/// engine.play(url: audioFileURL, useExclusiveMode: true)
/// ```
///
/// # Logging
///
/// BitPerfectCore uses Apple's `os.Logger` with subsystem `com.bitperfect.core`.
/// Filter logs in Console.app by subsystem or by category (engine, renderer, device, etc.).

/// Library version information.
public enum BitPerfectCore {
    /// The current version of BitPerfectCore.
    public static let version = "0.5.0"
}
