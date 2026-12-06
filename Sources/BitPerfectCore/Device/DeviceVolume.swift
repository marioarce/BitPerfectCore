import Foundation
import CoreAudio

/// Reads a device's own output volume and mute state.
public enum DeviceVolume {

    /// The output volume scalar (0...1), or nil when the device has no volume control.
    /// Uses the main element when it exists, otherwise the lowest of the channels.
    public static func scalar(of deviceID: AudioDeviceID, channels: UInt32) -> Float? {
        if let main = read(deviceID, selector: kAudioDevicePropertyVolumeScalar, element: AudioConstants.propertyElementMain) {
            return main
        }
        let perChannel = (1...max(channels, 1)).compactMap {
            read(deviceID, selector: kAudioDevicePropertyVolumeScalar, element: $0)
        }
        return perChannel.min()
    }

    /// Whether the device's output is muted.
    public static func isMuted(_ deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: AudioConstants.propertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return false }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted) == noErr else { return false }
        return muted != 0
    }

    private static func read(_ deviceID: AudioDeviceID, selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement) -> Float? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}
