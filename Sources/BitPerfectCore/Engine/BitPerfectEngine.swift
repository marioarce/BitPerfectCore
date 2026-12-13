import Foundation
import AVFoundation
import Combine
import CoreAudio

/// Main orchestrator for bit-perfect audio playback.
///
/// Gapless playback: `setNextTrack(url:)` sets the track to play when the current one
/// ends. When both read into the same samples (same sample rate, bit depth and channel
/// count), the next track follows with no gap. Otherwise the output is reconfigured for
/// it, with a short silence, and the new status tells its format. `trackChangePublisher`
/// reports each track that starts and how.
///
/// Threading: the engine is not thread-safe. Call every method and property on the
/// queue given at creation (the main queue by default, which Perfecta uses); the
/// publishers deliver there too, and so do the engine's own timers and device
/// notifications. Audio itself runs on the renderer's decoder and real-time threads,
/// which never touch the engine.
public final class BitPerfectEngine {
    
    private var audioUnitRenderer: AudioUnitRenderer?
    /// The device set with `configure(device:)`. When nil, the engine chooses one.
    private var configuredDevice: AudioDevice?
    /// The UID of the output chosen with `setPreferredOutput(uid:)`, kept while that
    /// output is gone so the engine can move back to it.
    private var preferredOutputUID: String?
    /// The device of the current, or last, track.
    private var device: AudioDevice?
    /// Whether the next track should go to the current default output instead of the
    /// last track's device. True at first, and after the default output changes while
    /// the engine holds no device: holding one in exclusive mode can itself move the
    /// default output, so a change seen then is not taken as the user's choice.
    private var followDefaultOutput = true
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
    /// Where to start again when the output was given up mid-track (a long pause or a
    /// disconnection).
    private var suspendedPosition: TimeInterval?
    private var releaseWorkItem: DispatchWorkItem?
    /// The track to play when the current one ends.
    private var nextURL: URL?
    private var nextMetadata: AudioMetadata?
    
    /// How long a pause keeps the output, in exclusive mode, before releasing it so
    /// other apps and system sounds can play. Resuming takes it back and continues
    /// from the same position. Nil keeps it until the track is stopped or ends.
    public var exclusiveReleaseDelay: TimeInterval? = AudioConstants.exclusiveReleaseDelay
    
    private let queue: DispatchQueue
    private let systemListeners: PropertyListeners
    private var deviceMonitor: DeviceMonitor?
    private var endOfTrackTimer: DispatchSourceTimer?
    /// Set when the end was first seen, so the output gets one more poll interval to
    /// play out what it already took before it is stopped.
    private var endOfTrackSeen = false
    
    private let outputNameLock = NSLock()
    private var outputNameValue: String?
    
    private let stateSubject = CurrentValueSubject<PlaybackState, Never>(.stopped)
    private let statusSubject = CurrentValueSubject<PlaybackStatus?, Never>(nil)
    private let errorSubject = PassthroughSubject<BitPerfectError, Never>()
    private let trackChangeSubject = PassthroughSubject<TrackChange, Never>()
    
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
    
    /// Publishes problems found during playback, for example
    /// `BitPerfectError.deviceDisconnected` when the output goes away. The engine is
    /// paused then, and `resume()` continues from the same position on the current
    /// default output.
    public var errorPublisher: AnyPublisher<BitPerfectError, Never> {
        errorSubject.eraseToAnyPublisher()
    }
    
    /// Publishes every track that starts playing: one started with `play(url:)` or played
    /// again after it ended, and each next track when it begins, with or without a gap.
    /// Set the track after it with `setNextTrack(url:)` when this arrives.
    public var trackChangePublisher: AnyPublisher<TrackChange, Never> {
        trackChangeSubject.eraseToAnyPublisher()
    }
    
    /// The name of the output the engine uses or is setting up, nil before the first
    /// track. Unlike the rest of the engine it can be read from any thread, so an app can
    /// name the output while the engine's queue is still waiting on it.
    public var outputDeviceName: String? {
        outputNameLock.lock()
        defer { outputNameLock.unlock() }
        return outputNameValue
    }
    
    /// The track playing now, paused, or waiting to resume. Nil when stopped.
    public var currentTrackURL: URL? {
        currentFileURL
    }
    
