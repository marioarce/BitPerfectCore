import Foundation
import AVFoundation

/// Detects audio file formats.
public final class FormatDetector {
    
    public init() {}
    
    /// Detects the format of an audio file.
    public func detectFormat(url: URL) -> AudioFormatType {
        let ext = url.pathExtension.lowercased()
        
        switch ext {
        case "wav":
            return .wav
        case "aiff", "aif":
            return .aiff
        case "flac":
            return .flac
        case "m4a":
            return detectM4AFormat(url: url)
        case "mp3":
            return .mp3
        case "aac":
            return .aac
        default:
            return .unknown
        }
    }
    
    /// Detects if an M4A file is ALAC or AAC.
    private func detectM4AFormat(url: URL) -> AudioFormatType {
        guard let file = try? AVAudioFile(forReading: url) else {
            return .unknown
        }
        
        let formatID = file.fileFormat.streamDescription.pointee.mFormatID
        
        if formatID == kAudioFormatAppleLossless {
            return .alac
        } else {
            return .aac
        }
    }
    
    /// Returns true if the format is supported for bit-perfect playback.
    public func isSupported(format: AudioFormatType) -> Bool {
        format.isLossless
    }
    
    /// Returns the appropriate decoder for the format.
    public func decoder(for format: AudioFormatType) -> FormatDecoder? {
        switch format {
        case .wav, .aiff:
            return PCMDecoder()
        case .flac:
            return FLACDecoder()
        case .alac:
            return ALACDecoder()
        default:
            return nil
        }
    }
}
