import Foundation
import AVFoundation
import Combine

/// Main orchestrator for bit-perfect audio playback.
public final class BitPerfectEngine {
    
    private var renderer: AudioRenderer
    private var device: AudioDevice?
    private var audioFile: AVAudioFile?
    private var isPlaying = false
    private var currentFrame: AVAudioFramePosition = 0
    private var playbackTimer: Timer?
    private var formatDetector: FormatDetector
    private var currentMetadata: AudioMetadata?
    
    private let stateSubject = CurrentValueSubject<PlaybackState, Never>(.stopped)
    
    public var statePublisher: AnyPublisher<PlaybackState, Never> {
        stateSubject.eraseToAnyPublisher()
    }
    
    public var currentTime: TimeInterval {
        guard let file = audioFile else { return 0 }
        return Double(currentFrame) / file.fileFormat.sampleRate
    }
    
    public var duration: TimeInterval {
        guard let file = audioFile else { return 0 }
        return Double(file.length) / file.fileFormat.sampleRate
    }
    
    public var isExclusiveMode: Bool {
        renderer.isExclusiveMode
    }
    
    public var metadata: AudioMetadata? {
        currentMetadata
    }
    
    public init() {
        self.renderer = AudioRenderer()
        self.formatDetector = FormatDetector()
    }
    
    /// Configures the engine with a device and format.
    public func configure(device: AudioDevice, format: AVAudioFormat, useExclusiveMode: Bool = true) throws {
        self.device = device
        try renderer.initialize(device: device, format: format, useExclusiveMode: useExclusiveMode)
    }
    
    /// Plays an audio file.
    public func play(url: URL, useExclusiveMode: Bool = true) async throws {
        stop()
        
        let format = formatDetector.detectFormat(url: url)
        
        guard formatDetector.isSupported(format: format) else {
            throw BitPerfectError.unsupportedFormat
        }
        
        guard let decoder = formatDetector.decoder(for: format) else {
            throw BitPerfectError.unsupportedFormat
        }
        
        let file = try decoder.decode(url: url)
        self.currentMetadata = try? decoder.metadata(from: url)
        
        self.audioFile = file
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
    }
    
    /// Starts playback.
    private func startPlayback() async throws {
        guard audioFile != nil else {
            throw BitPerfectError.operationFailed("No audio file loaded")
        }
        
        isPlaying = true
        stateSubject.send(.playing)
        
        try renderer.start()
        
        Task {
            try await feedAudioBuffers()
        }
    }
    
    /// Feeds audio buffers to the renderer.
    private func feedAudioBuffers() async throws {
        guard let file = audioFile else { return }
        
        let bufferSize = AVAudioFrameCount(file.processingFormat.sampleRate * 0.1)
        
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
            
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        
        if currentFrame >= file.length {
            await MainActor.run {
                stateSubject.send(.finished)
                isPlaying = false
            }
        }
    }
    
    /// Pauses playback.
    public func pause() {
        guard isPlaying else { return }
        
        isPlaying = false
        stateSubject.send(.paused)
        
        try? renderer.stop()
    }
    
    /// Resumes playback.
    public func resume() async throws {
        guard !isPlaying, audioFile != nil else { return }
        
        isPlaying = true
        stateSubject.send(.playing)
        
        try renderer.start()
        
        Task {
            try await feedAudioBuffers()
        }
    }
    
    /// Stops playback.
    public func stop() {
        isPlaying = false
        currentFrame = 0
        stateSubject.send(.stopped)
        
        try? renderer.stop()
        renderer.clearBuffers()
        
        audioFile = nil
    }
    
    /// Seeks to a specific time.
    public func seek(to position: TimeInterval) throws {
        guard let file = audioFile else {
            throw BitPerfectError.operationFailed("No audio file loaded")
        }
        
        let frame = AVAudioFramePosition(position * file.fileFormat.sampleRate)
        guard frame >= 0 && frame < file.length else {
            throw BitPerfectError.invalidConfiguration("Invalid seek position")
        }
        
        currentFrame = frame
        renderer.clearBuffers()
    }
}

/// Playback state.
public enum PlaybackState {
    case stopped
    case playing
    case paused
    case finished
}