    /// The track set to play when the current one ends.
    public var nextTrackURL: URL? {
        nextURL
    }
    
    /// Measures the left and right levels of the decoded audio, for a level display.
    /// Off by default; off, it costs nothing. The measuring runs on the decoder thread,
    /// never the render callback. Takes effect at once.
    public var isChannelMeteringEnabled = false {
        didSet {
            audioUnitRenderer?.metering.value = isChannelMeteringEnabled ? 1 : 0
        }
    }

    /// The left and right levels of what is playing now, roughly (the RMS of ~20 ms). Nil when metering is off, while paused or stopped, and for a format that
    /// can't be measured. Cheap enough to call many times a second.
    public func channelLevels() -> ChannelLevels? {
        guard isChannelMeteringEnabled else { return nil }
        return audioUnitRenderer?.channelLevels()
    }

    public var currentTime: TimeInterval {
        if let renderer = audioUnitRenderer {
            return renderer.currentPosition
        }
        return suspendedPosition ?? 0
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
        self.systemListeners = PropertyListeners(queue: queue)
        systemListeners.add(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
            self?.defaultOutputChanged()
        }
        systemListeners.add(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices) { [weak self] in
            self?.deviceListChanged()
        }
    }
    
    deinit {
        tearDownRenderer()
    }
    
    /// Configures the engine with a device.
    /// Every track plays on this device instead of one the engine chooses.
    public func configure(device: AudioDevice, useExclusiveMode: Bool = true) throws {
        self.configuredDevice = device
        self.device = device
    }
    
    /// Chooses the output tracks play on, by its UID; nil plays on the default output.
    ///
    /// While the chosen output is gone (a DAC switched off), tracks play on the default
    /// output instead. When it comes back, the engine moves to it as soon as it is not
    /// playing: a paused track lets go of the output it holds, and Play continues on
    /// the chosen one from the same position. A track that is playing is never
    /// interrupted for it.
    ///
    /// Choosing an output while a track plays moves it there at once, from the same
    /// position, after a short silence. If the chosen output cannot play it, the engine
    /// pauses, keeps the position and reports the error. Choosing the default output
    /// takes effect with the next track.
    public func setPreferredOutput(uid: String?) {
        preferredOutputUID = uid
        configuredDevice = nil
        guard uid != nil else {
            followDefaultOutput = true
            return
        }
        moveToTheChosenOutput(whilePlaying: true)
    }
    
    /// Plays an audio file with TRUE bit-perfect playback. The completion is called
    /// before this method returns.
    ///
    /// Any next track set before is cleared: set it again with `setNextTrack(url:)`.
    public func play(url: URL, useExclusiveMode: Bool = true, completion: ((Error?) -> Void)? = nil) {
        stop()
        do {
            try startTrack(url: url, useExclusiveMode: useExclusiveMode, at: 0)
            completion?(nil)
            trackChangeSubject.send(TrackChange(url: url, transition: .started))
        } catch {
            completion?(error)
        }
    }
    
    /// Sets the track to play when the current one ends, replacing any set before; nil
    /// clears it.
    ///
    /// When it reads into the same samples as the current track (same sample rate, bit
    /// depth and channel count, as on most albums), it follows with no gap: the output
    /// keeps running and its first sample comes right after the last one of the current
    /// track. Otherwise, once the current track has ended, the output is reconfigured
    /// for it (a short silence) and the new playback status tells its format.
    ///
    /// - Throws: `BitPerfectError.unsupportedFormat` when the file's format is not
    ///   supported; the next track is then cleared.
    public func setNextTrack(url: URL?) throws {
        nextURL = nil
        nextMetadata = nil
        if let url = url {
            let format = formatDetector.detectFormat(url: url)
            guard formatDetector.isSupported(format: format) else {
                queueNextTrack()
                throw BitPerfectError.unsupportedFormat
            }
            nextURL = url
            nextMetadata = loadMetadata(url)
        }
        queueNextTrack()
    }
    
    /// Pauses playback.
    public func pause() {
        guard isPlaying else { return }
        
        audioUnitRenderer?.stop()
        isPlaying = false
        stateSubject.send(.paused)
        scheduleOutputRelease()
    }
    
