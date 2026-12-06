import Foundation

/// The "honest player" sample rate policy, in one place.
///
/// 1. Play at the file's native rate whenever the output accepts it, even when the
///    output could go higher.
/// 2. Never upsample by choice.
/// 3. Downsample only when the output (or a configured limit) forces it, and then
///    prefer a rate of the same family: an exact integer divisor of the file rate
///    (176.4 kHz → 88.2 kHz, 192 kHz → 96 kHz). Only when no such rate exists, use
///    the highest accepted rate below the file rate.
/// 4. If the output accepts nothing at or below the file rate, the lowest accepted
///    rate is the only way to play the file; it is an upsample forced by the output,
///    and `PlaybackStatus` reports it as such.
///
/// The caller reports every non-native choice through `PlaybackStatus`.
public enum RatePolicy {

    /// Chooses the playback rate for a file.
    ///
    /// - Parameters:
    ///   - fileRate: The file's native sample rate.
    ///   - supportedRates: The rates the output accepts.
    ///   - maxRate: An extra upper limit (compatible mode, a verified device profile), if any.
    /// - Returns: The rate to play at, or nil when the output reports no usable rate.
    public static func targetRate(fileRate: Double, supportedRates: [Double], maxRate: Double? = nil) -> Double? {
        let accepted = supportedRates.filter { rate in
            guard let maxRate = maxRate else { return true }
            return rate <= maxRate + AudioConstants.sampleRateComparisonTolerance
        }
        guard !accepted.isEmpty else { return nil }

        if let native = accepted.first(where: { ratesMatch($0, fileRate) }) {
            return native
        }

        let lower = accepted.filter { $0 < fileRate }
        if let sameFamily = lower.filter({ isIntegerDivisor($0, of: fileRate) }).max() {
            return sameFamily
        }
        if let highestLower = lower.max() {
            return highestLower
        }
        return accepted.min()
    }

    /// True when `rate` divides `fileRate` exactly (2:1, 4:1, ...).
    static func isIntegerDivisor(_ rate: Double, of fileRate: Double) -> Bool {
        guard rate > 0 else { return false }
        let ratio = fileRate / rate
        return abs(ratio - ratio.rounded()) < 1e-6
    }

    static func ratesMatch(_ lhs: Double, _ rhs: Double) -> Bool {
        abs(lhs - rhs) < AudioConstants.sampleRateComparisonTolerance
    }
}
