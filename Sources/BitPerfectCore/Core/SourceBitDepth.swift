import Foundation
import AudioToolbox

/// The real bit depth of the samples stored in a file.
public enum SourceBitDepth {

    /// Returns the source bit depth of a file's data format, or nil when it cannot be told.
    ///
    /// Linear PCM carries it in `mBitsPerChannel`. ALAC and FLAC report 0 there and carry
    /// the depth of the original samples in their format flags instead (the
    /// `kAppleLosslessFormatFlag_*BitSourceData` values, which Core Audio also uses for FLAC).
    /// Lossy formats have no source bit depth.
    public static func of(_ fileFormat: AudioStreamBasicDescription) -> Int? {
        if fileFormat.mBitsPerChannel > 0 {
            return Int(fileFormat.mBitsPerChannel)
        }
        guard fileFormat.mFormatID == kAudioFormatAppleLossless || fileFormat.mFormatID == kAudioFormatFLAC else {
            return nil
        }
        switch fileFormat.mFormatFlags {
        case AudioFormatFlags(kAppleLosslessFormatFlag_16BitSourceData):
            return 16
        case AudioFormatFlags(kAppleLosslessFormatFlag_20BitSourceData):
            return 20
        case AudioFormatFlags(kAppleLosslessFormatFlag_24BitSourceData):
            return 24
        case AudioFormatFlags(kAppleLosslessFormatFlag_32BitSourceData):
            return 32
        default:
            return nil
        }
    }
}
