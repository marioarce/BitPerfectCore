import Foundation
import CoreAudio
import AudioToolbox
import Accelerate

/// Device capability tester for determining real max sample rates
/// Uses test tone playback with user verification to detect actual device capabilities
/// Especially important for S/PDIF devices that cannot report sink capabilities
public class DeviceCapabilityTester {
    
    // MARK: - Configuration
    
    private let testToneDuration: TimeInterval = 2.0  // 2 seconds
    private let testToneFrequency: Double = 1000.0    // 1kHz sine wave
    private let testToneAmplitude: Float = 0.3        // -10dB (safe level)
    
    // MARK: - State
    
    private var audioUnit: AudioUnit?
    private var isPlaying = false
    private var testBuffer: [Float] = []
    private var currentFrame: Int = 0
    private var totalFrames: Int = 0
    
    // MARK: - Backup/Restore State
    
    private var originalSampleRate: Double?
    private var testDevice: AudioDevice?
    
    /// Identifies the running test. `startTest` and `cancelTest` change it, so a tone
    /// timer or a user answer that belongs to an earlier test is ignored.
    /// Read and written on the main queue only.
    private var testGeneration = 0
    
    // MARK: - Singleton
    
    public static let shared = DeviceCapabilityTester()
    
    private init() {}
    
    // MARK: - Test Workflow
    
    /// Start capability test for a device
    /// Tests from highest to lowest supported sample rate
    /// Calls completion with verified max rate (or nil if all fail)
    ///
    /// - Parameters:
    ///   - device: The audio device to test
    ///   - userPrompt: Callback to ask user if they hear audio (returns true if yes)
    ///   - completion: Called with verified max sample rate (or nil)
    ///
    /// Call on the main queue. Starting a new test ends the previous one.
    public func startTest(
        for device: AudioDevice,
        userPrompt: @escaping (Double, @escaping (Bool) -> Void) -> Void,
        completion: @escaping (Double?) -> Void
    ) {
        // A test still running is ended first, so its device gets its own rate back
        // before the backup below reads the rate
        if testDevice != nil {
            stopPlayback()
            restoreDeviceSettings()
        }
        
        testGeneration += 1
        let generation = testGeneration
        
        // Backup current device sample rate before testing
        backupDeviceSettings(device: device)
        
        // Get device's reported supported rates (sorted high to low)
        let supportedRates = device.supportedSampleRates.sorted(by: >)
        
        Log.device.info("Starting capability test for: \(device.name)")
        let backedUpRate = originalSampleRate ?? 0
        Log.device.debug("Original rate: \(backedUpRate)Hz | Testing: \(supportedRates.map { "\($0)Hz" }.joined(separator: ", "))")
        
        // Test from highest to lowest
        testNextRate(
            device: device,
            rates: supportedRates,
            index: 0,
            generation: generation,
            userPrompt: userPrompt,
            completion: completion
        )
    }
    
    private func testNextRate(
        device: AudioDevice,
        rates: [Double],
        index: Int,
        generation: Int,
        userPrompt: @escaping (Double, @escaping (Bool) -> Void) -> Void,
        completion: @escaping (Double?) -> Void
    ) {
        // A cancelled or replaced test stops here
        guard generation == testGeneration else { return }
        
        guard index < rates.count else {
            // All rates failed - shouldn't happen
            Log.device.warning("All sample rates failed test")
            restoreDeviceSettings()
            completion(nil)
            return
        }
        
        let rate = rates[index]
        Log.device.info("Testing sample rate: \(rate)Hz")
        
        // Generate and play test tone at this rate
        playTestTone(at: rate, device: device, generation: generation) { [weak self] success in
            guard let self = self, generation == self.testGeneration else { return }
            
            if !success {
                Log.device.error("Failed to play test tone at \(rate)Hz")
                // Try next lower rate
                self.testNextRate(
                    device: device,
                    rates: rates,
                    index: index + 1,
                    generation: generation,
                    userPrompt: userPrompt,
                    completion: completion
                )
                return
            }
            
            // Ask user if they heard clear audio
            userPrompt(rate) { userHearsAudio in
                // An answer to a test that was cancelled or replaced is ignored
                guard generation == self.testGeneration else { return }
                
                if userHearsAudio {
                    // Success! This is the max rate
                    Log.device.info("Verified max sample rate: \(rate)Hz")
                    self.restoreDeviceSettings()
                    completion(rate)
                } else {
                    // Try next lower rate
                    Log.device.info("User did not hear clear audio at \(rate)Hz")
                    self.testNextRate(
                        device: device,
                        rates: rates,
                        index: index + 1,
                        generation: generation,
                        userPrompt: userPrompt,
                        completion: completion
                    )
                }
            }
        }
    }
    
