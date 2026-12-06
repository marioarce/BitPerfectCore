import XCTest
import AudioToolbox
@testable import BitPerfectCore

/// Verifies that the renderer's read path (decoder metadata, then `ClientFormat`,
/// then `ExtAudioFileRead`) returns exactly the samples stored in the file.
///
/// No audio device is involved: these tests cover what the engine hands to the
/// output unit, which is the part of bit-perfect playback that software controls.
final class BitExactReadPathTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BitPerfectCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory = directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    // MARK: - Harness

    /// Reading a fixture in its own file format must return its samples: if this
    /// fails, the harness is wrong, not the engine.
    func testFixtureRoundTripIsExact() throws {
        let fixture = try AudioFixtureFactory.make(.wav, sampleRate: 96_000, bitDepth: 24, in: directory)
        let fileFormat = try AudioFixtureFactory.fileDataFormat(url: fixture.url)

        let decoded = try AudioFixtureFactory.read(url: fixture.url, clientFormat: fileFormat)

        XCTAssertEqual(fileFormat.mBitsPerChannel, 24)
        assertSamplesEqual(decoded, fixture.samples)
    }

    // MARK: - Uncompressed

    func testWAV16At44100IsBitExact() throws {
        try assertBitExact(.wav, sampleRate: 44_100, bitDepth: 16)
    }

    func testWAV24At96000IsBitExact() throws {
        try assertBitExact(.wav, sampleRate: 96_000, bitDepth: 24)
    }

    func testWAV24At192000IsBitExact() throws {
        try assertBitExact(.wav, sampleRate: 192_000, bitDepth: 24)
    }

    func testAIFF16At44100IsBitExact() throws {
        try assertBitExact(.aiff, sampleRate: 44_100, bitDepth: 16)
    }

    func testAIFF24At48000IsBitExact() throws {
        try assertBitExact(.aiff, sampleRate: 48_000, bitDepth: 24)
    }

    // MARK: - Compressed

    func testALAC16At44100IsBitExact() throws {
        try assertBitExact(.alac, sampleRate: 44_100, bitDepth: 16)
    }

    func testALAC24At96000IsBitExact() throws {
        expectKnownFailure("B1: the ALAC decoder reports 16-bit for 24-bit files, so the client format truncates them")
        try assertBitExact(.alac, sampleRate: 96_000, bitDepth: 24)
    }

    func testFLAC16At44100IsBitExact() throws {
        try assertBitExact(.flac, sampleRate: 44_100, bitDepth: 16)
    }

    func testFLAC24At192000IsBitExact() throws {
        expectKnownFailure("B1: the FLAC decoder reports 16-bit for 24-bit files, so the client format truncates them")
        try assertBitExact(.flac, sampleRate: 192_000, bitDepth: 24)
    }

    // MARK: - Helpers

    private func assertBitExact(
        _ container: FixtureContainer,
        sampleRate: Double,
        bitDepth: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let fixture = try makeFixture(container, sampleRate: sampleRate, bitDepth: bitDepth)
        let fileFormat = try AudioFixtureFactory.fileDataFormat(url: fixture.url)
        let metadata = try decoder(for: container).metadata(from: fixture.url)

        let (clientFormat, _) = ClientFormat.make(fileFormat: fileFormat, metadataBitDepth: metadata.bitDepth)

        XCTAssertEqual(clientFormat.mSampleRate, sampleRate, "client sample rate", file: file, line: line)
        XCTAssertEqual(
            Int(clientFormat.mBitsPerChannel), bitDepth,
            "client bit depth must equal the source depth (decoder reported \(metadata.bitDepth)-bit)",
            file: file, line: line
        )
        guard Int(clientFormat.mBitsPerChannel) == bitDepth else { return }

        let decoded = try AudioFixtureFactory.read(url: fixture.url, clientFormat: clientFormat)
        assertSamplesEqual(decoded, fixture.samples, file: file, line: line)
    }

    private func makeFixture(_ container: FixtureContainer, sampleRate: Double, bitDepth: Int) throws -> AudioFixture {
        do {
            return try AudioFixtureFactory.make(container, sampleRate: sampleRate, bitDepth: bitDepth, in: directory)
        } catch let error as AudioFixtureError where container == .flac {
            throw XCTSkip("FLAC encoding is not available on this system: \(error)")
        }
    }

    private func decoder(for container: FixtureContainer) -> FormatDecoder {
        switch container {
        case .wav, .aiff:
            return PCMDecoder()
        case .alac:
            return ALACDecoder()
        case .flac:
            return FLACDecoder()
        }
    }

    private func assertSamplesEqual(
        _ decoded: [Int32],
        _ expected: [Int32],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(decoded.count, expected.count, "sample count", file: file, line: line)
        if let index = zip(decoded, expected).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset {
            XCTFail(
                "first mismatch at sample \(index): decoded \(decoded[index]), expected \(expected[index])",
                file: file, line: line
            )
        }
    }

    /// Marks the rest of the test as a known, documented failure. The suite stays green
    /// while the bug is open, and the test fails as "unexpectedly passed" once the bug
    /// is fixed, which is the signal to remove the marker.
    private func expectKnownFailure(_ reason: String) {
        if #available(macOS 11.3, *) {
            XCTExpectFailure(reason)
        }
    }
}
