import XCTest
@testable import BitPerfectCore

final class AudioDeviceManagerTests: XCTestCase {
    
    var deviceManager: AudioDeviceManager!
    
    override func setUp() {
        super.setUp()
        deviceManager = AudioDeviceManager()
    }
    
    override func tearDown() {
        deviceManager = nil
        super.tearDown()
    }
    
    func testEnumerateDevices() throws {
        let devices = try deviceManager.enumerateDevices()
        if devices.isEmpty {
            throw XCTSkip("This machine has no audio devices")
        }
        
        for device in devices {
            XCTAssertFalse(device.name.isEmpty, "Device should have a name")
            XCTAssertFalse(device.uid.isEmpty, "Device should have a UID")
        }
    }
    
    func testDefaultOutputDevice() throws {
        let device = try requireDefaultOutputDevice(deviceManager)
        XCTAssertNotNil(device, "Should have a default output device")
        XCTAssertTrue(device.isDefault, "Device should be marked as default")
        XCTAssertTrue(device.isOutput, "Default output device should be an output device")
    }
    
    func testDeviceByID() throws {
        let defaultDevice = try requireDefaultOutputDevice(deviceManager)
        let foundDevice = try deviceManager.device(withID: defaultDevice.id)
        
        XCTAssertEqual(foundDevice.id, defaultDevice.id)
        XCTAssertEqual(foundDevice.name, defaultDevice.name)
    }
    
    func testDeviceByUID() throws {
        let defaultDevice = try requireDefaultOutputDevice(deviceManager)
        let foundDevice = try deviceManager.device(withUID: defaultDevice.uid)
        
        XCTAssertNotNil(foundDevice)
        XCTAssertEqual(foundDevice?.uid, defaultDevice.uid)
        XCTAssertEqual(foundDevice?.name, defaultDevice.name)
    }
    
    func testDeviceChangePublisher() {
        let expectation = XCTestExpectation(description: "Device change publisher exists")
        
        let cancellable = deviceManager.deviceChangePublisher
            .sink { change in
                expectation.fulfill()
            }
        
        XCTAssertNotNil(cancellable)
    }
}
