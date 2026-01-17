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
        let device = try deviceManager.defaultOutputDevice()
        let sampleRate = try sampleRateManager.getCurrentSampleRate(device: device)
        
        XCTAssertGreaterThan(sampleRate, 0, "Sample rate should be greater than 0")
        XCTAssertTrue([44100, 48000, 88200, 96000, 176400, 192000].contains(sampleRate),
                     "Sample rate should be a common value")
    }
    
    func testGetAvailableSampleRates() throws {
        let device = try deviceManager.defaultOutputDevice()
        let sampleRates = try sampleRateManager.getAvailableSampleRates(device: device)
        
        XCTAssertFalse(sampleRates.isEmpty, "Should have at least one available sample rate")
        XCTAssertTrue(sampleRates.allSatisfy { $0 > 0 }, "All sample rates should be positive")
    }
    
    func testValidateCompatibility() throws {
        let device = try deviceManager.defaultOutputDevice()
        
        if device.supportedSampleRates.contains(44100) {
            XCTAssertTrue(sampleRateManager.validateCompatibility(device: device, sampleRate: 44100))
        }
        
        XCTAssertFalse(sampleRateManager.validateCompatibility(device: device, sampleRate: 999999))
    }
}