    /// Resumes playback. After the track has finished, plays it again from the start.
    public func resume() throws {
        guard !isPlaying else { return }
        
        if let renderer = audioUnitRenderer {
            cancelOutputRelease()
            try renderer.start()
            isPlaying = true
            stateSubject.send(.playing)
        } else if let position = suspendedPosition, let url = currentFileURL {
            try startTrack(url: url, useExclusiveMode: useExclusiveModeValue, at: position)
        } else if stateSubject.value == .finished, let url = currentFileURL {
            try startTrack(url: url, useExclusiveMode: useExclusiveModeValue, at: 0)
            trackChangeSubject.send(TrackChange(url: url, transition: .started))
        }
    }
    
    /// Stops playback.
    public func stop() {
        tearDownRenderer()
        isPlaying = false
        currentFileURL = nil
        nextURL = nil
        nextMetadata = nil
        fallbackReason = nil
        suspendedPosition = nil
        durationValue = 0
        stateSubject.send(.stopped)
        statusSubject.send(nil)
    }
    
    /// Seeks to a specific time.
    public func seek(to position: TimeInterval) throws {
        if audioUnitRenderer == nil, suspendedPosition != nil {
            // Not holding the output: play from there when resumed
            suspendedPosition = max(0, min(position, durationValue))
            return
        }
        guard let renderer = audioUnitRenderer else {
            throw BitPerfectError.operationFailed("No audio renderer available")
        }
        
        try renderer.seek(to: position)
    }
    
    // MARK: - Next track
    
    /// Hands the next track to the renderer when it can follow with no gap. Otherwise,
    /// or when no output is held now, it is started when the current track ends (or
    /// queued again when playback resumes).
    private func queueNextTrack() {
        guard let renderer = audioUnitRenderer else { return }
        guard let url = nextURL else {
            renderer.clearNext()
            return
        }
        do {
            if try renderer.queueNext(url: url, metadata: nextMetadata) {
                Log.engine.info("Next track follows with no gap: \(url.lastPathComponent)")
            } else {
                renderer.clearNext()
                Log.engine.info("Next track has another format: the output is reconfigured for it when this track ends (\(url.lastPathComponent))")
            }
        } catch {
            renderer.clearNext()
            Log.engine.warning("Could not queue the next track, it starts when this track ends: \(error.localizedDescription)")
        }
    }
    
    /// The queued track is now heard: it becomes the current one.
    private func nextTrackStartedWithoutGap() {
        guard let renderer = audioUnitRenderer, let url = renderer.currentURL else { return }
        currentFileURL = url
        currentMetadata = nextMetadata
        nextURL = nil
        nextMetadata = nil
        durationValue = renderer.duration
        endOfTrackSeen = false
        publishStatus()
        Log.engine.info("Gapless transition to \(url.lastPathComponent)")
        trackChangeSubject.send(TrackChange(url: url, transition: .gapless))
    }
    
    /// The current track ended and the next one needs the output reconfigured: start it
    /// like any track, so its status tells its own format.
    private func startNextTrackAfterReconfiguring(_ url: URL) {
        let previousSummary = playbackStatus?.summary
        tearDownRenderer()
        isPlaying = false
        nextURL = nil
        nextMetadata = nil
        do {
            try startTrack(url: url, useExclusiveMode: useExclusiveModeValue, at: 0)
            Log.engine.info("Output reconfigured for \(url.lastPathComponent): \(previousSummary ?? "unknown") → \(playbackStatus?.summary ?? "unknown")")
            trackChangeSubject.send(TrackChange(url: url, transition: .reconfigured))
        } catch {
            Log.engine.error("Could not start the next track \(url.lastPathComponent): \(error.localizedDescription)")
            stateSubject.send(.finished)
            statusSubject.send(nil)
            errorSubject.send(error as? BitPerfectError ?? .operationFailed(error.localizedDescription))
        }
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
        
        // Get metadata. Without it, nothing from the previous track may be kept.
        do {
            self.currentMetadata = try decoder.metadata(from: url)
        } catch {
            self.currentMetadata = nil
            Log.engine.warning("Could not load metadata: \(error.localizedDescription)")
        }
        
        self.currentFileURL = url
        self.useExclusiveModeValue = useExclusiveMode
        
        let device = try outputDevice()
        outputNameLock.lock()
        outputNameValue = device.name
        outputNameLock.unlock()
        
        // Log device info (detailed logging happens in AudioUnitRenderer.initialize)
        Log.engine.info("Preparing playback (the status is reported once the device is configured)")
        
        let renderer = AudioUnitRenderer()
        do {
            try configureAndStart(renderer, device: device, url: url, useExclusiveMode: useExclusiveMode, at: position)
        } catch {
            if case BitPerfectError.deviceNotResponding = error {
                renderer.audioServiceStoppedAnswering()
            }
            renderer.close()
            throw error
        }
        
        audioUnitRenderer = renderer
        self.device = device
        followDefaultOutput = false
        suspendedPosition = nil
        durationValue = renderer.duration
        isPlaying = true
        stateSubject.send(.playing)
        publishStatus()
        startEndOfTrackTimer()
        startMonitoring(device)
        // Resuming after the output was released: the next track is queued again
        queueNextTrack()
    }
    
