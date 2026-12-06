import XCTest
@testable import BitPerfectCore

extension XCTestCase {

    /// The default output device, or a skip when there is none: the machine has no
    /// audio output (a CI runner), or another app holds the only output in exclusive
    /// mode (Perfecta, even paused), in which case macOS reports no default output.
    func requireDefaultOutputDevice(_ manager: AudioDeviceManager = AudioDeviceManager()) throws -> AudioDevice {
        do {
            return try manager.defaultOutputDevice()
        } catch BitPerfectError.deviceNotFound {
            throw XCTSkip("No default output device: no audio output, or another app holds the only one in exclusive mode")
        }
    }
}
