import XCTest
import AudioToolbox
@testable import BitPerfectCore

final class PlaybackStatusTests: XCTestCase {

    private func format(_ rate: Double, _ depth: Int?) -> PlaybackStatus.Format {
        PlaybackStatus.Format(sampleRate: rate, bitDepth: depth)
    }

    // MARK: - Bit-perfect

    func testNativeExclusiveStreamIsBitPerfect() {
        let status = PlaybackStatus.evaluate(
            source: format(192_000, 24), stream: format(192_000, 24), device: format(192_000, 24),
            isExclusive: true, isBuiltInOutput: false
        )

        XCTAssertTrue(status.isBitPerfect)
        XCTAssertFalse(status.isDownsampled)
        XCTAssertEqual(status.deviations, [])
        XCTAssertEqual(status.summary, "Exclusive mode enabled (bit-perfect)")
    }

    func testPaddingIntoAWiderWordStaysBitPerfect() {
        let status = PlaybackStatus.evaluate(
            source: format(96_000, 24), stream: format(96_000, 32), device: format(96_000, 32),
            isExclusive: true, isBuiltInOutput: false
        )

        XCTAssertTrue(status.isBitPerfect)
        XCTAssertEqual(status.deviations, [.bitDepthPadded(from: 24, to: 32)])
        XCTAssertEqual(status.notes, ["24-bit carried in 32-bit"])
    }

    /// The 2026-12-06 CXA81 run: 24-bit samples travel inside the app as 32-bit words,
    /// but the DAC receives 24-bit, so there is nothing to tell the listener.
    func testAWiderWordInsideTheAppIsNotReportedWhenTheWireMatches() {
        let status = PlaybackStatus.evaluate(
            source: format(96_000, 24), stream: format(96_000, 32), device: format(96_000, 24),
            isExclusive: true, isBuiltInOutput: false
        )

        XCTAssertTrue(status.isBitPerfect)
        XCTAssertEqual(status.deviations, [])
        XCTAssertEqual(status.notes, [])
    }

    // MARK: - Not bit-perfect

    /// The case from the 2026-12-06 log: a 192 kHz file on built-in speakers that stop at 96 kHz.
    func testDownsampledStreamOnBuiltInSpeakers() {
        let status = PlaybackStatus.evaluate(
            source: format(192_000, 24), stream: format(96_000, 32), device: format(96_000, 32),
            isExclusive: true, isBuiltInOutput: true
        )

        XCTAssertFalse(status.isBitPerfect)
        XCTAssertTrue(status.isDownsampled)
        XCTAssertEqual(
            status.summary,
            "Exclusive mode enabled (downsampled 192 kHz → 96 kHz, built-in output applies processing)"
        )
    }

    func testDownsampledByTheLinkOnly() {
        let status = PlaybackStatus.evaluate(
            source: format(192_000, 24), stream: format(96_000, 24), device: format(96_000, 24),
            isExclusive: true, isBuiltInOutput: false
        )

        XCTAssertEqual(status.deviations, [.resampled(from: 192_000, to: 96_000)])
        XCTAssertEqual(status.summary, "Exclusive mode enabled (downsampled 192 kHz → 96 kHz)")
    }

    func testFractionalRatesAreFormattedWithOneDecimal() {
        let status = PlaybackStatus.evaluate(
            source: format(176_400, 24), stream: format(88_200, 24), device: format(88_200, 24),
            isExclusive: true, isBuiltInOutput: false
        )

        XCTAssertEqual(status.summary, "Exclusive mode enabled (downsampled 176.4 kHz → 88.2 kHz)")
    }

    func testReducedBitDepthIsReported() {
        let status = PlaybackStatus.evaluate(
            source: format(96_000, 24), stream: format(96_000, 16), device: format(96_000, 16),
            isExclusive: true, isBuiltInOutput: false
        )

        XCTAssertFalse(status.isBitPerfect)
        XCTAssertEqual(status.deviations, [.bitDepthReduced(from: 24, to: 16)])
        XCTAssertEqual(status.summary, "Exclusive mode enabled (bit depth reduced 24-bit → 16-bit)")
    }

