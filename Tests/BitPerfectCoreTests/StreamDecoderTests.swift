import XCTest
import AudioToolbox
@testable import BitPerfectCore

/// The decoder thread must deliver every sample of the file, in order and unchanged,
/// through a ring buffer small enough to wrap many times.
final class StreamDecoderTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StreamDecoderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory = directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    func testWAV24IsDeliveredBitExact() throws {
        try assertDeliveredBitExact(.wav, sampleRate: 96_000, bitDepth: 24)
    }

    func testFLAC24IsDeliveredBitExact() throws {
        do {
            try assertDeliveredBitExact(.flac, sampleRate: 192_000, bitDepth: 24)
        } catch let error as AudioFixtureError {
            throw XCTSkip("FLAC encoding is not available on this system: \(error)")
        }
    }

    func testALAC16IsDeliveredBitExact() throws {
        try assertDeliveredBitExact(.alac, sampleRate: 44_100, bitDepth: 16)
    }

    func testEndOfStreamIsSetAndTheBufferDrains() throws {
        let fixture = try AudioFixtureFactory.make(.wav, sampleRate: 44_100, bitDepth: 16, in: directory)
        let (file, client) = try open(fixture, clientBitDepth: 16)
        defer { ExtAudioFileDispose(file) }

        let ring = try XCTUnwrap(RingBuffer(capacity: 1 << 20))
        let endOfStream = AtomicInt64(0)
        let decoder = StreamDecoder(file: file, format: client, ring: ring, endOfStream: endOfStream)
        decoder.prefill()

        XCTAssertEqual(endOfStream.value, 1, "a short file fits in the buffer, so prefill reaches the end")
        XCTAssertEqual(ring.readable, fixture.samples.count * Int(client.mBytesPerFrame) / fixture.channels)
    }

    /// A seek stops the decoder, empties the buffer and prefills again before output
    /// restarts. That prefill must decode, or the first callbacks after a seek run dry.
    func testPrefillAfterStopDecodesAgain() throws {
        let fixture = try AudioFixtureFactory.make(.wav, sampleRate: 44_100, bitDepth: 16, in: directory)
        let (file, client) = try open(fixture, clientBitDepth: 32)
        defer { ExtAudioFileDispose(file) }

        let bytesPerFrame = Int(client.mBytesPerFrame)
        let ring = try XCTUnwrap(RingBuffer(capacity: 1024 * bytesPerFrame))
        let endOfStream = AtomicInt64(0)
        let decoder = StreamDecoder(file: file, format: client, ring: ring, endOfStream: endOfStream)
        decoder.prefill(frames: 256)
        decoder.start()
        decoder.stop()

        // What a seek does: drop what was decoded ahead, move the file, prefill
        ring.reset()
        XCTAssertEqual(ExtAudioFileSeek(file, 0), noErr)
        decoder.prefill(frames: 256)

        XCTAssertEqual(ring.readable, 256 * bytesPerFrame, "the prefill after a stop must decode")
        var received = [Int32](repeating: 0, count: 256 * fixture.channels)
        let bytes = received.withUnsafeMutableBytes { raw in
            ring.read(into: raw.baseAddress!, count: raw.count)
        }
        XCTAssertEqual(bytes, 256 * bytesPerFrame)
        let shift = Int32(32 - 16)
        XCTAssertEqual(received, fixture.samples.prefix(received.count).map { $0 << shift })
    }

    // MARK: - Helpers

    private func assertDeliveredBitExact(_ container: FixtureContainer, sampleRate: Double, bitDepth: Int) throws {
        let fixture = try AudioFixtureFactory.make(container, sampleRate: sampleRate, bitDepth: bitDepth, in: directory)
        // Read as 32-bit words so the comparison needs no unpacking
        let (file, client) = try open(fixture, clientBitDepth: 32)
        defer { ExtAudioFileDispose(file) }

        let bytesPerFrame = Int(client.mBytesPerFrame)
        // A few hundred frames: the file is many times larger, so the buffer wraps
        let ring = try XCTUnwrap(RingBuffer(capacity: 300 * bytesPerFrame))
        let endOfStream = AtomicInt64(0)
        let decoder = StreamDecoder(file: file, format: client, ring: ring, endOfStream: endOfStream)
        decoder.prefill()
        decoder.start()
        defer { decoder.stop() }

        var received = [Int32]()
        received.reserveCapacity(fixture.samples.count)
        var chunk = [Int32](repeating: 0, count: 128 * fixture.channels)
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            let bytes = chunk.withUnsafeMutableBytes { raw in
                ring.read(into: raw.baseAddress!, count: raw.count)
            }
            received.append(contentsOf: chunk[0..<(bytes / 4)])
            if bytes == 0 {
                if endOfStream.value == 1 && ring.readable == 0 { break }
                usleep(100)
            }
        }

        let shift = Int32(32 - bitDepth)
        let expected = fixture.samples.map { $0 << shift }
        XCTAssertEqual(received.count, expected.count, "sample count")
        if let index = zip(received, expected).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset {
            XCTFail("first mismatch at sample \(index): got \(received[index]), expected \(expected[index])")
        }
    }

    private func open(_ fixture: AudioFixture, clientBitDepth: Int) throws -> (ExtAudioFileRef, AudioStreamBasicDescription) {
        var fileRef: ExtAudioFileRef?
        var status = ExtAudioFileOpenURL(fixture.url as CFURL, &fileRef)
        guard status == noErr, let file = fileRef else {
            throw AudioFixtureError.osStatus("ExtAudioFileOpenURL", status)
        }
        var client = AudioFixtureFactory.pcmFormat(
            sampleRate: fixture.sampleRate,
            bitDepth: clientBitDepth,
            channels: fixture.channels,
            bigEndian: false
        )
        status = ExtAudioFileSetProperty(
            file,
            kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &client
        )
        guard status == noErr else {
            ExtAudioFileDispose(file)
            throw AudioFixtureError.osStatus("ExtAudioFileSetProperty(ClientDataFormat)", status)
        }
        return (file, client)
    }
}
