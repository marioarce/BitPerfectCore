import XCTest
@testable import BitPerfectCore

extension XCTestCase {

    /// The default output device, or a skip when there is none: the machine has no
    /// audio output (a CI runner), or another app holds the only output in exclusive
    /// mode (Perfecta, even paused), in which case macOS reports no default output.
    ///
    /// A test that just let go of the output in exclusive mode leaves no default output
    /// for a moment (macOS moved it away while the output was held), so this waits up to
    /// 2 seconds for it to come back before skipping.
    func requireDefaultOutputDevice(_ manager: AudioDeviceManager = AudioDeviceManager()) throws -> AudioDevice {
        let deadline = Date().addingTimeInterval(2)
        while true {
            do {
                return try manager.defaultOutputDevice()
            } catch BitPerfectError.deviceNotFound {
                guard Date() < deadline else {
                    throw XCTSkip("No default output device: no audio output, or another app holds the only one in exclusive mode")
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
        }
    }
}
