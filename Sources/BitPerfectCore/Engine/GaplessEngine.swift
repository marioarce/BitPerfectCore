import Foundation
import AVFoundation
import Combine

/// Enhanced engine with gapless playback support.
///
/// `GaplessEngine` orchestrates multi-track playback with seamless transitions between tracks.
/// It manages playlist state, track preloading, and automatic progression through the queue.
///
/// # DevNote: Gapless Playback Architecture
/// Achieving true gapless playback requires careful coordination of several components:
///
/// **Key Components:**
/// 1. **Dynamic Buffer Timing**: Sleep duration adapts to sample rate
/// 2. **Track Preloading**: Next track loaded in background before current finishes
/// 3. **Buffer Cleanup**: Clear buffers between tracks to prevent audio bleed
/// 4. **Playlist State**: Separate queue management with repeat/shuffle support
///
/// **Buffer Timing Formula:**
/// ```swift
/// sleepTime = (bufferSize / sampleRate) * 0.8 * 1_000_000_000 nanoseconds
/// ```
/// The 0.8 factor provides 20% safety margin to prevent buffer starvation.
///
/// **Track Transition Flow:**
/// 1. Detect current track finished (`currentFrame >= file.length`)
/// 2. Clear buffers to prevent bleed
/// 3. Get next track from PlaylistManager
/// 4. Initialize decoder and start playback
/// 5. Preload following track in background
///
/// **Thread Model:**
/// - Main thread: Playlist management, state updates
/// - Feeder task: Async buffer feeding (`feedAudioBuffers()`)
/// - Preload task: Background next track loading
/// - IOProc thread: Real-time audio rendering (in AudioRenderer)
///
/// - Important: Buffer timing must adapt to sample rate. Never use fixed sleep durations.
///
/// - SeeAlso: `PlaylistManager` for queue and repeat mode management
/// - SeeAlso: `DEVNOTES.md` for detailed gapless playback strategy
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
    
    /// Feeds audio buffers to the renderer in a loop until track finishes.
    ///
    /// # DevNote: Dynamic Buffer Timing
    /// This method implements adaptive sleep timing based on sample rate and buffer size.
    /// The sleep duration is calculated as 80% of the buffer duration:
    ///
    /// ```
    /// bufferDuration = bufferSize / sampleRate
    /// sleepTime = bufferDuration * 0.8
    /// ```
    ///
    /// **Why 80%?**
    /// - Provides 20% safety margin for CPU scheduling jitter
    /// - Prevents buffer starvation during CPU spikes
    /// - Balances CPU efficiency with playback stability
    ///
    /// **Example Calculations:**
    /// - 44.1kHz: 4410 frames / 44100 Hz * 0.8 = 80ms sleep
    /// - 96kHz: 9600 frames / 96000 Hz * 0.8 = 80ms sleep
    /// - 192kHz: 19200 frames / 192000 Hz * 0.8 = 80ms sleep
    ///
    /// This ensures consistent behavior across all sample rates.
    ///
    /// - Throws: `BitPerfectError.operationFailed` if buffer allocation fails
    /// - Throws: `BitPerfectError.decodingError` if file read fails
    private func feedAudioBuffers() async throws {
        guard let file = currentFile else { return }
        
        let bufferSize = AVAudioFrameCount(file.processingFormat.sampleRate * AudioConstants.bufferDurationFactor)
        let sleepTime = UInt64(Double(bufferSize) / file.processingFormat.sampleRate * AudioConstants.bufferTimingSafetyFactor * Double(AudioConstants.nanosecondsPerSecond))
        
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
    
    /// Handles track completion and automatic progression to next track.
    ///
    /// # DevNote: Track Transition Strategy
    /// When a track finishes, we must:
    /// 1. Clear buffers to prevent audio bleed from previous track
    /// 2. Advance playlist position (respecting repeat mode)
    /// 3. Start playback of next track seamlessly
    ///
    /// **Buffer Cleanup:**
    /// Clearing buffers is critical. Without it, the last few milliseconds of the
    /// previous track can bleed into the next track, breaking gapless playback.
    ///
    /// **Repeat Mode Handling:**
    /// - Off: Stop at end of playlist
    /// - One: Replay current track (handled by PlaylistManager)
    /// - All: Loop back to first track
    ///
    /// - Important: This method runs on the feeder task, not the real-time audio thread.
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
    
    /// Preloads the next track in the background for seamless transitions.
    ///
    /// # DevNote: Track Preloading Strategy
    /// Preloading the next track while the current track plays reduces the gap
    /// between tracks. The decoder runs in a background task, preparing the
    /// `AVAudioFile` before it's needed.
    ///
    /// **Implementation:**
    /// - Uses `peekNext()` to preview without advancing queue
    /// - Runs asynchronously in background task
    /// - Stores result in `nextFile` for immediate use
    /// - Respects repeat modes via PlaylistManager
    ///
    /// **Current Limitation:**
    /// The preloaded file is prepared but not yet used for seamless transitions.
    /// This is architectural foundation for future optimization where we can
    /// start feeding buffers from `nextFile` before `currentFile` finishes.
    ///
    /// - Important: Uses `peekNext()` instead of `next()` to avoid advancing the queue.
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
        if currentTime > AudioConstants.previousTrackRestartThreshold {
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