    // MARK: - Test Tone Playback
    
    private func playTestTone(
        at sampleRate: Double,
        device: AudioDevice,
        generation: Int,
        completion: @escaping (Bool) -> Void
    ) {
        // Generate test tone
        let frames = Int(sampleRate * testToneDuration)
        testBuffer = generateSineWave(
            frequency: testToneFrequency,
            sampleRate: sampleRate,
            frameCount: frames,
            amplitude: testToneAmplitude
        )
        
        currentFrame = 0
        totalFrames = frames
        
        // Create and configure AudioUnit for playback
        do {
            try setupAudioUnit(device: device, sampleRate: sampleRate)
            try startPlayback()
            
            // Wait for playback to complete. The timer runs on the main queue, like
            // startTest and cancelTest, and does nothing if the test was cancelled or
            // replaced meanwhile: stopping now would cut the tone of a newer test.
            DispatchQueue.main.asyncAfter(deadline: .now() + testToneDuration + 0.5) { [weak self] in
                guard let self = self, generation == self.testGeneration else { return }
                self.stopPlayback()
                completion(true)
            }
        } catch {
            Log.device.error("Failed to play test tone: \(error.localizedDescription)")
            stopPlayback()
            // Call completion on main thread for UI updates
            DispatchQueue.main.async {
                completion(false)
            }
        }
    }
    
    // MARK: - AudioUnit Setup
    
    private func setupAudioUnit(device: AudioDevice, sampleRate: Double) throws {
        // Clean up existing AudioUnit
        if let existingUnit = audioUnit {
            AudioUnitUninitialize(existingUnit)
            AudioComponentInstanceDispose(existingUnit)
            audioUnit = nil
        }
        
        // Create AudioUnit
        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        
        guard let component = AudioComponentFindNext(nil, &desc) else {
            throw BitPerfectError.operationFailed("Failed to find HAL output component")
        }
        
        var unit: AudioUnit?
        var status = AudioComponentInstanceNew(component, &unit)
        guard status == noErr, let audioUnit = unit else {
            throw BitPerfectError.operationFailed("Failed to create AudioUnit: \(status)")
        }
        self.audioUnit = audioUnit
        
        // Set device
        var deviceID = device.id
        status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to set device: \(status)")
        }
        
        // CRITICAL: Set the device's actual sample rate before configuring AudioUnit
        // This changes the device format that will be visible in MIDI Setup
        let sampleRateManager = SampleRateManager()
        try sampleRateManager.setDeviceSampleRate(device.id, sampleRate: sampleRate)
        Log.device.debug("Device sample rate set to \(sampleRate)Hz")
        
        // Configure format (32-bit float stereo)
        var format = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        
        status = AudioUnitSetProperty(
            audioUnit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            0,
            &format,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to set format: \(status)")
        }
        
