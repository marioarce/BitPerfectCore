import Foundation
import CoreAudio

/// Tells a Core Audio call that failed apart from one that got no answer at all.
///
/// Every Core Audio call is a message to the audio service, coreaudiod. When coreaudiod
/// is stuck (macOS 10.15 can deadlock in it after a USB DAC drops out during a format
/// change), the call waits about 30 seconds and returns a Mach messaging error, such as
/// 0x10004003 (MACH_RCV_TIMED_OUT: the reply never came). Such a status says nothing
/// about the device: the audio service did not answer, and every later call will wait
/// the same way.
public enum HALStatus {

    /// True when `status` means the audio service did not answer (a Mach messaging
    /// error, or the service not running), rather than an answer that refused the call.
    public static func isNoAnswer(_ status: OSStatus) -> Bool {
        let code = UInt32(bitPattern: status)
        // Mach message errors: MACH_SEND_* are 0x1000_00xx, MACH_RCV_* 0x1000_40xx
        if code & 0xFFFF_0000 == 0x1000_0000 {
            return true
        }
        return status == kAudioHardwareNotRunningError
    }

    /// `BitPerfectError.deviceNotResponding` when `status` means the audio service did
    /// not answer, nil otherwise.
    static func noAnswerError(_ status: OSStatus, device: String, step: String) -> BitPerfectError? {
        guard isNoAnswer(status) else { return nil }
        Log.renderer.error("\(device) did not answer while \(step) (status \(status)): the macOS audio service may be stuck")
        return .deviceNotResponding(name: device, step: step)
    }
}
