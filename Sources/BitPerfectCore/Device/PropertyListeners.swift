import Foundation
import CoreAudio

/// A set of Core Audio property listeners that call back on one queue, removed
/// together by `removeAll()` or when the set is released.
///
/// A callback that was already queued when its listener is removed still runs, so
/// handlers must check that what they react to is still current.
final class PropertyListeners {

    private struct Registration {
        let objectID: AudioObjectID
        let address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    private let queue: DispatchQueue
    private var registrations: [Registration] = []

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    deinit {
        removeAll()
    }

    /// Calls `handler` on the queue whenever the property changes. Returns false when
    /// the object does not have the property or the listener cannot be added.
    @discardableResult
    func add(
        _ objectID: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = AudioConstants.propertyElementMain,
        handler: @escaping () -> Void
    ) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        guard AudioObjectHasProperty(objectID, &address) else {
            return false
        }
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            handler()
        }
        let status = AudioObjectAddPropertyListenerBlock(objectID, &address, queue, block)
        guard status == noErr else {
            Log.device.warning("Could not listen to property \(selector) of object \(objectID): \(status)")
            return false
        }
        registrations.append(Registration(objectID: objectID, address: address, block: block))
        return true
    }

    /// Removes every listener added so far.
    func removeAll() {
        for registration in registrations {
            var address = registration.address
            AudioObjectRemovePropertyListenerBlock(registration.objectID, &address, queue, registration.block)
        }
        registrations.removeAll()
    }
}
