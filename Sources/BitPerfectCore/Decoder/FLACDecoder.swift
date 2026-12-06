import Foundation
import AVFoundation

/// Decoder for FLAC (Free Lossless Audio Codec) format.
public final class FLACDecoder: FormatDecoder {
    
    public init() {}
    
    public func canDecode(url: URL) -> Bool {
        url.pathExtension.lowercased() == "flac"
    }
    
    public func decode(url: URL) throws -> AVAudioFile {
        return try AVAudioFile(forReading: url)
    }
    
    public func metadata(from url: URL) throws -> AudioMetadata {
        let file = try AVAudioFile(forReading: url)
        let format = file.fileFormat
        
        let duration = Double(file.length) / format.sampleRate
        // ALAC and FLAC carry the source depth in the format flags; 0 means unknown
        let bitDepth = SourceBitDepth.of(format.streamDescription.pointee) ?? 0
        let channels = Int(format.channelCount)
        
        var title: String?
        var artist: String?
        var album: String?
        var genre: String?
        var year: Int?
        var trackNumber: Int?
        var artwork: Data?
        
        if let asset = AVURLAsset(url: url) as AVURLAsset? {
            // For FLAC files, we need to check both commonMetadata and all metadata
            // Vorbis comments are often in the full metadata array, not commonMetadata
            
            // First try commonMetadata (for compatibility)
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
                case "type":
                    genre = value
                case "creationDate":
                    if let yearInt = Int(value.prefix(4)) {
                        year = yearInt
                    }
                default:
                    break
                }
            }
            
            // Then try full metadata array for Vorbis comments
            for item in asset.metadata {
                // Handle Vorbis comments (keySpace is often .unknown for FLAC)
                if let key = item.key as? String,
                   let value = item.stringValue {
                    let normalizedKey = key.lowercased()
                    
                    switch normalizedKey {
                    case "title":
                        title = value
                    case "artist":
                        artist = value
                    case "album":
                        album = value
                    case "genre":
                        genre = value
                    case "date":
                        if let yearInt = Int(value.prefix(4)) {
                            year = yearInt
                        }
                    case "tracknumber":
                        trackNumber = Int(value)
                    default:
                        break
                    }
                }
                
                // Extract artwork from metadata
                if let artworkKey = item.key as? String,
                   artworkKey.lowercased() == "metadata_block_picture",
                   let imageData = item.dataValue {
                    artwork = imageData
                }
            }
            
            // Also try common artwork extraction methods
            if artwork == nil {
                let artworkItems = AVMetadataItem.metadataItems(from: asset.commonMetadata, withKey: AVMetadataKey.commonKeyArtwork, keySpace: .common)
                if let artworkItem = artworkItems.first,
                   let imageData = artworkItem.dataValue {
                    artwork = imageData
                }
            }
            
            if artwork == nil {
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
            genre: genre,
            year: year,
            trackNumber: trackNumber,
            artwork: artwork,
            duration: duration,
            sampleRate: format.sampleRate,
            bitDepth: bitDepth,
            channels: channels,
            format: "FLAC"
        )
    }
}
