import Foundation
import CoreAudio

/// Centralized constants for BitPerfectCore.
///
/// All magic numbers, hard-coded values, and domain-specific constants are defined here
/// to improve readability, maintainability, and consistency across the codebase.
public enum AudioConstants {

    // MARK: - Sample Rates

    /// Standard CD-quality sample rate (44.1 kHz).
    public static let sampleRate44100: Double = 44100.0

    /// Standard digital audio sample rate (48 kHz).
    public static let sampleRate48000: Double = 48000.0

    /// Double-rate DSD/high-res sample rate (88.2 kHz).
    public static let sampleRate88200: Double = 88200.0

    /// High-resolution sample rate (96 kHz).
    public static let sampleRate96000: Double = 96000.0

    /// Quad-rate sample rate (176.4 kHz).
    public static let sampleRate176400: Double = 176400.0

    /// High-resolution sample rate (192 kHz).
    public static let sampleRate192000: Double = 192000.0

    /// DSD256 sample rate (352.8 kHz).
    public static let sampleRate352800: Double = 352800.0

    /// DSD512 sample rate (384 kHz).
    public static let sampleRate384000: Double = 384000.0

    /// Common audio sample rates used for device capability detection.
    public static let commonSampleRates: [Double] = [
        sampleRate44100,
        sampleRate48000,
        sampleRate88200,
        sampleRate96000,
        sampleRate176400,
        sampleRate192000,
        sampleRate352800,
        sampleRate384000
    ]

    /// Fallback sample rates when device does not report supported rates.
    public static let fallbackSampleRates: [Double] = [
        sampleRate44100,
        sampleRate48000,
        sampleRate88200,
        sampleRate96000
    ]

    /// Default fallback sample rate for S/PDIF and compatibility mode (48 kHz).
    public static let spdifFallbackSampleRate: Double = sampleRate48000

    /// Tolerance for sample rate comparison (Hz).
    public static let sampleRateComparisonTolerance: Double = 0.1

    // MARK: - Buffer Configuration

    /// Default device buffer size in frames when query fails.
    public static let defaultDeviceBufferFrameSize: UInt32 = 512

    /// Default number of pre-allocated buffers in the buffer pool.
    public static let defaultBufferPoolSize: Int = 8

    /// Buffer duration factor relative to sample rate (100ms of audio).
    public static let bufferDurationFactor: Double = 0.1

    /// Safety margin for buffer timing to prevent starvation (80% of buffer duration).
    public static let bufferTimingSafetyFactor: Double = 0.8

    /// Nanoseconds per second, used for sleep timing calculations.
    public static let nanosecondsPerSecond: UInt64 = 1_000_000_000

    // MARK: - Device Configuration

    /// Delay after setting device sample rate to allow hardware to settle (seconds).
    @available(*, deprecated, message: "The engine now waits for the device to report the change; see deviceConfigTimeout")
    public static let deviceConfigSettleDelay: TimeInterval = 0.2

    /// Longest wait for a device to report a rate or format change (seconds). The wait
    /// ends as soon as the device reports the change.
    public static let deviceConfigTimeout: TimeInterval = 0.5

    // MARK: - Playback Pipeline

    /// Audio decoded ahead of the output (seconds). Covers slow reads, such as files
    /// that a cloud drive downloads on demand.
    public static let decodeAheadSeconds: Double = 2.0

    /// Audio decoded on the caller's thread before the output starts (seconds); the
    /// decoder thread fills the rest of the buffer while it plays.
    public static let prefillSeconds: Double = 0.25

    // MARK: - Playback Behavior

    /// Time threshold (seconds) for previous-track behavior.
    /// If current playback position exceeds this value, "previous" restarts the current track
    /// instead of going to the previous track.
    public static let previousTrackRestartThreshold: TimeInterval = 3.0

    /// How long a pause keeps the output in exclusive mode before releasing it, so other
    /// apps and system sounds can play (seconds). Resuming takes the output back.
    public static let exclusiveReleaseDelay: TimeInterval = 60

    /// How often the engine checks whether the track has played to the end (seconds).
    /// The render thread cannot call out, so the engine polls a flag it sets.
    public static let endOfTrackPollInterval: TimeInterval = 0.1

    // MARK: - CoreAudio

    /// The main (master) element of a CoreAudio object property.
    ///
    /// The SDK's `kAudioObjectPropertyElementMain` is annotated as macOS 12+,
    /// although its value has always been 0 (formerly `kAudioObjectPropertyElementMaster`).
    /// Using this constant keeps the code independent of that annotation on macOS 10.15.
    public static let propertyElementMain: AudioObjectPropertyElement = 0

    // MARK: - Bit Depth

    /// Fallback bit depths when device stream formats cannot be queried.
    public static let fallbackBitDepths: [Int] = [16, 24, 32]

    /// Bit depth used to decode a compressed file whose source depth is unknown.
    /// 32-bit integer holds any source depth without loss; the playback status reports
    /// the depth as unknown.
    public static let defaultCompressedFormatBitDepth: UInt32 = 32

    // MARK: - Silence Detection (Currently Disabled)

    /// Number of initial render callbacks to skip for pipeline initialization.
    public static let silenceDetectionGracePeriod: Int = 20

    /// Number of consecutive silent buffers before triggering a fallback.
    public static let silentBufferFailureThreshold: Int = 100

    /// RMS energy threshold for silence detection (-60 dB).
    public static let rmsSilenceThreshold: Float = 0.001

    /// Maximum value for 24-bit signed integer normalization (2^23 - 1).
    public static let pcm24BitMaxValue: Float = 8_388_607.0
}
