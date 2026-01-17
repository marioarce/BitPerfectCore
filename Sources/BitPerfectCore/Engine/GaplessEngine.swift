import Foundation
import AVFoundation
import Combine

/// Enhanced engine with gapless playback support.
public final class GaplessEngine {
    
    private var renderer: AudioRenderer
    private var device: AudioDevice?
    private var formatDetector: FormatDetector
    private var playlistManager: PlaylistManager
    
    private var currentFile: AVAudioFile?
    private var nextFile: AVAudioFile?
    private var isPlaying = false
    private var currentFrame: AVAudioFramePosition = 0
    private var isPreloadingNext = false
    
    private let stateSubject = CurrentValueSubject<PlaybackState, Never>(.stopped)
    private var cancellables = Set<AnyCancellable>()
    
    public var statePublisher: AnyPublisher<PlaybackState, Never> {
        stateSubject.eraseToAnyPublisher()
    }
    
    public var currentTrackPublisher: AnyPublisher<Track?, Never> {
        playlistManager.currentTrackPublisher
    }
    
    public var queuePublisher: AnyPublisher<[Track], Never> {
        playlistManager.queuePublisher
    }
    
    public var currentTime: TimeInterval {
        guard let file = currentFile else { return 0 }
        return Double(currentFrame) / file.fileFormat.sampleRate
    }
    
    public var duration: TimeInterval {
        guard let file = currentFile else { return 0 }
        return Double(file.length) / file.fileFormat.sampleRate
    }
    
    public var isExclusiveMode: Bool {
        renderer.isExclusiveMode
    }
    
    public var currentTrack: Track? {
        playlistManager.currentTrack
    }
    
    public var hasNext: Bool {
        playlistManager.hasNext
    }
    
    public var hasPrevious: Bool {
        playlistManager.hasPrevious
    }
    
    public init() {
        self.renderer = AudioRenderer()
        self.formatDetector = FormatDetector()
        self.playlistManager = PlaylistManager()
    }
    
    public func loadPlaylist(_ playlist: Playlist) {
        playlistManager.loadPlaylist(playlist)
    }
    
    public func loadTracks(_ tracks: [Track]) {
        playlistManager.loadTracks(tracks)
    }
    
    public func play(useExclusiveMode: Bool = true) async throws {
        guard let track = playlistManager.currentTrack else {
            throw BitPerfectError.operationFailed("No track to play")
        }
        
        try await playTrack(track, useExclusiveMode: useExclusiveMode)
    }
    
    private func playTrack(_ track: Track, useExclusiveMode: Bool) async throws {
        stop()
        
        let format = formatDetector.detectFormat(url: track.url)
        
        guard formatDetector.isSupported(format: format) else {
            throw BitPerfectError.unsupportedFormat
        }
        
        guard let decoder = formatDetector.decoder(for: format) else {
            throw BitPerfectError.unsupportedFormat
        }
        
        let file = try decoder.decode(url: track.url)
        self.currentFile = file
        self.currentFrame = 0
        
        if device == nil {
            let manager = AudioDeviceManager()
            self.device = try manager.defaultOutputDevice()
        }
        
        guard let device = device else {
            throw BitPerfectError.deviceNotFound
        }
        
        try renderer.initialize(device: device, format: file.processingFormat, useExclusiveMode: useExclusiveMode)
        
        try await startPlayback()
        
        Task {
            await preloadNextTrack()
        }
    }
    
    private func startPlayback() async throws {
        guard currentFile != nil else {
            throw BitPerfectError.operationFailed("No audio file loaded")
        }
        
        isPlaying = true
        stateSubject.send(.playing)
        
        try renderer.start()
        
        Task {
            try await feedAudioBuffers()
        }
    }
    
    private func feedAudioBuffers() async throws {
        guard let file = currentFile else { return }
        
        let bufferSize = AVAudioFrameCount(file.processingFormat.sampleRate * 0.1)
        let sleepTime = UInt64(Double(bufferSize) / file.processingFormat.sampleRate * 0.8 * 1_000_000_000)
        
        while isPlaying && currentFrame < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: bufferSize) else {
                throw BitPerfectError.operationFailed("Failed to allocate buffer")
            }
            
            file.framePosition = currentFrame
            
            do {
                try file.read(into: buffer)
                
                if buffer.frameLength > 0 {
                    try renderer.enqueueBuffer(buffer)
                    currentFrame += AVAudioFramePosition(buffer.frameLength)
                } else {
                    break
                }
            } catch {
                throw BitPerfectError.decodingError(underlying: error)
            }
            
            try await Task.sleep(nanoseconds: sleepTime)
        }
        
        if currentFrame >= file.length {
            await handleTrackFinished()
        }
    }
    
    private func handleTrackFinished() async {
        if playlistManager.hasNext {
            if let nextTrack = playlistManager.next() {
                renderer.clearBuffers()
                try? await playTrack(nextTrack, useExclusiveMode: true)
            }
        } else {
            await MainActor.run {
                stateSubject.send(.finished)
                isPlaying = false
            }
        }
    }
    
    private func preloadNextTrack() async {
        guard !isPreloadingNext, playlistManager.hasNext else { return }
        
        isPreloadingNext = true
        
        guard let nextTrack = playlistManager.peekNext() else {
            isPreloadingNext = false
            return
        }
        
        let format = formatDetector.detectFormat(url: nextTrack.url)
        
        guard formatDetector.isSupported(format: format),
              let decoder = formatDetector.decoder(for: format) else {
            isPreloadingNext = false
            return
        }
        
        do {
            let file = try decoder.decode(url: nextTrack.url)
            self.nextFile = file
        } catch {
            self.nextFile = nil
        }
        
        isPreloadingNext = false
    }
    
    public func pause() {
        guard isPlaying else { return }
        
        isPlaying = false
        stateSubject.send(.paused)
        
        try? renderer.stop()
    }
    
    public func resume() async throws {
        guard !isPlaying, currentFile != nil else { return }
        
        isPlaying = true
        stateSubject.send(.playing)
        
        try renderer.start()
        
        Task {
            try await feedAudioBuffers()
        }
    }
    
    public func stop() {
        isPlaying = false
        currentFrame = 0
        isPreloadingNext = false
        stateSubject.send(.stopped)
        
        try? renderer.stop()
        renderer.clearBuffers()
        
        currentFile = nil
        nextFile = nil
    }
    
    public func next() async throws {
        guard let track = playlistManager.next() else {
            throw BitPerfectError.operationFailed("No next track")
        }
        
        try await playTrack(track, useExclusiveMode: true)
    }
    
    public func previous() async throws {
        if currentTime > 3.0 {
            currentFrame = 0
            renderer.clearBuffers()
        } else {
            guard let track = playlistManager.previous() else {
                throw BitPerfectError.operationFailed("No previous track")
            }
            
            try await playTrack(track, useExclusiveMode: true)
        }
    }
    
    public func seek(to position: TimeInterval) throws {
        guard let file = currentFile else {
            throw BitPerfectError.operationFailed("No audio file loaded")
        }
        
        let frame = AVAudioFramePosition(position * file.fileFormat.sampleRate)
        guard frame >= 0 && frame < file.length else {
            throw BitPerfectError.invalidConfiguration("Invalid seek position")
        }
        
        currentFrame = frame
        renderer.clearBuffers()
    }
    
    public func setRepeatMode(_ mode: RepeatMode) {
        playlistManager.setRepeatMode(mode)
    }
    
    public func toggleShuffle() {
        playlistManager.toggleShuffle()
    }
}
