import Foundation

/// Errors that can occur during bit-perfect audio playback.
public enum BitPerfectError: Error {
    case deviceNotFound
    case deviceNotAvailable
    /// The output a track was playing on was unplugged, switched off or removed.
    case deviceDisconnected(name: String)
    /// The audio service (coreaudiod) did not answer while the output was being set up
    /// or used: it may be stuck, and only restarting it (or the Mac) brings it back.
    /// `step` says what was being done, for the log.
    case deviceNotResponding(name: String, step: String)
    case deviceNotConfigurable
    case unsupportedFormat
    case unsupportedSampleRate(requested: Double, supported: [Double])
    case unsupportedBitDepth(requested: Int, supported: [Int])
    case deviceFormatRejected(requested: Double, actual: Double)
    case exclusiveModeUnavailable
    case bufferUnderrun
    case decodingError(underlying: Error)
    case hardwareError(underlying: Error)
    case invalidConfiguration(String)
    case operationFailed(String)
}

extension BitPerfectError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .deviceNotFound:
            return "Audio device not found"
        case .deviceNotAvailable:
            return "Audio device is not available"
        case .deviceDisconnected(let name):
            return "Output disconnected: \(name)"
        case .deviceNotResponding(let name, _):
            return "Output not responding: \(name)"
        case .deviceNotConfigurable:
            return "Audio device cannot be configured"
        case .unsupportedFormat:
            return "Audio format is not supported"
        case .unsupportedSampleRate(let requested, let supported):
            return "Sample rate \(requested)Hz is not supported. Supported rates: \(supported.map { "\($0)Hz" }.joined(separator: ", "))"
        case .unsupportedBitDepth(let requested, let supported):
            return "Bit depth \(requested)-bit is not supported. Supported depths: \(supported.map { "\($0)-bit" }.joined(separator: ", "))"
        case .deviceFormatRejected(let requested, let actual):
            return "Device rejected requested format \(requested)Hz, using \(actual)Hz instead"
        case .exclusiveModeUnavailable:
            return "Exclusive mode is not available for this device"
        case .bufferUnderrun:
            return "Audio buffer underrun occurred"
        case .decodingError(let error):
            return "Audio decoding failed: \(error.localizedDescription)"
        case .hardwareError(let error):
            return "Audio hardware error: \(error.localizedDescription)"
        case .invalidConfiguration(let message):
            return "Invalid configuration: \(message)"
        case .operationFailed(let message):
            return "Operation failed: \(message)"
        }
    }
}
