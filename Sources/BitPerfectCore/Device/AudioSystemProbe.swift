import Foundation
import CoreAudio

/// Checks that the audio service (coreaudiod) still answers, without ever blocking the
/// caller longer than it asks for.
///
/// The question is asked on a thread of its own: when coreaudiod is stuck, that thread
/// stays blocked until it answers, and nothing else does. While a question is still
/// waiting, no other is asked (the answer is "no"), so a stuck audio service never
/// holds more than one thread.
public enum AudioSystemProbe {

    private static let lock = NSLock()
    private static var waiting = false

    /// Asks the audio service which device is the default output and who holds it in
    /// exclusive mode (the question coreaudiod could not answer when it deadlocked), and
    /// returns whether it answered within `timeout` seconds. An answer counts even when
    /// it is an error, such as no output device: only silence means it is stuck.
    public static func answers(within timeout: TimeInterval) -> Bool {
        lock.lock()
        if waiting {
            lock.unlock()
            return false
        }
        waiting = true
        lock.unlock()

        let answered = DispatchSemaphore(value: 0)
        let thread = Thread {
            ask()
            lock.lock()
            waiting = false
            lock.unlock()
            answered.signal()
        }
        thread.name = "BitPerfectCore.AudioSystemProbe"
        thread.qualityOfService = .userInitiated
        thread.start()
        return answered.wait(timeout: .now() + timeout) == .success
    }

    private static func ask() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        guard status == noErr, deviceID != 0 else { return }
        _ = DeviceMonitor.hogModeOwner(deviceID)
    }
}
