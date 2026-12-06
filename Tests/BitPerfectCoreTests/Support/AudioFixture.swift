import Foundation
import AudioToolbox

/// Container and codec of a synthetic test file.
enum FixtureContainer: String {
    case wav
    case aiff
    case alac
    case flac
}

/// A synthetic audio file written for a test, with the exact samples it contains.
struct AudioFixture {
    let url: URL
    let container: FixtureContainer
    let sampleRate: Double
    let bitDepth: Int
    let channels: Int
    /// Interleaved source samples, each a signed integer in the range of `bitDepth`.
    let samples: [Int32]
}

enum AudioFixtureError: Error, CustomStringConvertible {
    case osStatus(String, OSStatus)

    var description: String {
        switch self {
        case let .osStatus(call, status):
            return "\(call) failed with OSStatus \(status)"
        }
    }
}

/// Writes and reads synthetic audio files through ExtAudioFile.
///
/// The samples are deterministic pseudo-random values that use every bit of the
/// requested depth, including the extremes, so any truncation, dither or
/// conversion shows up as a mismatch.
enum AudioFixtureFactory {

    // MARK: - Samples

    static func samples(frames: Int, channels: Int, bitDepth: Int, seed: UInt64 = 0x5EED) -> [Int32] {
        precondition(bitDepth >= 8 && bitDepth <= 24, "fixtures use 8 to 24-bit depths")
        let count = frames * channels
        precondition(count >= 2)
        let half = Int64(1) << (bitDepth - 1)
        var state = seed &+ UInt64(bitDepth)
        var result = [Int32]()
        result.reserveCapacity(count)
        for _ in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let random = Int64(bitPattern: state >> 11)
            result.append(Int32((random % (2 * half)) - half))
        }
        result[0] = Int32(-half)
        result[1] = Int32(half - 1)
        return result
    }

    // MARK: - Writing

    static func make(
        _ container: FixtureContainer,
        sampleRate: Double,
        bitDepth: Int,
        channels: Int = 2,
        frames: Int = 8192,
        silent: Bool = false,
        seed: UInt64 = 0x5EED,
        name: String? = nil,
        in directory: URL
    ) throws -> AudioFixture {
        // Silence is for tests that play through real hardware: noise at full scale is loud
        let samples = silent
            ? [Int32](repeating: 0, count: frames * channels)
            : self.samples(frames: frames, channels: channels, bitDepth: bitDepth, seed: seed)

        let fileExtension: String
        let fileType: AudioFileTypeID
        var fileFormat: AudioStreamBasicDescription
        switch container {
        case .wav:
            fileExtension = "wav"
            fileType = kAudioFileWAVEType
            fileFormat = pcmFormat(sampleRate: sampleRate, bitDepth: bitDepth, channels: channels, bigEndian: false)
        case .aiff:
            fileExtension = "aiff"
            fileType = kAudioFileAIFFType
            fileFormat = pcmFormat(sampleRate: sampleRate, bitDepth: bitDepth, channels: channels, bigEndian: true)
        case .alac:
            fileExtension = "m4a"
            fileType = kAudioFileM4AType
            fileFormat = try losslessFormat(kAudioFormatAppleLossless, sampleRate: sampleRate, bitDepth: bitDepth, channels: channels)
        case .flac:
            fileExtension = "flac"
            fileType = kAudioFileFLACType
            fileFormat = try losslessFormat(kAudioFormatFLAC, sampleRate: sampleRate, bitDepth: bitDepth, channels: channels)
        }

        // A name keeps several files of the same format apart in one directory
        let baseName = name ?? "\(container.rawValue)-\(bitDepth)bit-\(Int(sampleRate))Hz"
        let url = directory.appendingPathComponent("\(baseName).\(fileExtension)")

        var fileRef: ExtAudioFileRef?
        var status = ExtAudioFileCreateWithURL(
            url as CFURL,
            fileType,
            &fileFormat,
            nil,
            AudioFileFlags.eraseFile.rawValue,
            &fileRef
        )
        guard status == noErr, let file = fileRef else {
            throw AudioFixtureError.osStatus("ExtAudioFileCreateWithURL(\(container.rawValue))", status)
        }
        defer { ExtAudioFileDispose(file) }

        // Write 32-bit integers with the sample in the top bits: reducing them to the
        // file's depth only drops zero bits, so the file holds exactly `samples`.
        var clientFormat = pcmFormat(sampleRate: sampleRate, bitDepth: 32, channels: channels, bigEndian: false)
        status = ExtAudioFileSetProperty(
            file,
            kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &clientFormat
        )
        guard status == noErr else {
            throw AudioFixtureError.osStatus("ExtAudioFileSetProperty(ClientDataFormat)", status)
        }

        let shift = Int32(32 - bitDepth)
        var shifted = samples.map { $0 << shift }
        let frameCount = UInt32(samples.count / channels)
        try shifted.withUnsafeMutableBytes { raw in
            var bufferList = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: UInt32(channels),
                    mDataByteSize: UInt32(raw.count),
                    mData: raw.baseAddress
                )
            )
            let writeStatus = ExtAudioFileWrite(file, frameCount, &bufferList)
            guard writeStatus == noErr else {
                throw AudioFixtureError.osStatus("ExtAudioFileWrite", writeStatus)
            }
        }

        return AudioFixture(
            url: url,
            container: container,
            sampleRate: sampleRate,
            bitDepth: bitDepth,
            channels: channels,
            samples: samples
        )
    }

    // MARK: - Reading

    /// The file's data format, as the renderer reads it.
    static func fileDataFormat(url: URL) throws -> AudioStreamBasicDescription {
        let file = try open(url)
        defer { ExtAudioFileDispose(file) }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &format)
        guard status == noErr else {
            throw AudioFixtureError.osStatus("ExtAudioFileGetProperty(FileDataFormat)", status)
        }
        return format
    }

    /// Reads the whole file through ExtAudioFile in `clientFormat`, the same way the
    /// renderer does, and returns the interleaved samples as signed integers at the
    /// client's bit depth.
    ///
    /// `clientFormat` must be packed signed-integer PCM of 2, 3 or 4 bytes per sample.
    static func read(url: URL, clientFormat: AudioStreamBasicDescription) throws -> [Int32] {
        let file = try open(url)
        defer { ExtAudioFileDispose(file) }

        var client = clientFormat
        let status = ExtAudioFileSetProperty(
            file,
            kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &client
        )
        guard status == noErr else {
            throw AudioFixtureError.osStatus("ExtAudioFileSetProperty(ClientDataFormat)", status)
        }

        let channels = Int(client.mChannelsPerFrame)
        let bytesPerFrame = Int(client.mBytesPerFrame)
        let bytesPerSample = bytesPerFrame / channels
        let bigEndian = (client.mFormatFlags & kAudioFormatFlagIsBigEndian) != 0

        let chunkFrames = 4096
        var buffer = [UInt8](repeating: 0, count: chunkFrames * bytesPerFrame)
        var result = [Int32]()

        while true {
            var frames = UInt32(chunkFrames)
            let readStatus: OSStatus = buffer.withUnsafeMutableBytes { raw in
                var bufferList = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(
                        mNumberChannels: UInt32(channels),
                        mDataByteSize: UInt32(raw.count),
                        mData: raw.baseAddress
                    )
                )
                return ExtAudioFileRead(file, &frames, &bufferList)
            }
            guard readStatus == noErr else {
                throw AudioFixtureError.osStatus("ExtAudioFileRead", readStatus)
            }
            if frames == 0 { break }

            for index in 0..<(Int(frames) * channels) {
                result.append(
                    decodeSample(buffer, offset: index * bytesPerSample, bytes: bytesPerSample, bigEndian: bigEndian)
                )
            }
        }
        return result
    }

    // MARK: - Helpers

    static func pcmFormat(sampleRate: Double, bitDepth: Int, channels: Int, bigEndian: Bool) -> AudioStreamBasicDescription {
        let bytesPerFrame = UInt32((bitDepth + 7) / 8 * channels)
        var flags: AudioFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
        if bigEndian {
            flags |= kAudioFormatFlagIsBigEndian
        }
        return AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: flags,
            mBytesPerPacket: bytesPerFrame,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: UInt32(bitDepth),
            mReserved: 0
        )
    }

    private static func losslessFormat(
        _ formatID: AudioFormatID,
        sampleRate: Double,
        bitDepth: Int,
        channels: Int
    ) throws -> AudioStreamBasicDescription {
        var format = AudioStreamBasicDescription()
        format.mFormatID = formatID
        format.mSampleRate = sampleRate
        format.mChannelsPerFrame = UInt32(channels)
        switch bitDepth {
        case 16:
            format.mFormatFlags = AudioFormatFlags(kAppleLosslessFormatFlag_16BitSourceData)
        case 20:
            format.mFormatFlags = AudioFormatFlags(kAppleLosslessFormatFlag_20BitSourceData)
        default:
            format.mFormatFlags = AudioFormatFlags(kAppleLosslessFormatFlag_24BitSourceData)
        }

        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 0, nil, &size, &format)
        guard status == noErr else {
            throw AudioFixtureError.osStatus("AudioFormatGetProperty(FormatInfo)", status)
        }
        return format
    }

    private static func open(_ url: URL) throws -> ExtAudioFileRef {
        var fileRef: ExtAudioFileRef?
        let status = ExtAudioFileOpenURL(url as CFURL, &fileRef)
        guard status == noErr, let file = fileRef else {
            throw AudioFixtureError.osStatus("ExtAudioFileOpenURL", status)
        }
        return file
    }

    private static func decodeSample(_ data: [UInt8], offset: Int, bytes count: Int, bigEndian: Bool) -> Int32 {
        var value: UInt32 = 0
        for position in 0..<count {
            let byte = bigEndian ? data[offset + position] : data[offset + count - 1 - position]
            value = (value << 8) | UInt32(byte)
        }
        let shift = UInt32(32 - count * 8)
        return Int32(bitPattern: value << shift) >> Int32(shift)
    }
}
