import XCTest
@testable import BitPerfectCore

final class AudioDeviceTests: XCTestCase {
    
    func testAudioDeviceInitialization() {
        let device = AudioDevice(
            id: 1,
            name: "Test Device",
            manufacturer: "Test Manufacturer",
            uid: "test-uid",
            supportedSampleRates: [44100, 48000, 96000],
            supportedBitDepths: [16, 24],
            channels: 2,
            isDefault: true,
            isInput: false,
            isOutput: true
        )
        
        XCTAssertEqual(device.id, 1)
        XCTAssertEqual(device.name, "Test Device")
        XCTAssertEqual(device.manufacturer, "Test Manufacturer")
        XCTAssertEqual(device.uid, "test-uid")
        XCTAssertEqual(device.channels, 2)
        XCTAssertTrue(device.isDefault)
        XCTAssertFalse(device.isInput)
        XCTAssertTrue(device.isOutput)
    }
    
    func testSupportsSampleRate() {
        let device = AudioDevice(
            id: 1,
            name: "Test Device",
            manufacturer: "Test",
            uid: "test",
            supportedSampleRates: [44100, 48000, 96000],
            supportedBitDepths: [16, 24],
            channels: 2,
            isDefault: false,
            isInput: false,
            isOutput: true
        )
        
        XCTAssertTrue(device.supports(sampleRate: 44100))
        XCTAssertTrue(device.supports(sampleRate: 48000))
        XCTAssertTrue(device.supports(sampleRate: 96000))
        XCTAssertFalse(device.supports(sampleRate: 192000))
    }
    
    func testSupportsBitDepth() {
        let device = AudioDevice(
            id: 1,
            name: "Test Device",
            manufacturer: "Test",
            uid: "test",
            supportedSampleRates: [44100],
            supportedBitDepths: [16, 24],
            channels: 2,
            isDefault: false,
            isInput: false,
            isOutput: true
        )
        
        XCTAssertTrue(device.supports(bitDepth: 16))
        XCTAssertTrue(device.supports(bitDepth: 24))
        XCTAssertFalse(device.supports(bitDepth: 32))
    }
    
    func testIsBitPerfectCapable() {
        let capableDevice = AudioDevice(
            id: 1,
            name: "Capable Device",
            manufacturer: "Test",
            uid: "test",
            supportedSampleRates: [44100],
            supportedBitDepths: [16],
            channels: 2,
            isDefault: false,
            isInput: false,
            isOutput: true
        )
        
        XCTAssertTrue(capableDevice.isBitPerfectCapable)
        
        let inputOnlyDevice = AudioDevice(
            id: 2,
            name: "Input Device",
            manufacturer: "Test",
            uid: "test2",
            supportedSampleRates: [44100],
            supportedBitDepths: [16],
            channels: 2,
            isDefault: false,
            isInput: true,
            isOutput: false
        )
        
        XCTAssertFalse(inputOnlyDevice.isBitPerfectCapable)
        
        let noRatesDevice = AudioDevice(
            id: 3,
            name: "No Rates Device",
            manufacturer: "Test",
            uid: "test3",
            supportedSampleRates: [],
            supportedBitDepths: [16],
            channels: 2,
            isDefault: false,
            isInput: false,
            isOutput: true
        )
        
        XCTAssertFalse(noRatesDevice.isBitPerfectCapable)
    }
    
    func testAudioDeviceEquality() {
        let device1 = AudioDevice(
            id: 1,
            name: "Device",
            manufacturer: "Test",
            uid: "test",
            supportedSampleRates: [44100],
            supportedBitDepths: [16],
            channels: 2,
            isDefault: false,
            isInput: false,
            isOutput: true
        )
        
        let device2 = AudioDevice(
            id: 1,
            name: "Device",
            manufacturer: "Test",
            uid: "test",
            supportedSampleRates: [44100],
            supportedBitDepths: [16],
            channels: 2,
            isDefault: false,
            isInput: false,
            isOutput: true
        )
        
        let device3 = AudioDevice(
            id: 2,
            name: "Different Device",
            manufacturer: "Test",
            uid: "test2",
            supportedSampleRates: [48000],
            supportedBitDepths: [24],
            channels: 2,
            isDefault: false,
            isInput: false,
            isOutput: true
        )
        
        XCTAssertEqual(device1, device2)
        XCTAssertNotEqual(device1, device3)
    }
}
