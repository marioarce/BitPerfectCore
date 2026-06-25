import Foundation
import Combine

/// Manages playlists and playback queue.
public final class PlaylistManager {
    
    private var currentPlaylist: Playlist?
    private var playbackQueue: [Track] = []
    private var currentTrackIndex: Int = 0
    private var repeatMode: RepeatMode = .off
    private var shuffleEnabled: Bool = false
    private var originalQueue: [Track] = []
    
    private let queueSubject = CurrentValueSubject<[Track], Never>([])
    private let currentTrackSubject = CurrentValueSubject<Track?, Never>(nil)
    
    public var queuePublisher: AnyPublisher<[Track], Never> {
        queueSubject.eraseToAnyPublisher()
    }
    
    public var currentTrackPublisher: AnyPublisher<Track?, Never> {
        currentTrackSubject.eraseToAnyPublisher()
    }
    
    public var currentTrack: Track? {
        guard currentTrackIndex >= 0 && currentTrackIndex < playbackQueue.count else {
            return nil
        }
        return playbackQueue[currentTrackIndex]
    }
    
    public var hasNext: Bool {
        switch repeatMode {
        case .off:
            return currentTrackIndex < playbackQueue.count - 1
        case .one, .all:
            return true
        }
    }
    
    public var hasPrevious: Bool {
        currentTrackIndex > 0 || repeatMode == .all
    }
    
    public init() {}
    
    public func loadPlaylist(_ playlist: Playlist) {
        self.currentPlaylist = playlist
        self.playbackQueue = playlist.tracks
        self.originalQueue = playlist.tracks
        self.currentTrackIndex = 0
        
        if shuffleEnabled {
            shuffleQueue()
        }
        
        queueSubject.send(playbackQueue)
        currentTrackSubject.send(currentTrack)
    }
    
    public func loadTracks(_ tracks: [Track]) {
        let playlist = Playlist(name: "Queue", tracks: tracks)
        loadPlaylist(playlist)
    }
    
    public func addToQueue(_ track: Track) {
        playbackQueue.append(track)
        queueSubject.send(playbackQueue)
    }
    
    public func insertNext(_ track: Track) {
        let insertIndex = currentTrackIndex + 1
        if insertIndex <= playbackQueue.count {
            playbackQueue.insert(track, at: insertIndex)
            queueSubject.send(playbackQueue)
        }
    }
    
    public func removeFromQueue(at index: Int) {
        guard index >= 0 && index < playbackQueue.count else { return }
        playbackQueue.remove(at: index)
        
        if index < currentTrackIndex {
            currentTrackIndex -= 1
        } else if index == currentTrackIndex {
            currentTrackSubject.send(currentTrack)
        }
        
        queueSubject.send(playbackQueue)
    }
    
    public func clearQueue() {
        playbackQueue.removeAll()
        currentTrackIndex = 0
        queueSubject.send(playbackQueue)
        currentTrackSubject.send(nil)
    }
    
    public func peekNext() -> Track? {
        switch repeatMode {
        case .off:
            let nextIndex = currentTrackIndex + 1
            guard nextIndex < playbackQueue.count else { return nil }
            return playbackQueue[nextIndex]
        case .one:
            return currentTrack
        case .all:
            let nextIndex = (currentTrackIndex + 1) % playbackQueue.count
            return playbackQueue[nextIndex]
        }
    }
    
    public func next() -> Track? {
        switch repeatMode {
        case .off:
            if currentTrackIndex < playbackQueue.count - 1 {
                currentTrackIndex += 1
            } else {
                return nil
            }
        case .one:
            break
        case .all:
            currentTrackIndex = (currentTrackIndex + 1) % playbackQueue.count
        }
        
        let track = currentTrack
        currentTrackSubject.send(track)
        return track
    }
    
    public func previous() -> Track? {
        if currentTrackIndex > 0 {
            currentTrackIndex -= 1
        } else if repeatMode == .all {
            currentTrackIndex = playbackQueue.count - 1
        } else {
            return nil
        }
        
        let track = currentTrack
        currentTrackSubject.send(track)
        return track
    }
    
    public func jumpToTrack(at index: Int) -> Track? {
        guard index >= 0 && index < playbackQueue.count else { return nil }
        currentTrackIndex = index
        let track = currentTrack
        currentTrackSubject.send(track)
        return track
    }
    
    public func setRepeatMode(_ mode: RepeatMode) {
        self.repeatMode = mode
    }
    
    public func toggleShuffle() {
        shuffleEnabled.toggle()
        
        if shuffleEnabled {
            shuffleQueue()
        } else {
            restoreOriginalOrder()
        }
        
        queueSubject.send(playbackQueue)
    }
    
    private func shuffleQueue() {
        guard let current = currentTrack else {
            playbackQueue.shuffle()
            return
        }
        
        var remainingTracks = playbackQueue
        remainingTracks.remove(at: currentTrackIndex)
        remainingTracks.shuffle()
        
        playbackQueue = [current] + remainingTracks
        currentTrackIndex = 0
    }
    
    private func restoreOriginalOrder() {
        guard let current = currentTrack else {
            playbackQueue = originalQueue
            return
        }
        
        playbackQueue = originalQueue
        
        if let index = playbackQueue.firstIndex(of: current) {
            currentTrackIndex = index
        }
    }
}

/// Repeat mode for playback.
public enum RepeatMode {
    case off
    case one
    case all
}