        // Set render callback
        var callbackStruct = AURenderCallbackStruct(
            inputProc: { (
                inRefCon,
                ioActionFlags,
                inTimeStamp,
                inBusNumber,
                inNumberFrames,
                ioData
            ) -> OSStatus in
                let tester = Unmanaged<DeviceCapabilityTester>.fromOpaque(inRefCon).takeUnretainedValue()
                return tester.renderCallback(
                    ioActionFlags: ioActionFlags,
                    inTimeStamp: inTimeStamp,
                    inBusNumber: inBusNumber,
                    inNumberFrames: inNumberFrames,
                    ioData: ioData
                )
            },
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        
        status = AudioUnitSetProperty(
            audioUnit,
            kAudioUnitProperty_SetRenderCallback,
            kAudioUnitScope_Input,
            0,
            &callbackStruct,
            UInt32(MemoryLayout<AURenderCallbackStruct>.size)
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to set render callback: \(status)")
        }
        
        // Initialize AudioUnit
        status = AudioUnitInitialize(audioUnit)
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to initialize AudioUnit: \(status)")
        }
    }
    
    private func startPlayback() throws {
        guard let audioUnit = audioUnit else {
            throw BitPerfectError.operationFailed("AudioUnit not initialized")
        }
        
        let status = AudioOutputUnitStart(audioUnit)
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to start AudioUnit: \(status)")
        }
        
        isPlaying = true
        Log.device.debug("Test tone playback started")
    }
    
    private func stopPlayback() {
        guard let audioUnit = audioUnit, isPlaying else { return }
        
        AudioOutputUnitStop(audioUnit)
        AudioUnitUninitialize(audioUnit)
        AudioComponentInstanceDispose(audioUnit)
        
        self.audioUnit = nil
        isPlaying = false
        
        Log.device.debug("Test tone playback stopped")
    }
    
    // MARK: - Render Callback
    
    private func renderCallback(
        ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        inTimeStamp: UnsafePointer<AudioTimeStamp>,
        inBusNumber: UInt32,
        inNumberFrames: UInt32,
        ioData: UnsafeMutablePointer<AudioBufferList>?
    ) -> OSStatus {
        guard let bufferList = ioData else { return noErr }
        
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            
            let frameCount = Int(inNumberFrames)
            let floatData = data.assumingMemoryBound(to: Float.self)
            
            // Fill buffer with test tone (or silence if done)
            for frame in 0..<frameCount {
                let value: Float
                if currentFrame < totalFrames {
                    value = testBuffer[currentFrame]
                    currentFrame += 1
                } else {
                    value = 0.0  // Silence after test tone completes
                }
                
                // Stereo: same value for both channels
                floatData[frame * 2] = value
                floatData[frame * 2 + 1] = value
            }
        }
        
        return noErr
    }
    
    // MARK: - Sine Wave Generation
    
    /// Generate a sine wave using vDSP for efficiency
    private func generateSineWave(
        frequency: Double,
        sampleRate: Double,
        frameCount: Int,
        amplitude: Float
    ) -> [Float] {
        var samples = [Float](repeating: 0, count: frameCount)
        
        // Generate phase values
        var phase = [Float](repeating: 0, count: frameCount)
        let phaseIncrement = Float(2.0 * .pi * frequency / sampleRate)
        
        for i in 0..<frameCount {
            phase[i] = Float(i) * phaseIncrement
        }
        
        // Calculate sine using vDSP (faster than loop)
        var count = Int32(frameCount)
        vvsinf(&samples, phase, &count)
        
        // Apply amplitude
        var amp = amplitude
        vDSP_vsmul(samples, 1, &amp, &samples, 1, vDSP_Length(frameCount))
        
        return samples
    }
    
    // MARK: - Backup/Restore Methods
    
    /// Backup the current device settings before testing
    private func backupDeviceSettings(device: AudioDevice) {
        let sampleRateManager = SampleRateManager()
        do {
            originalSampleRate = try sampleRateManager.getCurrentSampleRate(device: device)
            testDevice = device
            let rate = originalSampleRate ?? 0
            Log.device.debug("Backed up device settings: original rate \(rate)Hz")
        } catch {
            Log.device.warning("Failed to backup device settings: \(error.localizedDescription)")
            originalSampleRate = nil
            testDevice = nil
        }
    }
    
    /// Restore the original device settings after testing
    private func restoreDeviceSettings() {
        guard let device = testDevice,
              let originalRate = originalSampleRate else {
            Log.device.warning("No device settings to restore")
            return
        }
        
        let sampleRateManager = SampleRateManager()
        do {
            try sampleRateManager.setDeviceSampleRate(device.id, sampleRate: originalRate)
            Log.device.info("Restored device sample rate to \(originalRate)Hz")
            
            // Clear backup state
            originalSampleRate = nil
            testDevice = nil
        } catch {
            Log.device.warning("Failed to restore device settings: \(error.localizedDescription)")
        }
    }
    
    /// Cancels the running test: stops the tone, restores the device's sample rate, and
    /// makes any pending tone timer or user answer of that test do nothing.
    /// Call on the main queue.
    public func cancelTest() {
        Log.device.info("Test cancelled - restoring device settings")
        testGeneration += 1
        stopPlayback()
        restoreDeviceSettings()
    }
}
