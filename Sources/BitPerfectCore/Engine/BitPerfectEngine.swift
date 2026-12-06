import Foundation
import AVFoundation
import Combine

/// Main orchestrator for bit-perfect audio playback.
///
/// Threading: the engine is not thread-safe. Call every method and property on the
/// queue given at creation (the main queue by default, which Perfecta uses); the
/// publishers deliver there too, and so do the engine's own timers and device
/// notifications. Audio itself runs on the renderer's decoder and real-time threads,
/// which never touch the engine.
public final class BitPerfectEngine {
    
    private var audioUnitRenderer: AudioUnitRenderer?
    private var device: AudioDevice?
    private var currentFileURL: URL?
    private var useExclusiveModeValue = true
    private var isPlaying = false
    private var formatDetector: FormatDetector
    private var currentMetadata: AudioMetadata?
    private var originalSampleRateValue: Double = 0
    private var playbackSampleRateValue: Double = 0
    private var durationValue: TimeInterval = 0
    /// Why the current track runs at a fallback rate, if it does, so every status
    /// published for it says so.
    private var fallbackReason: String?
    
    private let queue: DispatchQueue
    private var endOfTrackTimer: DispatchSourceTimer?
    /// Set when the end was first seen, so the output gets one more poll interval to
    /// play out what it already took before it is stopped.
    private var endOfTrackSeen = false
    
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
    
    /// Publishes the playback state. `.finished` means the track played to its end;
    /// the output is released then, and `resume()` plays the track again from the start.
    public var statePublisher: AnyPublisher<PlaybackState, Never> {
        stateSubject.eraseToAnyPublisher()
    }
    
    public var currentTime: TimeInterval {
        return audioUnitRenderer?.currentPosition ?? 0
    }
    