    func testSharedModeIsNeverBitPerfect() {
        let status = PlaybackStatus.evaluate(
            source: format(44_100, 16), stream: format(44_100, 16), device: format(44_100, 16),
            isExclusive: false, isBuiltInOutput: false
        )

        XCTAssertFalse(status.isBitPerfect)
        XCTAssertEqual(status.summary, "Shared mode")
    }

    func testUnknownSourceDepthCannotBeConfirmed() {
        let status = PlaybackStatus.evaluate(
            source: format(44_100, nil), stream: format(44_100, 16), device: format(44_100, 16),
            isExclusive: true, isBuiltInOutput: false
        )

        XCTAssertFalse(status.isBitPerfect)
        XCTAssertEqual(status.summary, "Exclusive mode enabled (source bit depth unknown)")
    }

    // MARK: - Fallback

    func testFallbackIsANoteNotABreak() {
        let status = PlaybackStatus.evaluate(
            source: format(48_000, 24), stream: format(48_000, 24), device: format(48_000, 24),
            isExclusive: true, isBuiltInOutput: false
        ).addingFallback(reason: "device rejected 96 kHz, using 48 kHz")

        XCTAssertTrue(status.isBitPerfect)
        XCTAssertEqual(status.notes, ["fallback: device rejected 96 kHz, using 48 kHz"])
    }

    // MARK: - Source bit depth

    func testSourceBitDepthOfLinearPCM() {
        let pcm = AudioFixtureFactory.pcmFormat(sampleRate: 44_100, bitDepth: 24, channels: 2, bigEndian: false)

        XCTAssertEqual(PlaybackStatus.sourceBitDepth(of: pcm), 24)
    }

    func testSourceBitDepthOfLosslessComesFromTheFlags() {
        var alac = AudioStreamBasicDescription()
        alac.mFormatID = kAudioFormatAppleLossless
        alac.mFormatFlags = AudioFormatFlags(kAppleLosslessFormatFlag_24BitSourceData)

        var flac = AudioStreamBasicDescription()
        flac.mFormatID = kAudioFormatFLAC
        flac.mFormatFlags = AudioFormatFlags(kAppleLosslessFormatFlag_16BitSourceData)

        XCTAssertEqual(PlaybackStatus.sourceBitDepth(of: alac), 24)
        XCTAssertEqual(PlaybackStatus.sourceBitDepth(of: flac), 16)
    }

    func testSourceBitDepthOfLossyIsUnknown() {
        var aac = AudioStreamBasicDescription()
        aac.mFormatID = kAudioFormatMPEG4AAC

        XCTAssertNil(PlaybackStatus.sourceBitDepth(of: aac))
    }

    // MARK: - Device volume

    func testDeviceVolumeBelowFullIsANote() {
        let status = PlaybackStatus.evaluate(
            source: format(44_100, 16), stream: format(44_100, 16), device: format(44_100, 16),
            isExclusive: true, isBuiltInOutput: false, deviceVolume: 0.8
        )

        XCTAssertTrue(status.isBitPerfect)
        XCTAssertEqual(status.deviations, [.deviceVolume(percent: 80)])
        XCTAssertEqual(status.notes, ["device volume at 80%, may be applied digitally"])
    }

    func testFullDeviceVolumeAddsNothing() {
        let status = PlaybackStatus.evaluate(
            source: format(44_100, 16), stream: format(44_100, 16), device: format(44_100, 16),
            isExclusive: true, isBuiltInOutput: false, deviceVolume: 1.0
        )

        XCTAssertEqual(status.deviations, [])
    }

    func testMutedOutputIsReported() {
        let status = PlaybackStatus.evaluate(
            source: format(44_100, 16), stream: format(44_100, 16), device: format(44_100, 16),
            isExclusive: true, isBuiltInOutput: false, deviceVolume: 0.5, isMuted: true
        )

        XCTAssertEqual(status.deviations, [.deviceMuted])
    }
}
