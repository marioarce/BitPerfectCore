import Foundation
import AVFoundation
import Combine

/// Main orchestrator for bit-perfect audio playback.
public final class BitPerfectEngine {
    
    private var renderer: AudioRenderer
    private var device: AudioDevice?
    private var audioFile: AVAudioFile?
    private var selectedFormat: AVAudioFormat?
    private var deviceBufferSize: AVAudioFrameCount = 512
    private var isPlaying = false
    private var currentFrame: AVAudioFramePosition = 0
    private var playbackTimer: Timer?
    private var formatDetector: FormatDetector
    private var currentMetadata: AudioMetadata?
    private var feedQueue = DispatchQueue(label: "com.bitperfect.feedqueue", qos: .userInitiated)
    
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
        
        let file: AVAudioFile
        do {
            file = try decoder.decode(url: url)
            self.currentMetadata = try? decoder.metadata(from: url)
        } catch {
            completion?(error)
            return
        }
        
        self.audioFile = file
        self.currentFrame = 0
        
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
        
        // TEMPORARY: Use processingFormat to verify playback works
        // TODO: Implement ExtAudioFileRead for true bit-perfect playback
        let selectedFormat: AVAudioFormat
        if device.isOpticalOutput {
            print("💿 Optical digital output detected: \(device.name)")
            print("   TEMPORARY: Using processingFormat (32-bit float) - NOT bit-perfect yet")
            selectedFormat = file.processingFormat
        } else if device.isBuiltIn {
            print("📱 Built-in device detected: \(device.name)")
            print("   Using processingFormat (32-bit float)")
            selectedFormat = file.processingFormat
        } else {
            print("🎧 External DAC detected: \(device.name)")
            print("   TEMPORARY: Using processingFormat (32-bit float) - NOT bit-perfect yet")
            selectedFormat = file.processingFormat
        }
        
        print("   File format: \(selectedFormat.sampleRate)Hz, \(selectedFormat.commonFormat.rawValue), \(selectedFormat.channelCount)ch")
        
        self.selectedFormat = selectedFormat
        
        do {
            try renderer.initialize(device: device, format: selectedFormat, useExclusiveMode: useExclusiveMode)
            
            // Get the actual device buffer size from the renderer
            self.deviceBufferSize = renderer.bufferSize
            
            try startPlayback()
            completion?(nil)
        } catch {
            completion?(error)
        }
    }
    
    /// Starts playback.
    private func startPlayback() throws {
        guard audioFile != nil else {
            throw BitPerfectError.operationFailed("No audio file loaded")
        }
        
        isPlaying = true
        stateSubject.send(.playing)
        
        try renderer.start()
        
        feedQueue.async { [weak self] in
            self?.feedAudioBuffers()
        }
    }
    
    /// Feeds audio buffers to the renderer.
    private func feedAudioBuffers() {
        print("🔄 feedAudioBuffers: Starting buffer feed loop")
        
        guard let file = audioFile else {
            print("❌ feedAudioBuffers: audioFile is nil")
            return
        }
        
        guard let format = selectedFormat else {
            print("❌ feedAudioBuffers: selectedFormat is nil")
            return
        }
        
        print("📁 File: \(file.length) frames")
        print("   File format: \(file.fileFormat.sampleRate)Hz, \(file.fileFormat.commonFormat.rawValue)")
        print("   Selected format: \(format.sampleRate)Hz, \(format.commonFormat.rawValue)")
        print("📦 Using device buffer size: \(deviceBufferSize) frames")
        
        var bufferCount = 0
        while isPlaying && currentFrame < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: deviceBufferSize) else {
                print("❌ Failed to allocate PCM buffer")
                return
            }
            
            file.framePosition = currentFrame
            
            do {
                try file.read(into: buffer)
                
                if buffer.frameLength > 0 {
                    bufferCount += 1
                    if bufferCount <= 5 {
                        print("📖 Read buffer #\(bufferCount): \(buffer.frameLength) frames from position \(currentFrame)")
                    }
                    
                    try renderer.enqueueBuffer(buffer)
                    currentFrame += AVAudioFramePosition(buffer.frameLength)
                    
                    if bufferCount <= 5 {
                        print("✅ Buffer #\(bufferCount) enqueued successfully")
                    }
                } else {
                    print("⚠️ Read 0 frames, ending feed loop")
                    break
                }
            } catch {
                print("❌ Error reading/enqueueing buffer: \(error)")
                return
            }
            
            Thread.sleep(forTimeInterval: 0.05)
        }
        
        print("🏁 feedAudioBuffers: Loop ended. Total buffers fed: \(bufferCount)")
        
        if currentFrame >= file.length {
            DispatchQueue.main.async { [weak self] in
                self?.stateSubject.send(.finished)
                self?.isPlaying = false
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
    public func resume() throws {
        guard !isPlaying, audioFile != nil else { return }
        
        isPlaying = true
        stateSubject.send(.playing)
        
        try renderer.start()
        
        feedQueue.async { [weak self] in
            self?.feedAudioBuffers()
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
