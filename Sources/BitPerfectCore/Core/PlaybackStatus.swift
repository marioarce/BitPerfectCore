import Foundation
import AudioToolbox

/// What is actually being played, compared with what the file contains.
///
/// The engine builds one of these after every successful start, from the formats it
/// really configured, so a player can tell the listener the truth: bit-perfect,
/// downsampled, bit depth reduced, shared mode, fallback, and so on.
public struct PlaybackStatus: Equatable, Sendable {

    /// A sample rate and bit depth. `bitDepth` is nil when it could not be determined.
    public struct Format: Equatable, Sendable {
        public let sampleRate: Double
        public let bitDepth: Int?

        public init(sampleRate: Double, bitDepth: Int?) {
            self.sampleRate = sampleRate
            self.bitDepth = bitDepth
        }
    }

    /// A difference between the file and what reaches the output.
    public enum Deviation: Equatable, Sendable {
        /// The stream is resampled. `to < from` is a downsample.
        case resampled(from: Double, to: Double)
        /// Bits of the source are dropped (for example 24-bit sent as 16-bit).
        case bitDepthReduced(from: Int, to: Int)
        /// The source is carried in a wider word (for example 24-bit in 32-bit). Lossless.
        case bitDepthPadded(from: Int, to: Int)
        /// The source bit depth is unknown, so bit-perfect cannot be confirmed.
        case sourceBitDepthUnknown
        /// Exclusive (hog) mode is not active: the system mixer is in the path.
        case sharedMode
        /// The output is the Mac's built-in speakers or headphone jack, which apply processing.
        case builtInOutput
        /// The engine fell back to another configuration after an error.
        case fallback(reason: String)
        /// The device's own volume control is below 100%. Some devices apply it digitally
        /// to the samples, others in the analog stage; Core Audio does not say which.
        case deviceVolume(percent: Int)
        /// The device is muted.
        case deviceMuted

        /// Whether this deviation means the samples reaching the output differ from the file.
        public var breaksBitPerfect: Bool {
            switch self {
            case .resampled, .bitDepthReduced, .sourceBitDepthUnknown, .sharedMode, .builtInOutput:
                return true
            case .bitDepthPadded, .fallback, .deviceVolume, .deviceMuted:
                return false
            }
        }

        /// A short, listener-facing description.
        public var label: String {
            switch self {
            case let .resampled(from, to):
                let verb = to < from ? "downsampled" : "upsampled"
                return "\(verb) \(PlaybackStatus.formatRate(from)) → \(PlaybackStatus.formatRate(to))"
            case let .bitDepthReduced(from, to):
                return "bit depth reduced \(from)-bit → \(to)-bit"
            case let .bitDepthPadded(from, to):
                return "\(from)-bit carried in \(to)-bit"
            case .sourceBitDepthUnknown:
                return "source bit depth unknown"
            case .sharedMode:
                return "system mixer in the path"
            case .builtInOutput:
                return "built-in output applies processing"
            case let .fallback(reason):
                return "fallback: \(reason)"
            case let .deviceVolume(percent):
                return "device volume at \(percent)%, may be applied digitally"
            case .deviceMuted:
                return "output muted"
            }
        }
    }

    /// The file's own format.
    public let source: Format
    /// The format handed to the output unit.
    public let stream: Format
    /// The format the device reports after configuration.
    public let device: Format
    /// Whether exclusive (hog) mode is active.
    public let isExclusive: Bool
    /// Every difference found, in the order it was detected.
    public let deviations: [Deviation]

    public init(source: Format, stream: Format, device: Format, isExclusive: Bool, deviations: [Deviation]) {
        self.source = source
        self.stream = stream
        self.device = device
        self.isExclusive = isExclusive
        self.deviations = deviations
    }

    /// True only when nothing alters the samples between the file and the output.
    public var isBitPerfect: Bool {
        !deviations.contains { $0.breaksBitPerfect }
    }

    /// True when the stream runs at a lower sample rate than the file.
    public var isDownsampled: Bool {
        deviations.contains {
            if case let .resampled(from, to) = $0 { return to < from }
            return false
        }
    }

