import Foundation
import AVFoundation
import Combine

/// Main orchestrator for bit-perfect audio playback.
///
/// Threading: the engine is not thread-safe. Call every method and property from one
/// thread (Perfecta uses the main thread); the publishers deliver on that thread too.
/// Audio itself runs on the renderer's decoder and real-time threads, which never
/// touch the engine.
public final class BitPerfectEngine {
    
    private var audioUnitRenderer: AudioUnitRenderer?
    private var device: AudioDevice?
    private var currentFileURL: URL?
    private var isPlaying = false
    private var formatDetector: FormatDetector
    private var currentMetadata: AudioMetadata?
    private var originalSampleRateValue: Double = 0
    private var playbackSampleRateValue: Double = 0
    
    private let stateSubject = CurrentValueSubject<PlaybackState, Never>(.stopped)
    private let statusSubject = CurrentValueSubject<PlaybackStatus?, Never>(nil)
    
    /// What is actually being played compared with the file. Nil when stopped.
    public var playbackStatus: PlaybackStatus? {
        statusSubject.value
    }
    
    /// Publishes the playback status whenever playback starts, falls back or stops.
    public var playbackStatusPublisher: AnyPublisher<PlaybackStatus?, Never> {
        statusSubject.eraseToAnyPublisher()
    }
    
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
    
    public var originalSampleRate: Double {
        originalSampleRateValue
    }
    
    public var playbackSampleRate: Double {
        playbackSampleRateValue
    }
    
    public var isDownsampled: Bool {
        originalSampleRateValue > 0 && playbackSampleRateValue > 0 && originalSampleRateValue != playbackSampleRateValue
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
            Log.engine.warning("Could not load metadata: \(error.localizedDescription)")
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
        
        // Log device info (detailed logging happens in AudioUnitRenderer.initialize)
        Log.engine.info("Preparing playback (the status is reported once the device is configured)")
        
        // Detect file sample rate
        let sampleRateManager = SampleRateManager()
        let fileSampleRate: Double
        do {
            fileSampleRate = try sampleRateManager.detectSourceRate(from: url)
            self.originalSampleRateValue = fileSampleRate
        } catch {
            completion?(error)
            return
        }
        
        // Check if downsampling is needed
        let targetSampleRate: Double?
        if !device.supports(sampleRate: fileSampleRate) {
            // Find nearest supported rate for downsampling
            do {
                let downsampledRate = try sampleRateManager.matchDeviceRateWithDownsampling(
                    device: device,
                    requestedRate: fileSampleRate
                )
                targetSampleRate = downsampledRate
                self.playbackSampleRateValue = downsampledRate
            } catch {
                completion?(error)
                return
            }
        } else {
            targetSampleRate = nil
            self.playbackSampleRateValue = fileSampleRate
            // Match device rate to file rate
            do {
                try sampleRateManager.matchDeviceRate(device: device, to: fileSampleRate)
            } catch {
                completion?(error)
                return
            }
        }
        
        // Create AudioUnitRenderer for TRUE bit-perfect playback
        let renderer = AudioUnitRenderer()
        
        // Setup playback failure callback: retry at the next rate the policy allows below
        // the one that failed (never a hard-coded rate), and report it as a fallback.
        renderer.onPlaybackFailure = { [weak self, weak renderer] reason, currentPosition in
            guard let self = self, let renderer = renderer else { return }
            Log.engine.info("Automatic retry triggered: \(reason)")
            Log.engine.debug("Current position: \(currentPosition)s")
            
            // Stop current playback
            renderer.stop()
            
            let failedRate = self.playbackSampleRateValue
            guard let retryRate = RatePolicy.targetRate(
                fileRate: self.originalSampleRateValue,
                supportedRates: device.supportedSampleRates.filter { $0 < failedRate }
            ) else {
                Log.engine.error("Automatic retry impossible: the device reports no rate below \(failedRate)Hz")
                self.stop()
                return
            }
            
            do {
                Log.engine.info("Retrying at \(retryRate)Hz...")
                try renderer.initialize(
                    device: device,
                    fileURL: url,
                    metadata: self.currentMetadata,
                    useExclusiveMode: useExclusiveMode,
                    targetSampleRate: retryRate
                )
                
                // Resume from same position
                try renderer.seek(to: currentPosition)
                try renderer.start()
                
                // Remember the limit for this session
                renderer.cacheDeviceLimitation(maxSampleRate: retryRate)
                
                // Update playback sample rate
                self.playbackSampleRateValue = retryRate
                self.statusSubject.send(renderer.status?.addingFallback(
                    reason: "playback failed at \(PlaybackStatus.formatRate(failedRate)) (\(reason)), retried at \(PlaybackStatus.formatRate(retryRate))"
                ))
                
                Log.engine.info("Automatic retry successful - playing at \(retryRate)Hz")
                
            } catch {
                Log.engine.error("Automatic retry failed: \(error.localizedDescription)")
                self.stop()
            }
        }
        
        do {
            // Initialize with file URL, metadata, and optional target sample rate for downsampling
            try renderer.initialize(
                device: device,
                fileURL: url,
                metadata: self.currentMetadata,
                useExclusiveMode: useExclusiveMode,
                targetSampleRate: targetSampleRate
            )
            self.audioUnitRenderer = renderer
            
            // Start playback
            try renderer.start()
            
            isPlaying = true
            stateSubject.send(.playing)
            statusSubject.send(renderer.status)
            
            completion?(nil)
        } catch let error as BitPerfectError {
            // Handle device format rejection - try next lower supported rate
            if case .deviceFormatRejected(let requested, let actual) = error {
                Log.engine.info("Device format rejected (\(requested)Hz → \(actual)Hz)")
                
                // Get device supported rates in descending order
                let supportedRates = device.supportedSampleRates.sorted(by: >)
                Log.engine.debug("Device supported rates: \(supportedRates.map { "\($0)Hz" }.joined(separator: ", "))")
                
                // Retry at the rate the policy allows below the rejected one. There is no
                // hard-coded last resort: if nothing lower exists, report the error.
                guard let fallbackRate = RatePolicy.targetRate(
                    fileRate: self.originalSampleRateValue,
                    supportedRates: supportedRates.filter { $0 < requested }
                ) else {
                    Log.engine.error("No rate below \(requested)Hz to fall back to")
                    completion?(error)
                    return
                }
                
                Log.engine.info("Retrying with \(fallbackRate)Hz fallback...")
                
                do {
                    // Reinitialize with calculated fallback rate
                    try renderer.initialize(
                        device: device,
                        fileURL: url,
                        metadata: self.currentMetadata,
                        useExclusiveMode: useExclusiveMode,
                        targetSampleRate: fallbackRate
                    )
                    self.audioUnitRenderer = renderer
                    
                    // Start playback
                    try renderer.start()
                    
                    // Cache the limitation for future playback
                    renderer.cacheDeviceLimitation(maxSampleRate: fallbackRate)
                    
                    // Update playback sample rate
                    self.playbackSampleRateValue = fallbackRate
                    
                    isPlaying = true
                    stateSubject.send(.playing)
                    statusSubject.send(renderer.status?.addingFallback(
                        reason: "device rejected \(PlaybackStatus.formatRate(requested)), using \(PlaybackStatus.formatRate(fallbackRate))"
                    ))
                    
                    Log.engine.info("Automatic fallback successful - playing at \(fallbackRate)Hz")
                    completion?(nil)
                } catch {
                    Log.engine.error("Automatic fallback failed: \(error.localizedDescription)")
                    completion?(error)
                }
            } else {
                completion?(error)
            }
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
        statusSubject.send(nil)
        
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
