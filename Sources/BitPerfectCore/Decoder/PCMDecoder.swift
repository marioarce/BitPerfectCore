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
        
        var title: String?
        var artist: String?
        var album: String?
        var artwork: Data?
        
        // Extract metadata from WAV/AIFF files
        if let asset = AVURLAsset(url: url) as AVURLAsset? {
            // Extract text metadata
            for item in asset.commonMetadata {
                guard let key = item.commonKey?.rawValue,
                      let value = item.stringValue else { continue }
                
                switch key {
                case "title":
                    title = value
                case "artist":
                    artist = value
                case "albumName":
                    album = value
                default:
                    break
                }
            }
            
            // Extract artwork from metadata
            let artworkItems = AVMetadataItem.metadataItems(from: asset.commonMetadata, withKey: AVMetadataKey.commonKeyArtwork, keySpace: .common)
            if let artworkItem = artworkItems.first,
               let imageData = artworkItem.dataValue {
                artwork = imageData
            } else {
                // Try alternative artwork keys
                let alternativeArtworkItems = AVMetadataItem.metadataItems(from: asset.commonMetadata, withKey: AVMetadataKey("artwork"), keySpace: .common)
                if let artworkItem = alternativeArtworkItems.first,
                   let imageData = artworkItem.dataValue {
                    artwork = imageData
                }
            }
        }
        
        return AudioMetadata(
            title: title,
            artist: artist,
            album: album,
            artwork: artwork,
            duration: duration,
            sampleRate: format.sampleRate,
            bitDepth: bitDepth,
            channels: channels,
            format: formatType
        )
    }
}