    /// One line for logs, the CLI and status bars, for example
    /// "Exclusive mode enabled (bit-perfect)" or
    /// "Exclusive mode enabled (downsampled 192 kHz → 96 kHz)".
    public var summary: String {
        let mode = isExclusive ? "Exclusive mode enabled" : "Shared mode"
        let qualifiers: [String]
        if isBitPerfect {
            qualifiers = ["bit-perfect"]
        } else {
            qualifiers = deviations.filter { $0.breaksBitPerfect && $0 != .sharedMode }.map { $0.label }
        }
        return qualifiers.isEmpty ? mode : "\(mode) (\(qualifiers.joined(separator: ", ")))"
    }

    /// The deviations that do not break bit-perfect but are worth telling the listener.
    public var notes: [String] {
        deviations.filter { !$0.breaksBitPerfect }.map { $0.label }
    }

    // MARK: - Building

    /// Compares the configured formats and lists every deviation.
    ///
    /// - Parameters:
    ///   - source: The file's format. Pass a nil bit depth when it is unknown.
    ///   - stream: The format handed to the output unit.
    ///   - device: The format the device reports after configuration.
    ///   - isExclusive: Whether hog mode is active.
    ///   - isBuiltInOutput: Whether the device is the Mac's built-in speakers or headphones.
    ///   - fallbackReason: Why the engine fell back, if it did.
    ///   - deviceVolume: The device's volume scalar (0...1), if it has a volume control.
    ///   - isMuted: Whether the device is muted.
    public static func evaluate(
        source: Format,
        stream: Format,
        device: Format,
        isExclusive: Bool,
        isBuiltInOutput: Bool,
        fallbackReason: String? = nil,
        deviceVolume: Float? = nil,
        isMuted: Bool = false
    ) -> PlaybackStatus {
        var deviations: [Deviation] = []

        if !ratesMatch(stream.sampleRate, source.sampleRate) {
            deviations.append(.resampled(from: source.sampleRate, to: stream.sampleRate))
        }
        if !ratesMatch(device.sampleRate, stream.sampleRate) {
            deviations.append(.resampled(from: stream.sampleRate, to: device.sampleRate))
        }

        if let sourceDepth = source.bitDepth {
            for output in [stream.bitDepth, device.bitDepth].compactMap({ $0 }) {
                if output < sourceDepth {
                    deviations.append(.bitDepthReduced(from: sourceDepth, to: output))
                    break
                }
            }
            // Padding is reported for the depth on the wire. The stream inside the app is
            // often a wider integer word (24-bit samples in 32-bit), which changes nothing
            // the DAC receives, so it only counts when the device depth is unknown.
            if !deviations.contains(where: { if case .bitDepthReduced = $0 { return true } else { return false } }),
               let wire = device.bitDepth ?? stream.bitDepth,
               wire > sourceDepth {
                deviations.append(.bitDepthPadded(from: sourceDepth, to: wire))
            }
        } else {
            deviations.append(.sourceBitDepthUnknown)
        }

        if !isExclusive {
            deviations.append(.sharedMode)
        }
        if isBuiltInOutput {
            deviations.append(.builtInOutput)
        }
        if let reason = fallbackReason {
            deviations.append(.fallback(reason: reason))
        }
        if isMuted {
            deviations.append(.deviceMuted)
        } else if let volume = deviceVolume, volume < 0.995 {
            deviations.append(.deviceVolume(percent: Int((max(volume, 0) * 100).rounded())))
        }

        return PlaybackStatus(
            source: source,
            stream: stream,
            device: device,
            isExclusive: isExclusive,
            deviations: deviations
        )
    }

    /// Returns a copy with a fallback note added.
    public func addingFallback(reason: String) -> PlaybackStatus {
        PlaybackStatus(
            source: source,
            stream: stream,
            device: device,
            isExclusive: isExclusive,
            deviations: deviations + [.fallback(reason: reason)]
        )
    }

    /// The real bit depth of the samples stored in a file, or nil when it cannot be told.
    /// See `SourceBitDepth.of(_:)`.
    public static func sourceBitDepth(of fileFormat: AudioStreamBasicDescription) -> Int? {
        SourceBitDepth.of(fileFormat)
    }

    // MARK: - Helpers

    static func ratesMatch(_ lhs: Double, _ rhs: Double) -> Bool {
        abs(lhs - rhs) < AudioConstants.sampleRateComparisonTolerance
    }

    static func formatRate(_ rate: Double) -> String {
        let kilohertz = rate / 1000
        if kilohertz == kilohertz.rounded() {
            return "\(Int(kilohertz)) kHz"
        }
        return String(format: "%.1f kHz", kilohertz)
    }
}
