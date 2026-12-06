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
