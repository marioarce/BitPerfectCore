import Foundation
import CoreAudio

/// Chooses the physical format of a device's output stream: the format the samples
/// really have on the wire (USB, optical, the built-in DAC).
///
/// The device's stream format (`kAudioDevicePropertyStreamFormat`) is the virtual
/// format the HAL accepts from apps, usually 32-bit float. The physical format
/// (`kAudioStreamPropertyPhysicalFormat`) decides the bit depth the DAC receives.
public enum PhysicalFormat {

    /// Picks the physical format for a stream.
    ///
    /// Among the linear PCM formats that run at `sampleRate` (and have the requested
    /// channel count, when any do), it prefers, in order:
    /// 1. exactly `bitDepth`;
    /// 2. the narrowest wider format (padding is lossless);
    /// 3. the widest narrower format (the depth is reduced, and the status reports it).
    /// Integer formats are preferred to float at the same width.
    ///
    /// - Returns: The format to set, with `mSampleRate` filled in, or nil when no format
    ///   runs at that rate.
    public static func choose(
        from available: [AudioStreamRangedDescription],
        sampleRate: Double,
        bitDepth: UInt32,
        channels: UInt32
    ) -> AudioStreamBasicDescription? {
        let atRate = available.filter { ranged in
            ranged.mFormat.mFormatID == kAudioFormatLinearPCM && runs(ranged, at: sampleRate)
        }
        let matchingChannels = atRate.filter { $0.mFormat.mChannelsPerFrame == channels }
        let candidates = (matchingChannels.isEmpty ? atRate : matchingChannels).map(\.mFormat)
        guard !candidates.isEmpty else { return nil }

        func isFloat(_ format: AudioStreamBasicDescription) -> Bool {
            format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        }
        func best(_ formats: [AudioStreamBasicDescription]) -> AudioStreamBasicDescription? {
            formats.first { !isFloat($0) } ?? formats.first
        }

        let exact = candidates.filter { $0.mBitsPerChannel == bitDepth }
        let wider = candidates.filter { $0.mBitsPerChannel > bitDepth }
        let narrower = candidates.filter { $0.mBitsPerChannel < bitDepth }

        var chosen: AudioStreamBasicDescription?
        if let match = best(exact) {
            chosen = match
        } else if let narrowestWider = wider.map(\.mBitsPerChannel).min() {
            chosen = best(wider.filter { $0.mBitsPerChannel == narrowestWider })
        } else if let widestNarrower = narrower.map(\.mBitsPerChannel).max() {
            chosen = best(narrower.filter { $0.mBitsPerChannel == widestNarrower })
        }

        guard var format = chosen else { return nil }
        format.mSampleRate = sampleRate
        return format
    }

    /// True when the ranged description runs at the rate: either its own rate, or a
    /// rate range that contains it.
    static func runs(_ ranged: AudioStreamRangedDescription, at sampleRate: Double) -> Bool {
        let tolerance = AudioConstants.sampleRateComparisonTolerance
        if ranged.mFormat.mSampleRate > 0 {
            return abs(ranged.mFormat.mSampleRate - sampleRate) < tolerance
        }
        return sampleRate >= ranged.mSampleRateRange.mMinimum - tolerance
            && sampleRate <= ranged.mSampleRateRange.mMaximum + tolerance
    }
}
