import Foundation
import AVFoundation

/// Decoder for uncompressed PCM formats (WAV, AIFF).
public final class PCMDecoder: FormatDecoder {
    
    public init() {}
    
    public func canDecode(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "wav" || ext == "aiff" || ext == "aif"
    }
    
    public func decode(url: URL) throws -> AVAudioFile {
        return try AVAudioFile(forReading: url)
    }
    
    public func metadata(from url: URL) throws -> AudioMetadata {
        let file = try AVAudioFile(forReading: url)
        let format = file.fileFormat
        
        let duration = Double(file.length) / format.sampleRate
        let bitDepth = Int(format.streamDescription.pointee.mBitsPerChannel)
        let channels = Int(format.channelCount)
        
        let formatType: String
        let ext = url.pathExtension.lowercased()
        if ext == "wav" {
            formatType = "WAV"
        } else {
            formatType = "AIFF"
        }
        
        return AudioMetadata(
            duration: duration,
            sampleRate: format.sampleRate,
            bitDepth: bitDepth,
            channels: channels,
            format: formatType
        )
    }
}
