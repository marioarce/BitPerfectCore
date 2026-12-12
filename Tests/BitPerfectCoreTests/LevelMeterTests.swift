import XCTest
import AudioToolbox
@testable import BitPerfectCore

/// The channel levels are for a display: they must read every PCM layout the decoder
/// hands out, keep left and right apart, follow the stream's frames, and cost nothing
/// while off.
final class LevelMeterTests: XCTestCase {

    private func format(rate: Double = 44_100, bits: UInt32, bytes: UInt32, channels: UInt32 = 2, flags: AudioFormatFlags) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: rate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: flags,
            mBytesPerPacket: bytes * channels,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytes * channels,
            mChannelsPerFrame: channels,
            mBitsPerChannel: bits,
            mReserved: 0
        )
    }

    private let window: Int64 = 2_646 // 60 ms at 44.1 kHz

    func testSigned16LittleEndianKeepsLeftAndRightApart() throws {
        let meter = try XCTUnwrap(LevelMeter(format: format(bits: 16, bytes: 2, flags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked)))
        var samples = [Int16](repeating: 0, count: 4_410 * 2)
        for frame in 0..<4_410 {
            samples[2 * frame] = 16_384       // left at half scale
            samples[2 * frame + 1] = -8_192   // right at a quarter
        }
        samples.withUnsafeBytes { meter.measure($0.baseAddress!, frames: 4_410, startFrame: 0) }

        let levels = try XCTUnwrap(meter.levels(at: 2_000, window: window))
        XCTAssertEqual(levels.left, 0.5, accuracy: 0.001)
        XCTAssertEqual(levels.right, 0.25, accuracy: 0.001)
    }

    func testSigned24BigEndianAsInAIFF() throws {
        let meter = try XCTUnwrap(LevelMeter(format: format(bits: 24, bytes: 3, flags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked | kAudioFormatFlagIsBigEndian)))
        let value: Int32 = -4_194_304 // -0.5 in 24 bits
        var bytes = [UInt8]()
        for _ in 0..<1_000 {
            for _ in 0..<2 {
                bytes += [UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
            }
        }
        bytes.withUnsafeBytes { meter.measure($0.baseAddress!, frames: 1_000, startFrame: 0) }

        let levels = try XCTUnwrap(meter.levels(at: 100, window: window))
        XCTAssertEqual(levels.left, 0.5, accuracy: 0.001)
        XCTAssertEqual(levels.right, 0.5, accuracy: 0.001)
    }

    func testFloat32AndMono() throws {
        let meter = try XCTUnwrap(LevelMeter(format: format(bits: 32, bytes: 4, channels: 1, flags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked)))
        let samples = [Float](repeating: -0.75, count: 1_000)
        samples.withUnsafeBytes { meter.measure($0.baseAddress!, frames: 1_000, startFrame: 0) }

        let levels = try XCTUnwrap(meter.levels(at: 0, window: window))
        XCTAssertEqual(levels.left, 0.75, accuracy: 0.001)
        XCTAssertEqual(levels.right, levels.left, "mono shows on both sides")
    }

    func testUnsigned8AsIn8BitWAV() throws {
        let meter = try XCTUnwrap(LevelMeter(format: format(bits: 8, bytes: 1, flags: kAudioFormatFlagIsPacked)))
        let samples = [UInt8](repeating: 128, count: 2_000) // silence is 128
        samples.withUnsafeBytes { meter.measure($0.baseAddress!, frames: 1_000, startFrame: 0) }

        XCTAssertEqual(meter.levels(at: 0, window: window), .silence)
    }

    func testLevelsFollowTheStreamFrames() throws {
        let meter = try XCTUnwrap(LevelMeter(format: format(bits: 16, bytes: 2, flags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked)))
        let loud = [Int16](repeating: 32_767, count: 4_410 * 2)
        let quiet = [Int16](repeating: 0, count: 44_100 * 2)
        // One second of silence, then loud
        quiet.withUnsafeBytes { meter.measure($0.baseAddress!, frames: 44_100, startFrame: 0) }
        loud.withUnsafeBytes { meter.measure($0.baseAddress!, frames: 4_410, startFrame: 44_100) }

        XCTAssertEqual(try XCTUnwrap(meter.levels(at: 22_050, window: window)).left, 0, "the silent part reads silent")
        XCTAssertEqual(try XCTUnwrap(meter.levels(at: 47_000, window: window)).left, 1, accuracy: 0.001)
        XCTAssertNil(meter.levels(at: 200_000, window: window), "nothing was decoded that far yet")
    }

    func testASeekStartsAgainFromTheNewFrame() throws {
        let meter = try XCTUnwrap(LevelMeter(format: format(bits: 16, bytes: 2, flags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked)))
        let loud = [Int16](repeating: 32_767, count: 4_410 * 2)
        loud.withUnsafeBytes { meter.measure($0.baseAddress!, frames: 4_410, startFrame: 0) }
        let quiet = [Int16](repeating: 0, count: 4_410 * 2)
        quiet.withUnsafeBytes { meter.measure($0.baseAddress!, frames: 4_410, startFrame: 441_000) }

        XCTAssertEqual(try XCTUnwrap(meter.levels(at: 443_000, window: window)).left, 0, "after the seek only the new audio counts")
    }

    func testANonInterleavedFormatIsNotMeasured() {
        let flags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved
        XCTAssertNil(LevelMeter(format: format(bits: 32, bytes: 4, flags: flags)))
    }

    // MARK: - Through the decoder

    func testTheDecoderMeasuresOnlyWhileMeteringIsOn() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LevelMeterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        for enabled in [false, true] {
            let fixture = try AudioFixtureFactory.make(.wav, sampleRate: 44_100, bitDepth: 16, in: directory)
            var file: ExtAudioFileRef?
            XCTAssertEqual(ExtAudioFileOpenURL(fixture.url as CFURL, &file), noErr)
            let opened = try XCTUnwrap(file)
            defer { ExtAudioFileDispose(opened) }
            var client = AudioFixtureFactory.pcmFormat(sampleRate: 44_100, bitDepth: 16, channels: fixture.channels, bigEndian: false)
            XCTAssertEqual(ExtAudioFileSetProperty(opened, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client), noErr)

            let meter = try XCTUnwrap(LevelMeter(format: client))
            let metering = AtomicInt64(enabled ? 1 : 0)
            let ring = try XCTUnwrap(RingBuffer(capacity: 1 << 20))
            let decoder = StreamDecoder(file: opened, format: client, ring: ring, endOfStream: AtomicInt64(0), levelMeter: meter, metering: metering)
            decoder.prefill()

            let levels = meter.levels(at: 0, window: window)
            if enabled {
                // The fixture is noise across the whole range: its RMS is about 0.58
                XCTAssertEqual(try XCTUnwrap(levels).left, 0.58, accuracy: 0.1)
            } else {
                XCTAssertNil(levels, "off, nothing is measured")
            }
        }
    }
}
