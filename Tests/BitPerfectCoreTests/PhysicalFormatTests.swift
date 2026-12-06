import XCTest
import CoreAudio
@testable import BitPerfectCore

final class PhysicalFormatTests: XCTestCase {

    func testExactDepthAtTheRateIsChosen() {
        let available = [
            ranged(rate: 96_000, bits: 16),
            ranged(rate: 96_000, bits: 24),
            ranged(rate: 96_000, bits: 32),
            ranged(rate: 192_000, bits: 24)
        ]
        let format = PhysicalFormat.choose(from: available, sampleRate: 96_000, bitDepth: 24, channels: 2)

        XCTAssertEqual(format?.mBitsPerChannel, 24)
        XCTAssertEqual(format?.mSampleRate, 96_000)
    }

    func testNarrowestWiderDepthPadsWithoutLoss() {
        let available = [ranged(rate: 44_100, bits: 32), ranged(rate: 44_100, bits: 24)]
        let format = PhysicalFormat.choose(from: available, sampleRate: 44_100, bitDepth: 20, channels: 2)

        XCTAssertEqual(format?.mBitsPerChannel, 24)
    }

    func testWidestNarrowerDepthWhenNothingWiderExists() {
        let available = [ranged(rate: 48_000, bits: 16), ranged(rate: 48_000, bits: 20)]
        let format = PhysicalFormat.choose(from: available, sampleRate: 48_000, bitDepth: 24, channels: 2)

        XCTAssertEqual(format?.mBitsPerChannel, 20)
    }

    func testIntegerIsPreferredToFloatAtTheSameWidth() {
        let available = [ranged(rate: 96_000, bits: 32, float: true), ranged(rate: 96_000, bits: 32)]
        let format = PhysicalFormat.choose(from: available, sampleRate: 96_000, bitDepth: 32, channels: 2)

        XCTAssertNotNil(format)
        XCTAssertEqual((format?.mFormatFlags ?? 0) & kAudioFormatFlagIsFloat, 0)
    }

    func testRateRangesAreHonoured() {
        let available = [ranged(rate: 0, bits: 24, range: 44_100...384_000)]
        let format = PhysicalFormat.choose(from: available, sampleRate: 176_400, bitDepth: 24, channels: 2)

        XCTAssertEqual(format?.mSampleRate, 176_400)
        XCTAssertEqual(format?.mBitsPerChannel, 24)
    }

    func testNoFormatAtTheRateReturnsNil() {
        let available = [ranged(rate: 48_000, bits: 24)]

        XCTAssertNil(PhysicalFormat.choose(from: available, sampleRate: 96_000, bitDepth: 24, channels: 2))
    }

    func testMatchingChannelCountIsPreferred() {
        let available = [ranged(rate: 48_000, bits: 24, channels: 8), ranged(rate: 48_000, bits: 16, channels: 2)]
        let format = PhysicalFormat.choose(from: available, sampleRate: 48_000, bitDepth: 24, channels: 2)

        XCTAssertEqual(format?.mChannelsPerFrame, 2)
    }

    private func ranged(
        rate: Double,
        bits: UInt32,
        float: Bool = false,
        channels: UInt32 = 2,
        range: ClosedRange<Double>? = nil
    ) -> AudioStreamRangedDescription {
        var format = AudioStreamBasicDescription()
        format.mSampleRate = rate
        format.mFormatID = kAudioFormatLinearPCM
        format.mFormatFlags = float
            ? kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked
            : kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
        format.mBitsPerChannel = bits
        format.mChannelsPerFrame = channels
        format.mFramesPerPacket = 1
        format.mBytesPerFrame = (bits / 8) * channels
        format.mBytesPerPacket = format.mBytesPerFrame
        let rateRange = range.map { AudioValueRange(mMinimum: $0.lowerBound, mMaximum: $0.upperBound) }
            ?? AudioValueRange(mMinimum: rate, mMaximum: rate)
        return AudioStreamRangedDescription(mFormat: format, mSampleRateRange: rateRange)
    }
}
