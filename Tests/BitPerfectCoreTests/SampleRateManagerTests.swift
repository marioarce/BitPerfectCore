import XCTest
@testable import BitPerfectCore

final class SampleRateManagerTests: XCTestCase {
    
    var sampleRateManager: SampleRateManager!
    var deviceManager: AudioDeviceManager!
    
    override func setUp() {
        super.setUp()
        sampleRateManager = SampleRateManager()
        deviceManager = AudioDeviceManager()
    }
    
    override func tearDown() {
        sampleRateManager = nil
        deviceManager = nil
        super.tearDown()
    }
    
    func testGetCurrentSampleRate() throws {
        let device = try requireDefaultOutputDevice(deviceManager)
        let sampleRate = try sampleRateManager.getCurrentSampleRate(device: device)
        
        XCTAssertGreaterThan(sampleRate, 0, "Sample rate should be greater than 0")
        // Compare with what the device itself offers: DACs can idle at rates outside the
        // usual list (the CXA81 idles at 705.6 kHz).
        let available = try sampleRateManager.getAvailableSampleRates(device: device)
        XCTAssertTrue(
            available.contains { abs($0 - sampleRate) < AudioConstants.sampleRateComparisonTolerance },
            "The current rate \(sampleRate) Hz should be one the device offers: \(available)"
        )
    }
    
    func testGetAvailableSampleRates() throws {
        let device = try requireDefaultOutputDevice(deviceManager)
        let sampleRates = try sampleRateManager.getAvailableSampleRates(device: device)
        
        XCTAssertFalse(sampleRates.isEmpty, "Should have at least one available sample rate")
        XCTAssertTrue(sampleRates.allSatisfy { $0 > 0 }, "All sample rates should be positive")
    }
    
    func testValidateCompatibility() throws {
        let device = try requireDefaultOutputDevice(deviceManager)
        
        if device.supportedSampleRates.contains(44100) {
            XCTAssertTrue(sampleRateManager.validateCompatibility(device: device, sampleRate: 44100))
        }
        
        XCTAssertFalse(sampleRateManager.validateCompatibility(device: device, sampleRate: 999999))
    }
}