    /// Takes the device, sets its rate and format for the file, and starts the output
    /// at `position`. The caller closes the renderer when this throws.
    private func configureAndStart(_ renderer: AudioUnitRenderer, device: AudioDevice, url: URL, useExclusiveMode: Bool, at position: TimeInterval) throws {
        // Exclusive mode before any rate or format change, so no other app's audio runs
        // on the device while it changes
        if useExclusiveMode {
            try renderer.takeExclusiveMode(of: device)
        }
        
        // The file's sample rate, from the metadata just read rather than opening the
        // file once more
        let sampleRateManager = SampleRateManager()
        let fileSampleRate: Double
        if let rate = currentMetadata?.sampleRate, rate > 0 {
            fileSampleRate = rate
        } else {
            fileSampleRate = try sampleRateManager.detectSourceRate(from: url)
        }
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
        
        renderer.metering.value = isChannelMeteringEnabled ? 1 : 0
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
        
        if position > 0 {
            try renderer.seek(to: position)
        }
        try renderer.start()
    }
    
    /// The device for the next track: the configured one; otherwise the chosen output
    /// while it is there; otherwise the last track's
    /// device while it is still there (unless the default output changed since);
    /// otherwise the current default output.
    private func outputDevice() throws -> AudioDevice {
        if let configured = configuredDevice {
            return configured
        }
        let manager = AudioDeviceManager()
        if let uid = preferredOutputUID,
           let preferred = try? manager.device(withUID: uid),
           preferred.isOutput,
           DeviceMonitor.isAlive(preferred.id) {
            return preferred
        }
        let previous = device.flatMap { previous -> AudioDevice? in
            guard DeviceMonitor.isAlive(previous.id) else { return nil }
            return try? manager.device(withID: previous.id)
        }
        if !followDefaultOutput, let previous = previous {
            return previous
        }
        if let defaultOutput = try? manager.defaultOutputDevice() {
            return defaultOutput
        }
        if let previous = previous {
            return previous
        }
        throw BitPerfectError.deviceNotFound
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
            // Reinitializing dropped the queued next track
            queueNextTrack()
            
            Log.engine.info("Automatic retry successful - playing at \(retryRate)Hz")
        } catch {
            Log.engine.error("Automatic retry failed: \(error.localizedDescription)")
            stop()
        }
    }
    
    // MARK: - End of track
    
    /// The render thread cannot call out, so the engine polls the renderer: for the
    /// queued next track being heard, and for every frame having been handed to the
    /// output.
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
        guard isPlaying, let renderer = audioUnitRenderer else {
            endOfTrackSeen = false
            return
        }
        if renderer.advanceIfNextStarted() {
            nextTrackStartedWithoutGap()
            return
        }
        guard renderer.hasReachedEnd else {
            endOfTrackSeen = false
            return
        }
        // The last frames are in the device's buffer: give them one more interval
        guard endOfTrackSeen else {
            endOfTrackSeen = true
            return
        }
        if let next = nextURL {
            startNextTrackAfterReconfiguring(next)
        } else {
            finishTrack()
        }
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
    
    // MARK: - Long pauses
    
    private func scheduleOutputRelease() {
        cancelOutputRelease()
        guard let delay = exclusiveReleaseDelay else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.releaseOutputAfterPause()
        }
        releaseWorkItem = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }
    
    private func cancelOutputRelease() {
        releaseWorkItem?.cancel()
        releaseWorkItem = nil
    }
    
    /// Paused long enough: give the output back to the system, keep the position.
    private func releaseOutputAfterPause() {
        guard !isPlaying, let renderer = audioUnitRenderer else { return }
        let position = renderer.currentPosition
        tearDownRenderer()
        suspendedPosition = position
        statusSubject.send(nil)
        Log.engine.info("Paused for \(Int(exclusiveReleaseDelay ?? 0))s: released the output so other apps can play")
    }
    
    // MARK: - Device changes
    
    private func startMonitoring(_ device: AudioDevice) {
        deviceMonitor?.stop()
        let deviceID = device.id
        deviceMonitor = DeviceMonitor(
            deviceID: deviceID,
            channels: UInt32(max(device.channels, 1)),
            queue: queue
        ) { [weak self] event in
            self?.handleDeviceEvent(event, deviceID: deviceID)
        }
    }
    
    private func handleDeviceEvent(_ event: DeviceMonitor.Event, deviceID: AudioDeviceID) {
        // Ignore a notification queued before the monitor was stopped or replaced
        guard deviceMonitor?.deviceID == deviceID, let renderer = audioUnitRenderer else { return }
        
        switch event {
        case .disappeared:
            outputDisconnected()
        case .configurationChanged:
            // The rate, exclusive access, volume or mute changed: keep the status true
            renderer.refreshStatus()
            publishStatus()
        }
    }
    
    /// The output went away mid-track. Nothing switches to another output on its own:
    /// the engine pauses, keeps the position and reports the disconnection.
    private func outputDisconnected() {
        let name = device?.name ?? "output"
        let position = audioUnitRenderer?.currentPosition ?? 0
        Log.engine.error("Output disconnected: \(name)")
        
        tearDownRenderer()
        isPlaying = false
        device = nil
        suspendedPosition = position
        stateSubject.send(.paused)
        statusSubject.send(nil)
        errorSubject.send(.deviceDisconnected(name: name))
    }
    
    /// A device came or went. When the chosen output is back, move to it unless a track
    /// is playing.
    private func deviceListChanged() {
        guard preferredOutputUID != nil else { return }
        moveToTheChosenOutput(whilePlaying: false)
    }
    
    /// Lets go of the output in use when the chosen one should play instead. A paused
    /// track continues on the chosen output when resumed; a playing one (only when
    /// `whilePlaying`) is started there again at once from the same position.
    private func moveToTheChosenOutput(whilePlaying: Bool) {
        guard let renderer = audioUnitRenderer,
              let current = device,
              let url = currentFileURL,
              whilePlaying || !isPlaying,
              let target = try? outputDevice(),
              target.uid != current.uid else {
            return
        }
        let wasPlaying = isPlaying
        let position = renderer.currentPosition
        Log.engine.info("Moving from \(current.name) to the chosen output \(target.name)")
        
        tearDownRenderer()
        isPlaying = false
        suspendedPosition = position
        statusSubject.send(nil)
        guard wasPlaying else { return }
        
        do {
            try startTrack(url: url, useExclusiveMode: useExclusiveModeValue, at: position)
        } catch {
            Log.engine.error("Could not play on \(target.name): \(error.localizedDescription)")
            stateSubject.send(.paused)
            errorSubject.send(error as? BitPerfectError ?? .operationFailed(error.localizedDescription))
        }
    }
    
    private func defaultOutputChanged() {
        if audioUnitRenderer == nil || !isExclusiveMode {
            followDefaultOutput = true
            Log.engine.info("Default output changed: the next track plays on it")
        } else {
            Log.engine.debug("Default output changed while \(device?.name ?? "the output") is held in exclusive mode; staying on it")
        }
    }
    
    // MARK: - Helpers
    
    /// The file's metadata, or nil when it cannot be read.
    private func loadMetadata(_ url: URL) -> AudioMetadata? {
        let format = formatDetector.detectFormat(url: url)
        guard let decoder = formatDetector.decoder(for: format) else { return nil }
        do {
            return try decoder.metadata(from: url)
        } catch {
            Log.engine.warning("Could not load metadata: \(error.localizedDescription)")
            return nil
        }
    }
    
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
        cancelOutputRelease()
        endOfTrackTimer?.cancel()
        endOfTrackTimer = nil
        deviceMonitor?.stop()
        deviceMonitor = nil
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
