import Foundation

/// Represents a playlist of audio tracks.
public struct Playlist: Identifiable {
    public let id: UUID
    public var name: String
    public var tracks: [Track]
    public let createdAt: Date
    public var modifiedAt: Date
    
    public init(name: String, tracks: [Track] = []) {
        self.id = UUID()
        self.name = name
        self.tracks = tracks
        self.createdAt = Date()
        self.modifiedAt = Date()
    }
    
    public var duration: TimeInterval {
        tracks.reduce(0) { $0 + $1.duration }
    }
    
    public var trackCount: Int {
        tracks.count
    }
    
    public mutating func addTrack(_ track: Track) {
        tracks.append(track)
        modifiedAt = Date()
    }
    
    public mutating func removeTrack(at index: Int) {
        guard index >= 0 && index < tracks.count else { return }
        tracks.remove(at: index)
        modifiedAt = Date()
    }
    
    public mutating func moveTrack(from: Int, to: Int) {
        guard from >= 0 && from < tracks.count,
              to >= 0 && to < tracks.count else { return }
        let track = tracks.remove(at: from)
        tracks.insert(track, at: to)
        modifiedAt = Date()
    }
    
    public mutating func clear() {
        tracks.removeAll()
        modifiedAt = Date()
    }
}
