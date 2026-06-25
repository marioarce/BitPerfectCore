import Foundation

/// Represents a single audio track.
public struct Track: Identifiable, Equatable {
    public let id: UUID
    public let url: URL
    public let metadata: AudioMetadata?
    
    public init(url: URL, metadata: AudioMetadata? = nil) {
        self.id = UUID()
        self.url = url
        self.metadata = metadata
    }
    
    public var title: String {
        metadata?.title ?? url.deletingPathExtension().lastPathComponent
    }
    
    public var artist: String? {
        metadata?.artist
    }
    
    public var album: String? {
        metadata?.album
    }
    
    public var duration: TimeInterval {
        metadata?.duration ?? 0
    }
    
    public var sampleRate: Double {
        metadata?.sampleRate ?? 0
    }
    
    public var bitDepth: Int {
        metadata?.bitDepth ?? 0
    }
    
    public var format: String {
        metadata?.format ?? "Unknown"
    }
    
    public static func == (lhs: Track, rhs: Track) -> Bool {
        lhs.id == rhs.id
    }
}
