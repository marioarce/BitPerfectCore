import XCTest
import AudioToolbox
@testable import BitPerfectCore

final class ClientFormatTests: XCTestCase {

    func testLinearPCMUsesTheFileFormatUnchanged() {
        let fileFormat = AudioFixtureFactory.pcmFormat(sampleRate: 96_000, bitDepth: 24, channels: 2, bigEndian: true)

        let (client, source) = ClientFormat.make(fileFormat: fileFormat, metadataBitDepth: 16)

        XCTAssertEqual(source, .fileFormat)
        XCTAssertEqual(client.mSampleRate, 96_000)
        XCTAssertEqual(client.mBitsPerChannel, 24)
        XCTAssertEqual(client.mBytesPerFrame, 6)
        XCTAssertEqual(client.mFormatFlags, fileFormat.mFormatFlags)
    }

    func testCompressedUsesMetadataWhenTheFormatHasNoDepth() {
        let (client, source) = ClientFormat.make(fileFormat: compressedFormat(bitsPerChannel: 0), metadataBitDepth: 24)

        XCTAssertEqual(source, .metadata)
        XCTAssertEqual(client.mFormatID, kAudioFormatLinearPCM)
        XCTAssertEqual(client.mBitsPerChannel, 24)
        XCTAssertEqual(client.mBytesPerFrame, 6)
        XCTAssertEqual(client.mBytesPerPacket, 6)
        XCTAssertEqual(client.mFramesPerPacket, 1)
    }

    func testCompressedUsesTheFormatFlagsBeforeMetadata() {
        var format = compressedFormat(bitsPerChannel: 0)
        format.mFormatFlags = AudioFormatFlags(kAppleLosslessFormatFlag_24BitSourceData)
        let (client, source) = ClientFormat.make(fileFormat: format, metadataBitDepth: 16)

        XCTAssertEqual(source, .formatFlags)
        XCTAssertEqual(client.mBitsPerChannel, 24)
        XCTAssertEqual(client.mBytesPerFrame, 6)
    }

    func testCompressedFallsBackToFileBitsPerChannel() {
        let (client, source) = ClientFormat.make(fileFormat: compressedFormat(bitsPerChannel: 20), metadataBitDepth: 16)

        XCTAssertEqual(source, .fileBitsPerChannel)
        XCTAssertEqual(client.mBitsPerChannel, 20)
        XCTAssertEqual(client.mBytesPerFrame, 6)
    }

    func testCompressedWithUnknownDepthUsesTheDefault() {
        let (client, source) = ClientFormat.make(fileFormat: compressedFormat(bitsPerChannel: 0), metadataBitDepth: nil)

        XCTAssertEqual(source, .defaultForCompressed)
        XCTAssertEqual(client.mBitsPerChannel, 32, "an unknown depth is decoded without truncation")
    }

    // MARK: - Gapless

    func testTheSameFormatInAnotherContainerCanFollow() {
        var flac24 = compressedFormat(bitsPerChannel: 0)
        flac24.mFormatID = kAudioFormatFLAC
        flac24.mFormatFlags = AudioFormatFlags(kAppleLosslessFormatFlag_24BitSourceData)
        let aiff24 = AudioFixtureFactory.pcmFormat(sampleRate: 96_000, bitDepth: 24, channels: 2, bigEndian: true)
        let wav24 = AudioFixtureFactory.pcmFormat(sampleRate: 96_000, bitDepth: 24, channels: 2, bigEndian: false)

        XCTAssertTrue(ClientFormat.canFollow(wav24, current: flac24))
        XCTAssertTrue(ClientFormat.canFollow(aiff24, current: wav24), "byte order is converted without loss")
    }

    func testAnotherSampleRateCannotFollow() {
        let wav44 = AudioFixtureFactory.pcmFormat(sampleRate: 44_100, bitDepth: 16, channels: 2, bigEndian: false)
        let wav96 = AudioFixtureFactory.pcmFormat(sampleRate: 96_000, bitDepth: 16, channels: 2, bigEndian: false)

        XCTAssertFalse(ClientFormat.canFollow(wav96, current: wav44))
        XCTAssertFalse(ClientFormat.canFollow(wav44, current: wav96), "not even the same family")
    }

    func testAnotherBitDepthCannotFollow() {
        let wav16 = AudioFixtureFactory.pcmFormat(sampleRate: 44_100, bitDepth: 16, channels: 2, bigEndian: false)
        let wav24 = AudioFixtureFactory.pcmFormat(sampleRate: 44_100, bitDepth: 24, channels: 2, bigEndian: false)

        XCTAssertFalse(ClientFormat.canFollow(wav24, current: wav16), "24-bit would be cut to 16")
        XCTAssertFalse(ClientFormat.canFollow(wav16, current: wav24), "the device would run at a depth the file does not have")
    }

    func testAnotherChannelCountCannotFollow() {
        let stereo = AudioFixtureFactory.pcmFormat(sampleRate: 48_000, bitDepth: 24, channels: 2, bigEndian: false)
        let mono = AudioFixtureFactory.pcmFormat(sampleRate: 48_000, bitDepth: 24, channels: 1, bigEndian: false)

        XCTAssertFalse(ClientFormat.canFollow(mono, current: stereo))
    }

    func testFloatCannotFollowIntegerOfTheSameWidth() {
        let integer32 = AudioFixtureFactory.pcmFormat(sampleRate: 48_000, bitDepth: 32, channels: 2, bigEndian: false)
        var float32 = integer32
        float32.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked

        XCTAssertFalse(ClientFormat.canFollow(float32, current: integer32))
    }

    func testTheMetadataDepthDecidesForACompressedFileWithoutOne() {
        let unknown = compressedFormat(bitsPerChannel: 0)
        let wav24 = AudioFixtureFactory.pcmFormat(sampleRate: 96_000, bitDepth: 24, channels: 2, bigEndian: false)

        XCTAssertTrue(ClientFormat.canFollow(unknown, nextMetadataBitDepth: 24, current: wav24))
        XCTAssertFalse(ClientFormat.canFollow(unknown, nextMetadataBitDepth: 16, current: wav24))
    }

    private func compressedFormat(bitsPerChannel: UInt32) -> AudioStreamBasicDescription {
        var format = AudioStreamBasicDescription()
        format.mFormatID = kAudioFormatAppleLossless
        format.mSampleRate = 96_000
        format.mChannelsPerFrame = 2
        format.mFramesPerPacket = 4096
        format.mBitsPerChannel = bitsPerChannel
        return format
    }
}