    public var duration: TimeInterval {
        return durationValue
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
    
    /// - Parameter queue: The queue the engine is used on. Its timers and device
    ///   notifications are delivered there.
    public init(queue: DispatchQueue = .main) {
        self.queue = queue
        self.formatDetector = FormatDetector()
    }
    
    deinit {
        tearDownRenderer()
    }
    
    /// Configures the engine with a device.
    public func configure(device: AudioDevice, useExclusiveMode: Bool = true) throws {
        self.device = device
    }
    
    /// Plays an audio file with TRUE bit-perfect playback. The completion is called
    /// before this method returns.
    public func play(url: URL, useExclusiveMode: Bool = true, completion: ((Error?) -> Void)? = nil) {
        stop()
        do {
            try startTrack(url: url, useExclusiveMode: useExclusiveMode, at: 0)
            completion?(nil)
        } catch {
            completion?(error)
        }
    }
    
    /// Pauses playback.
    public func pause() {
        guard isPlaying else { return }
        
        audioUnitRenderer?.stop()
        isPlaying = false
        stateSubject.send(.paused)
    }
    
    /// Resumes playback. After the track has finished, plays it again from the start.
    public func resume() throws {
        guard !isPlaying else { return }
        
        if let renderer = audioUnitRenderer {
            try renderer.start()
            isPlaying = true
            stateSubject.send(.playing)
        } else if stateSubject.value == .finished, let url = currentFileURL {
            try startTrack(url: url, useExclusiveMode: useExclusiveModeValue, at: 0)
        }
    }
    
    /// Stops playback.
    public func stop() {
        tearDownRenderer()
        isPlaying = false
        currentFileURL = nil
        fallbackReason = nil
        durationValue = 0
        stateSubject.send(.stopped)
        statusSubject.send(nil)
    }
    
    /// Seeks to a specific time.
    public func seek(to position: TimeInterval) throws {
        guard let renderer = audioUnitRenderer else {
            throw BitPerfectError.operationFailed("No audio renderer available")
        }
        
        try renderer.seek(to: position)
    }
    
    // MARK: - Starting a track
    
    /// Opens the file, configures the device and starts the output at `position`.
    /// On success the engine is playing; on failure nothing is left running.
    private func startTrack(url: URL, useExclusiveMode: Bool, at position: TimeInterval) throws {
        let format = formatDetector.detectFormat(url: url)
        
        guard formatDetector.isSupported(format: format),
              let decoder = formatDetector.decoder(for: format) else {
            throw BitPerfectError.unsupportedFormat
        }
        
        // Get metadata
        do {
            self.currentMetadata = try decoder.metadata(from: url)
        } catch {
            Log.engine.warning("Could not load metadata: \(error.localizedDescription)")
        }
        
        self.currentFileURL = url
        self.useExclusiveModeValue = useExclusiveMode
        
        // Get default device if not set
        if device == nil {
            self.device = try AudioDeviceManager().defaultOutputDevice()
        }
        guard let device = device else {
            throw BitPerfectError.deviceNotFound
        }
        
        // Log device info (detailed logging happens in AudioUnitRenderer.initialize)
        Log.engine.info("Preparing playback (the status is reported once the device is configured)")
        
        // Detect file sample rate
        let sampleRateManager = SampleRateManager()
        let fileSampleRate = try sampleRateManager.detectSourceRate(from: url)
        self.originalSampleRateValue = fileSampleRate
        
        // Downsample only when the device cannot take the file's rate
        let targetSampleRate: Double?
        if !device.supports(sampleRate: fileSampleRate) {
            let downsampledRate = try sampleRateManager.matchDeviceRateWithDownsampling(
                device: device,
                requestedRate: fileSampleRate
            )
            targetSampleRate = downsampledRate
            self.playbackSampleRateValue = downsampledRate
        } else {
            targetSampleRate = nil
            self.playbackSampleRateValue = fileSampleRate
            try sampleRateManager.matchDeviceRate(device: device, to: fileSampleRate)
        }
        
        // Create AudioUnitRenderer for TRUE bit-perfect playback
        let renderer = AudioUnitRenderer()
        renderer.onPlaybackFailure = { [weak self, weak renderer] reason, currentPosition in
            guard let self = self, let renderer = renderer else { return }
            self.retryAfterPlaybackFailure(renderer: renderer, device: device, url: url, reason: reason, position: currentPosition)
        }
        
        fallbackReason = nil
        do {
            try renderer.initialize(
                device: device,
                fileURL: url,
                metadata: self.currentMetadata,
                useExclusiveMode: useExclusiveMode,
                targetSampleRate: targetSampleRate
            )
        } catch BitPerfectError.deviceFormatRejected(let requested, let actual) {
            // The device did not take the rate: retry at the rate the policy allows below
            // it. There is no hard-coded last resort: if nothing lower exists, report it.
            Log.engine.info("Device format rejected (\(requested)Hz → \(actual)Hz)")
            let supportedRates = device.supportedSampleRates.sorted(by: >)
            Log.engine.debug("Device supported rates: \(supportedRates.map { "\($0)Hz" }.joined(separator: ", "))")
            
            guard let fallbackRate = RatePolicy.targetRate(
                fileRate: self.originalSampleRateValue,
                supportedRates: supportedRates.filter { $0 < requested }
            ) else {
                Log.engine.error("No rate below \(requested)Hz to fall back to")
                throw BitPerfectError.deviceFormatRejected(requested: requested, actual: actual)
            }
            
            Log.engine.info("Retrying with \(fallbackRate)Hz fallback...")
            try renderer.initialize(
                device: device,
                fileURL: url,
                metadata: self.currentMetadata,
                useExclusiveMode: useExclusiveMode,
                targetSampleRate: fallbackRate
            )
            renderer.cacheDeviceLimitation(maxSampleRate: fallbackRate)
            self.playbackSampleRateValue = fallbackRate
            fallbackReason = "device rejected \(PlaybackStatus.formatRate(requested)), using \(PlaybackStatus.formatRate(fallbackRate))"
            Log.engine.info("Automatic fallback successful - playing at \(fallbackRate)Hz")
        }
        
        do {
            if position > 0 {
                try renderer.seek(to: position)
            }
            try renderer.start()
        } catch {
            renderer.close()
            throw error
        }
        
        audioUnitRenderer = renderer
        durationValue = renderer.duration
        isPlaying = true
        stateSubject.send(.playing)
        publishStatus()
        startEndOfTrackTimer()
    }
    
    /// Retries at the next rate the policy allows below the one that failed (never a
    /// hard-coded rate), from the same position, and reports it as a fallback.
    private func retryAfterPlaybackFailure(renderer: AudioUnitRenderer, device: AudioDevice, url: URL, reason: String, position: TimeInterval) {
        Log.engine.info("Automatic retry triggered: \(reason)")
        Log.engine.debug("Current position: \(position)s")
        
        renderer.stop()
        
        let failedRate = playbackSampleRateValue
        guard let retryRate = RatePolicy.targetRate(
            fileRate: originalSampleRateValue,
            supportedRates: device.supportedSampleRates.filter { $0 < failedRate }
        ) else {
            Log.engine.error("Automatic retry impossible: the device reports no rate below \(failedRate)Hz")
            stop()
            return
        }
        
        do {
            Log.engine.info("Retrying at \(retryRate)Hz...")
            try renderer.initialize(
                device: device,
                fileURL: url,
                metadata: currentMetadata,
                useExclusiveMode: useExclusiveModeValue,
                targetSampleRate: retryRate
            )
            try renderer.seek(to: position)
            try renderer.start()
            
            // Remember the limit for this session
            renderer.cacheDeviceLimitation(maxSampleRate: retryRate)
            playbackSampleRateValue = retryRate
            fallbackReason = "playback failed at \(PlaybackStatus.formatRate(failedRate)) (\(reason)), retried at \(PlaybackStatus.formatRate(retryRate))"
            publishStatus()
            
            Log.engine.info("Automatic retry successful - playing at \(retryRate)Hz")
        } catch {
            Log.engine.error("Automatic retry failed: \(error.localizedDescription)")
            stop()
        }
    }
    
    // MARK: - End of track
    
    /// The render thread cannot call out, so the engine polls the flag the renderer
    /// sets once every frame has been handed to the output.
    private func startEndOfTrackTimer() {
        endOfTrackTimer?.cancel()
        endOfTrackSeen = false
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let interval = AudioConstants.endOfTrackPollInterval
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            self?.checkEndOfTrack()
        }
        timer.resume()
        endOfTrackTimer = timer
    }
    
