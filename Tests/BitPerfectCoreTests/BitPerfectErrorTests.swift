import XCTest
@testable import BitPerfectCore

final class BitPerfectErrorTests: XCTestCase {
    
    func testErrorDescriptions() {
        let errors: [(BitPerfectError, String)] = [
            (.deviceNotFound, "Audio device not found"),
            (.deviceNotAvailable, "Audio device is not available"),
            (.deviceDisconnected(name: "CXA81"), "Output disconnected: CXA81"),
            (.deviceNotResponding(name: "CXA81", step: "taking exclusive mode"), "Output not responding: CXA81"),
            (.deviceNotConfigurable, "Audio device cannot be configured"),
            (.unsupportedFormat, "Audio format is not supported"),
            (.exclusiveModeUnavailable, "Exclusive mode is not available for this device"),
            (.bufferUnderrun, "Audio buffer underrun occurred")
        ]
        
        for (error, expectedDescription) in errors {
            XCTAssertEqual(error.localizedDescription, expectedDescription)
        }
    }
    
    func testUnsupportedSampleRateError() {
        let error = BitPerfectError.unsupportedSampleRate(
            requested: 96000,
            supported: [44100, 48000]
        )
        
        let description = error.localizedDescription
        XCTAssertTrue(description.contains("96000"))
        XCTAssertTrue(description.contains("44100"))
        XCTAssertTrue(description.contains("48000"))
    }
    
    func testUnsupportedBitDepthError() {
        let error = BitPerfectError.unsupportedBitDepth(
            requested: 32,
            supported: [16, 24]
        )
        
        let description = error.localizedDescription
        XCTAssertTrue(description.contains("32"))
        XCTAssertTrue(description.contains("16"))
        XCTAssertTrue(description.contains("24"))
    }
    
    func testDecodingError() {
        let underlyingError = NSError(domain: "TestDomain", code: 1, userInfo: [NSLocalizedDescriptionKey: "Test error"])
        let error = BitPerfectError.decodingError(underlying: underlyingError)
        
        let description = error.localizedDescription
        XCTAssertTrue(description.contains("decoding"))
        XCTAssertTrue(description.contains("Test error"))
    }
    
    func testHardwareError() {
        let underlyingError = NSError(domain: "HardwareDomain", code: 2, userInfo: [NSLocalizedDescriptionKey: "Hardware failure"])
        let error = BitPerfectError.hardwareError(underlying: underlyingError)
        
        let description = error.localizedDescription
        XCTAssertTrue(description.contains("hardware"))
        XCTAssertTrue(description.contains("Hardware failure"))
    }
    
    func testInvalidConfigurationError() {
        let error = BitPerfectError.invalidConfiguration("Invalid buffer size")
        let description = error.localizedDescription
        
        XCTAssertTrue(description.contains("Invalid configuration"))
        XCTAssertTrue(description.contains("Invalid buffer size"))
    }
    
    func testOperationFailedError() {
        let error = BitPerfectError.operationFailed("Could not start playback")
        let description = error.localizedDescription
        
        XCTAssertTrue(description.contains("Operation failed"))
        XCTAssertTrue(description.contains("Could not start playback"))
    }
}
