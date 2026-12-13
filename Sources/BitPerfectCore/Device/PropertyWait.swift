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
        // The caller waits on a semaphore, which does not raise the priority of the
        // thread that signals it. The listener therefore runs at the caller's own
        // quality of service: called from the main thread, a default-priority listener
        // would be a priority inversion.
        let queue = DispatchQueue(label: "BitPerfectCore.PropertyWait", qos: callerQoS())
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

    /// Blocks until the object has reported no change of any property for `quietPeriod`,
    /// or until `timeout`. Returns whether it went quiet.
    ///
    /// After its rate or format changes, a USB DAC restarts its stream and reports a
    /// burst of changes. The next call is made once that burst is over, rather than in
    /// the middle of it: on macOS 10.15 a call arriving while the device was dropping
    /// out could leave coreaudiod deadlocked.
    @discardableResult
    static func untilQuiet(
        _ objectID: AudioObjectID,
        quietPeriod: TimeInterval = AudioConstants.deviceQuietPeriod,
        timeout: TimeInterval = AudioConstants.deviceSettleTimeout
    ) -> Bool {
        let changed = DispatchSemaphore(value: 0)
        let queue = DispatchQueue(label: "BitPerfectCore.PropertyWait.quiet", qos: callerQoS())
        let listener: AudioObjectPropertyListenerBlock = { _, _ in
            changed.signal()
        }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertySelectorWildcard,
            mScope: kAudioObjectPropertyScopeWildcard,
            mElement: kAudioObjectPropertyElementWildcard
        )
        guard AudioObjectAddPropertyListenerBlock(objectID, &address, queue, listener) == noErr else {
            return false
        }
        defer {
            AudioObjectRemovePropertyListenerBlock(objectID, &address, queue, listener)
        }

        let deadline = DispatchTime.now() + timeout
        while DispatchTime.now() < deadline {
            if changed.wait(timeout: min(deadline, .now() + quietPeriod)) == .timedOut {
                return true
            }
        }
        return false
    }

    /// The quality of service of the calling thread, `.default` when it has none.
    private static func callerQoS() -> DispatchQoS {
        let qosClass = DispatchQoS.QoSClass(rawValue: qos_class_self()) ?? .default
        return DispatchQoS(qosClass: qosClass == .unspecified ? .default : qosClass, relativePriority: 0)
    }
}
