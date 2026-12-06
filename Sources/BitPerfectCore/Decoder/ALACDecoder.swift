import Foundation
import AVFoundation

/// Decoder for ALAC (Apple Lossless Audio Codec) format.
public final class ALACDecoder: FormatDecoder {
    
    public init() {}
    
    public func canDecode(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard ext == "m4a" else { return false }
        
        guard let file = try? AVAudioFile(forReading: url) else { return false }
        let formatID = file.fileFormat.streamDescription.pointee.mFormatID
        
        return formatID == kAudioFormatAppleLossless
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
        var albumArtist: String?
        var genre: String?
        var year: Int?
        let trackNumber: Int? = nil
        var artwork: Data?
        
        let asset = AVURLAsset(url: url)
        
        for item in asset.commonMetadata {
            guard let key = item.commonKey?.rawValue else { continue }
            
            switch key {
            case "title":
                title = item.stringValue
            case "artist":
                artist = item.stringValue
            case "albumName":
                album = item.stringValue
            case "type":
                genre = item.stringValue
            case "creationDate":
                if let value = item.stringValue, let yearInt = Int(value.prefix(4)) {
                    year = yearInt
                }
            case "artwork":
                artwork = item.dataValue
            default:
                break
            }
        }
        
        for format in asset.availableMetadataFormats {
            let metadata = asset.metadata(forFormat: format)
            
            for item in metadata {
                if let key = item.commonKey?.rawValue {
                    if key == "albumArtist" {
                        albumArtist = item.stringValue
                    }
                }
            }
        }
        
        return AudioMetadata(
            title: title,
            artist: artist,
            album: album,
            albumArtist: albumArtist,
            genre: genre,
            year: year,
            trackNumber: trackNumber,
            artwork: artwork,
            duration: duration,
            sampleRate: format.sampleRate,
            bitDepth: bitDepth,
            channels: channels,
            format: "ALAC"
        )
    }
}
