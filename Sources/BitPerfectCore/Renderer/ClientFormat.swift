import Foundation
import AudioToolbox

/// Chooses the PCM format in which the renderer reads a file through `ExtAudioFile`.
///
/// This is the format handed to the output unit, so it decides whether the samples
/// that reach the device are identical to the ones stored in the file. It is a pure
/// function so it can be tested without an audio device.
public enum ClientFormat {

    /// Where the client bit depth came from.
    public enum BitDepthSource: Equatable {
        /// Uncompressed PCM: the file's own format is used unchanged.
        case fileFormat
        /// Compressed file: `mBitsPerChannel` of the file's data format.
        case fileBitsPerChannel
        /// Compressed lossless file (ALAC, FLAC): the source depth in the format flags.
        case formatFlags
        /// Compressed file: the depth reported by the decoder's metadata.
        case metadata
        /// Compressed file with no known depth: `AudioConstants.defaultCompressedFormatBitDepth`.
        case defaultForCompressed
    }

    /// Builds the client format for a file.
    ///
    /// - Parameters:
    ///   - fileFormat: The file's data format (`kExtAudioFileProperty_FileDataFormat`).
    ///   - metadataBitDepth: The bit depth reported by the decoder, if any.
    /// - Returns: The client format and where its bit depth came from.
    public static func make(
        fileFormat: AudioStreamBasicDescription,
        metadataBitDepth: Int?
    ) -> (format: AudioStreamBasicDescription, bitDepthSource: BitDepthSource) {
        if fileFormat.mFormatID == kAudioFormatLinearPCM {
            return (fileFormat, .fileFormat)
        }

        // The file's own format is the authority. Decoder metadata comes last because
        // decoders used to report 16-bit whenever mBitsPerChannel was 0 (ALAC, FLAC),
        // which truncated 24-bit files.
        let bitDepth: UInt32
        let source: BitDepthSource
        if fileFormat.mBitsPerChannel > 0 {
            bitDepth = fileFormat.mBitsPerChannel
            source = .fileBitsPerChannel
        } else if let flagsDepth = SourceBitDepth.of(fileFormat) {
            bitDepth = UInt32(flagsDepth)
            source = .formatFlags
        } else if let metadataBitDepth = metadataBitDepth, metadataBitDepth > 0 {
            bitDepth = UInt32(metadataBitDepth)
            source = .metadata
        } else {
            bitDepth = AudioConstants.defaultCompressedFormatBitDepth
            source = .defaultForCompressed
        }

        let bytesPerSample = (bitDepth + 7) / 8
        let bytesPerFrame = bytesPerSample * fileFormat.mChannelsPerFrame
        let format = AudioStreamBasicDescription(
            mSampleRate: fileFormat.mSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: bytesPerFrame,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: fileFormat.mChannelsPerFrame,
            mBitsPerChannel: bitDepth,
            mReserved: 0
        )
        return (format, source)
    }

    /// Whether a file can follow another one in the same output stream, with no gap.
    ///
    /// It can when both files read into the same kind of samples: the same sample rate,
    /// channel count and bit depth, both integer or both float. The output then needs no
    /// change, and the next file is read in exactly the format the current one is played
    /// in (byte order and packing are converted without loss). Anything else, for
    /// example 44.1 kHz followed by 96 kHz, or 16-bit followed by 24-bit, needs the
    /// output reconfigured between the two files.
    ///
    /// - Parameters:
    ///   - next: The data format of the file to follow (`kExtAudioFileProperty_FileDataFormat`).
    ///   - nextMetadataBitDepth: Its bit depth as reported by the decoder, if any.
    ///   - current: The data format of the file playing now.
    ///   - currentMetadataBitDepth: Its bit depth as reported by the decoder, if any.
    public static func canFollow(
        _ next: AudioStreamBasicDescription,
        nextMetadataBitDepth: Int? = nil,
        current: AudioStreamBasicDescription,
        currentMetadataBitDepth: Int? = nil
    ) -> Bool {
        let nextFormat = make(fileFormat: next, metadataBitDepth: nextMetadataBitDepth).format
        let currentFormat = make(fileFormat: current, metadataBitDepth: currentMetadataBitDepth).format
        return RatePolicy.ratesMatch(nextFormat.mSampleRate, currentFormat.mSampleRate)
            && nextFormat.mChannelsPerFrame == currentFormat.mChannelsPerFrame
            && nextFormat.mBitsPerChannel == currentFormat.mBitsPerChannel
            && isFloat(nextFormat) == isFloat(currentFormat)
    }

    private static func isFloat(_ format: AudioStreamBasicDescription) -> Bool {
        format.mFormatFlags & kAudioFormatFlagIsFloat != 0
    }
}
