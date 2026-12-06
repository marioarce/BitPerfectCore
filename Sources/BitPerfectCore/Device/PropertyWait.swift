import Foundation
import CoreAudio

/// Waits for a Core Audio property to reach a state, instead of sleeping a fixed time.
enum PropertyWait {

    /// Blocks until `condition` is true, checking it again each time the property
    /// changes, or until `timeout`. Returns whether the condition was met.
    ///
    /// When the property cannot be observed, it checks every 10 ms instead.
    @discardableResult
    static func until(
        _ objectID: AudioObjectID,
        _ address: AudioObjectPropertyAddress,
        timeout: TimeInterval = AudioConstants.deviceConfigTimeout,
        condition: () -> Bool
    ) -> Bool {
        if condition() {
            return true
        }

        let changed = DispatchSemaphore(value: 0)
        let queue = DispatchQueue(label: "BitPerfectCore.PropertyWait")
        let listener: AudioObjectPropertyListenerBlock = { _, _ in
            changed.signal()
        }
        var listenedAddress = address
        let listening = AudioObjectAddPropertyListenerBlock(objectID, &listenedAddress, queue, listener) == noErr
        defer {
            if listening {
                AudioObjectRemovePropertyListenerBlock(objectID, &listenedAddress, queue, listener)
            }
        }

        let deadline = DispatchTime.now() + timeout
        while !condition() {
            let now = DispatchTime.now()
            if now >= deadline {
                return false
            }
            let next = listening ? deadline : min(deadline, now + .milliseconds(10))
            _ = changed.wait(timeout: next)
        }
        return true
    }
}
