import Foundation
import CoreAudio

/// Watches the device a track plays on and reports what changes, so the engine can
/// stop when the output goes away and keep the playback status true when the device
/// is changed under it.
///
/// Events are delivered on the queue given at creation. Nothing here runs on the
/// audio thread.
final class DeviceMonitor {

    enum Event {
        /// The device was unplugged, switched off or removed.
        case disappeared
        /// Something the playback status depends on changed: the nominal sample rate,
        /// who holds exclusive (hog) mode, the volume or the mute state.
        case configurationChanged
    }

    let deviceID: AudioDeviceID
    private let listeners: PropertyListeners

    init(deviceID: AudioDeviceID, channels: UInt32, queue: DispatchQueue, handler: @escaping (Event) -> Void) {
        self.deviceID = deviceID
        self.listeners = PropertyListeners(queue: queue)

        let checkAlive = {
            if !DeviceMonitor.isAlive(deviceID) {
                handler(.disappeared)
            }
        }
        let changed = {
            handler(.configurationChanged)
        }

        listeners.add(deviceID, kAudioDevicePropertyDeviceIsAlive, handler: checkAlive)
        // Some drivers remove the device without reporting it dead first
        listeners.add(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices, handler: checkAlive)

        listeners.add(deviceID, kAudioDevicePropertyNominalSampleRate, handler: changed)
        listeners.add(deviceID, kAudioDevicePropertyHogMode, handler: changed)
        listeners.add(deviceID, kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput, handler: changed)
        // The volume control is either on the main element or on each channel
        if !listeners.add(deviceID, kAudioDevicePropertyVolumeScalar, scope: kAudioDevicePropertyScopeOutput, handler: changed) {
            for channel in 1...max(channels, 1) {
                listeners.add(deviceID, kAudioDevicePropertyVolumeScalar, scope: kAudioDevicePropertyScopeOutput, element: channel, handler: changed)
            }
        }
    }

    /// Stops reporting. Events already queued may still arrive.
    func stop() {
        listeners.removeAll()
    }

    /// Whether the device still exists and is running.
    static func isAlive(_ deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        var alive: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &alive)
        return status == noErr && alive != 0
    }

    /// The process holding the device in exclusive (hog) mode, or nil when none does.
    static func hogModeOwner(_ deviceID: AudioDeviceID) -> pid_t? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioConstants.propertyElementMain
        )
        var owner = pid_t(-1)
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &owner) == noErr, owner != -1 else {
            return nil
        }
        return owner
    }
}
