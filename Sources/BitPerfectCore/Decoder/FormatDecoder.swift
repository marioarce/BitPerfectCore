import Foundation
import AVFoundation

/// Protocol for audio format decoders.
public protocol FormatDecoder {
    
    /// Returns true if this decoder can decode the file at the given URL.
    func canDecode(url: URL) -> Bool
    
    /// Decodes the audio file and returns an AVAudioFile.
    func decode(url: URL) throws -> AVAudioFile
    
    /// Extracts metadata from the audio file.
    func metadata(from url: URL) throws -> AudioMetadata
}

/// Audio metadata extracted from files.
public struct AudioMetadata {
    public let title: String?
    public let artist: String?
    public let album: String?
    public let albumArtist: String?
    public let genre: String?
    public let year: Int?
    public let trackNumber: Int?
    public let discNumber: Int?
    public let artwork: Data?
    public let comment: String?
    
    public let duration: TimeInterval
    public let sampleRate: Double
    /// The source bit depth, or 0 when it cannot be told (lossy formats).
    public let bitDepth: Int
    public let channels: Int
    public let bitrate: Int?
    public let format: String
    
    public init(
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        albumArtist: String? = nil,
        genre: String? = nil,
        year: Int? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        artwork: Data? = nil,
        comment: String? = nil,
        duration: TimeInterval,
        sampleRate: Double,
        bitDepth: Int,
        channels: Int,
        bitrate: Int? = nil,
        format: String
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.genre = genre
        self.year = year
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.artwork = artwork
        self.comment = comment
        self.duration = duration
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.channels = channels
        self.bitrate = bitrate
        self.format = format
    }
}

/// Audio format types.
public enum AudioFormatType: String {
    case wav = "WAV"
    case aiff = "AIFF"
    case flac = "FLAC"
    case alac = "ALAC"
    case mp3 = "MP3"
    case aac = "AAC"
    case unknown = "Unknown"
    
    public var isLossless: Bool {
        switch self {
        case .wav, .aiff, .flac, .alac:
            return true
        case .mp3, .aac, .unknown:
            return false
        }
    }
}
