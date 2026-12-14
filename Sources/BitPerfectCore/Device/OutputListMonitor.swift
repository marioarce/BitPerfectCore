import Foundation
import CoreAudio

/// Tells when the list of audio devices or the default output changes, for example
/// when a DAC is switched on or off, so an app can show the outputs there are now.
///
/// The handler runs on the queue given at creation. It is not told what changed: list
/// the devices again with `AudioDeviceManager`. Several changes in a row may each call
/// it. Listening stops when the monitor is released or `stop()` is called.
public final class OutputListMonitor {

    private let listeners: PropertyListeners

    public init(queue: DispatchQueue = .main, handler: @escaping () -> Void) {
        listeners = PropertyListeners(queue: queue)
        let system = AudioObjectID(kAudioObjectSystemObject)
        listeners.add(system, kAudioHardwarePropertyDevices, handler: handler)
        listeners.add(system, kAudioHardwarePropertyDefaultOutputDevice, handler: handler)
    }

    /// Stops listening. A call already queued may still run.
    public func stop() {
        listeners.removeAll()
    }
}
