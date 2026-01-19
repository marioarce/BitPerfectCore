import Foundation
import AVFoundation
import Combine

/// Main orchestrator for bit-perfect audio playback.
public final class BitPerfectEngine {
    
    private var audioUnitRenderer: AudioUnitRenderer?
    private var device: AudioDevice?
    private var currentFileURL: URL?
    private var isPlaying = false
    private var formatDetector: FormatDetector
    private var currentMetadata: AudioMetadata?
    
    private let stateSubject = CurrentValueSubject<PlaybackState, Never>(.stopped)
    
    public var statePublisher: AnyPublisher<PlaybackState, Never> {
        stateSubject.eraseToAnyPublisher()
    }
    
    public var currentTime: TimeInterval {
        return audioUnitRenderer?.currentPosition ?? 0
    }
    
    public var duration: TimeInterval {
        return audioUnitRenderer?.duration ?? 0
    }
    
    public var isExclusiveMode: Bool {
        audioUnitRenderer?.isExclusiveMode ?? false
    }
    
    public var metadata: AudioMetadata? {
        currentMetadata
    }
    
    public init() {
        self.formatDetector = FormatDetector()
    }
    
    /// Configures the engine with a device.
    public func configure(device: AudioDevice, useExclusiveMode: Bool = true) throws {
        self.device = device
    }
    
    /// Plays an audio file with TRUE bit-perfect playback.
    public func play(url: URL, useExclusiveMode: Bool = true, completion: ((Error?) -> Void)? = nil) {
        stop()
        
        let format = formatDetector.detectFormat(url: url)
        
        guard formatDetector.isSupported(format: format) else {
            completion?(BitPerfectError.unsupportedFormat)
            return
        }
        
        guard let decoder = formatDetector.decoder(for: format) else {
            completion?(BitPerfectError.unsupportedFormat)
            return
        }
        
        // Get metadata
        do {
            self.currentMetadata = try decoder.metadata(from: url)
        } catch {
            print("⚠️ Could not load metadata: \(error.localizedDescription)")
        }
        
        self.currentFileURL = url
        
        // Get default device if not set
        if device == nil {
            let manager = AudioDeviceManager()
            do {
                self.device = try manager.defaultOutputDevice()
            } catch {
                completion?(error)
                return
            }
        }
        
        guard let device = device else {
            completion?(BitPerfectError.deviceNotFound)
            return
        }
        
        // Log device type
        if device.isOpticalOutput {
            print("💿 Optical digital output detected: \(device.name)")
            print("✨ TRUE bit-perfect playback mode")
        } else if device.isBuiltIn {
            print("📱 Built-in device detected: \(device.name)")
            print("✨ TRUE bit-perfect playback mode")
        } else {
            print("🎧 External DAC detected: \(device.name)")
            print("✨ TRUE bit-perfect playback mode")
        }
        
        // Create AudioUnitRenderer for TRUE bit-perfect playback
        let renderer = AudioUnitRenderer()
        
        do {
            // Initialize with file URL - renderer will read directly with ExtAudioFileRead
            try renderer.initialize(device: device, fileURL: url, useExclusiveMode: useExclusiveMode)
            self.audioUnitRenderer = renderer
            
            // Start playback
            try renderer.start()
            
            isPlaying = true
            stateSubject.send(.playing)
            
            completion?(nil)
        } catch {
            completion?(error)
        }
    }
    
    /// Pauses playback.
    public func pause() {
        guard isPlaying else { return }
        
        isPlaying = false
        stateSubject.send(.paused)
        
        audioUnitRenderer?.stop()
    }
    
    /// Resumes playback.
    public func resume() throws {
        guard !isPlaying, audioUnitRenderer != nil else { return }
        
        isPlaying = true
        stateSubject.send(.playing)
        
        try audioUnitRenderer?.start()
    }
    
    /// Stops playback.
    public func stop() {
        isPlaying = false
        stateSubject.send(.stopped)
        
        audioUnitRenderer?.stop()
        audioUnitRenderer = nil
        currentFileURL = nil
    }
    
    /// Seeks to a specific time.
    public func seek(to position: TimeInterval) throws {
        guard let renderer = audioUnitRenderer else {
            throw BitPerfectError.operationFailed("No audio renderer available")
        }
        
        try renderer.seek(to: position)
    }
}

/// Playback state.
public enum PlaybackState {
    case stopped
    case playing
    case paused
    case finished
}
