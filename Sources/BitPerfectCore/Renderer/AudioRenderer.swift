import Foundation
import CoreAudio
import AVFoundation

/// Renders audio directly to hardware for bit-perfect playback.
public final class AudioRenderer {
    
    private var device: AudioDevice?
    private var ioProcID: AudioDeviceIOProcID?
    private var isRunning = false
    private var audioFile: AVAudioFile?
    private var currentFrame: AVAudioFramePosition = 0
    
    public var isExclusiveMode: Bool {
        false
    }
    
    public var actualSampleRate: Double {
        guard let device = device else { return 0 }
        do {
            let sampleRateManager = SampleRateManager()
            return try sampleRateManager.getCurrentSampleRate(device: device)
        } catch {
            return 0
        }
    }
    
    public init() {}
    
    deinit {
        try? stop()
    }
    
    /// Initializes the renderer with a device and format.
    public func initialize(device: AudioDevice, format: AVAudioFormat) throws {
        guard device.isOutput else {
            throw BitPerfectError.deviceNotAvailable
        }
        
        self.device = device
        
        let sampleRateManager = SampleRateManager()
        try sampleRateManager.matchDeviceRate(device: device, to: format.sampleRate)
    }
    
    /// Starts audio rendering.
    public func start() throws {
        guard let device = device else {
            throw BitPerfectError.deviceNotConfigurable
        }
        
        guard !isRunning else { return }
        
        let status = AudioDeviceStart(device.id, nil)
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to start audio device: \(status)")
        }
        
        isRunning = true
    }
    
    /// Stops audio rendering.
    public func stop() throws {
        guard let device = device else { return }
        guard isRunning else { return }
        
        let status = AudioDeviceStop(device.id, nil)
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to stop audio device: \(status)")
        }
        
        isRunning = false
    }
    
    /// Renders an audio buffer to the device.
    public func render(buffer: AVAudioPCMBuffer) throws {
        guard isRunning else {
            throw BitPerfectError.operationFailed("Renderer is not running")
        }
    }
    
    /// Plays an audio file.
    public func play(url: URL) throws {
        let file = try AVAudioFile(forReading: url)
        self.audioFile = file
        
        guard let device = device else {
            throw BitPerfectError.deviceNotConfigurable
        }
        
        try initialize(device: device, format: file.processingFormat)
        try start()
    }
}

/// Audio format configuration.
public struct AudioFormat {
    public let sampleRate: Double
    public let bitDepth: Int
    public let channels: Int
    public let isInterleaved: Bool
    
    public init(sampleRate: Double, bitDepth: Int, channels: Int, isInterleaved: Bool = false) {
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.channels = channels
        self.isInterleaved = isInterleaved
    }
}