    private func checkEndOfTrack() {
        guard isPlaying, let renderer = audioUnitRenderer, renderer.hasReachedEnd else {
            endOfTrackSeen = false
            return
        }
        // The last frames are in the device's buffer: give them one more interval
        guard endOfTrackSeen else {
            endOfTrackSeen = true
            return
        }
        finishTrack()
    }
    
    /// The track played to its end: release the output and report it.
    private func finishTrack() {
        let underruns = audioUnitRenderer?.underrunCount ?? 0
        tearDownRenderer()
        isPlaying = false
        if underruns > 0 {
            Log.engine.warning("Track finished after \(underruns) buffer underrun(s)")
        } else {
            Log.engine.info("Track finished")
        }
        stateSubject.send(.finished)
        statusSubject.send(nil)
    }
    
    // MARK: - Helpers
    
    /// Publishes the renderer's status, with the fallback note when there is one.
    private func publishStatus() {
        guard let status = audioUnitRenderer?.status else {
            statusSubject.send(nil)
            return
        }
        if let reason = fallbackReason {
            statusSubject.send(status.addingFallback(reason: reason))
        } else {
            statusSubject.send(status)
        }
    }
    
    /// Stops the output and releases the device, the file and exclusive mode.
    private func tearDownRenderer() {
        endOfTrackTimer?.cancel()
        endOfTrackTimer = nil
        audioUnitRenderer?.close()
        audioUnitRenderer = nil
    }
}

/// Playback state.
public enum PlaybackState: Equatable {
    case stopped
    case playing
    case paused
    case finished
}
