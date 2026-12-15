// <module id="Core.InputDevices" version="1.0.0" domain="DOM-WIDGETS" layer="LAY-IO">
//   <purpose>System microphone mute and camera-in-use state, for the meeting keys: a mute that works in every app, and indicators that report the real state.</purpose>
//   <context>Meeting apps do not publish their own mute state, so a key that sends Zoom's shortcut can only guess. This mutes the default input device instead (CoreAudio mute property, or input volume 0 on devices without one, restoring the previous volume), which every app obeys and which can be read back. Many audio interfaces (an Audient iD4, for one) expose neither a mute nor an input volume: on those nothing can mute the mic system-wide, canMute is false, and the keys fall back to reporting whether the mic is in use. "Camera in use" is CoreMediaIO's is-running-somewhere flag across all video devices: true while any app has a camera open.</context>
//   <depends>CoreAudio, AudioToolbox, CoreMediaIO</depends>
//   <map>
//     <symbol name="InputDevices">namespace</symbol>
//     <symbol name="InputDevices.microphoneMuted">whether the default input is muted; nil without an input device</symbol>
//     <symbol name="InputDevices.setMicrophoneMuted">mute or unmute the default input; false if it cannot</symbol>
//     <symbol name="InputDevices.toggleMicrophone">flip the mute; returns the new state</symbol>
//     <symbol name="InputDevices.canMute">whether the default input can be muted from the Mac at all</symbol>
//     <symbol name="InputDevices.microphoneInUse">whether any app is capturing from the default input</symbol>
//     <symbol name="InputDevices.inputName">the default input device's name</symbol>
//     <symbol name="InputDevices.cameraInUse">whether any app is using a camera right now</symbol>
//   </map>
//   <changes>[v1.0.0 — meeting keys: created]</changes>
// </module>

import Foundation
import CoreAudio
import CoreMediaIO
import AudioToolbox

public enum InputDevices {

    private static func defaultInput() -> AudioObjectID? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeInput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    /// Volume kept while muted by zeroing it, to give back on unmute.
    private static var savedVolume: Float32?

    public static func microphoneMuted() -> Bool? {
        guard let device = defaultInput() else { return nil }
        var mute = address(kAudioDevicePropertyMute)
        if AudioObjectHasProperty(device, &mute) {
            var value = UInt32(0); var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(device, &mute, 0, nil, &size, &value) == noErr { return value != 0 }
        }
        var vol = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var level = Float32(1); var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectHasProperty(device, &vol),
              AudioObjectGetPropertyData(device, &vol, 0, nil, &size, &level) == noErr else { return nil }
        return level <= 0.0001
    }

    @discardableResult
    public static func setMicrophoneMuted(_ muted: Bool) -> Bool {
        guard let device = defaultInput() else { return false }
        var mute = address(kAudioDevicePropertyMute)
        var settable = DarwinBoolean(false)
        if AudioObjectHasProperty(device, &mute),
           AudioObjectIsPropertySettable(device, &mute, &settable) == noErr, settable.boolValue {
            var value = UInt32(muted ? 1 : 0)
            return AudioObjectSetPropertyData(device, &mute, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
        }
        // No mute switch on this device: zero the input volume and remember it.
        var vol = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard AudioObjectHasProperty(device, &vol) else { return false }
        var current = Float32(0); var size = UInt32(MemoryLayout<Float32>.size)
        _ = AudioObjectGetPropertyData(device, &vol, 0, nil, &size, &current)
        if muted, current > 0 { savedVolume = current }
        var target: Float32 = muted ? 0 : (savedVolume ?? 0.75)
        return AudioObjectSetPropertyData(device, &vol, 0, nil, size, &target) == noErr
    }

    /// Flips the microphone; returns the new muted state, or nil when it cannot be changed.
    @discardableResult
    public static func toggleMicrophone() -> Bool? {
        guard let muted = microphoneMuted() else { return nil }
        return setMicrophoneMuted(!muted) ? !muted : nil
    }

    /// Whether the default input can be muted from the Mac (a mute switch or an input volume).
    public static func canMute() -> Bool {
        guard let device = defaultInput() else { return false }
        for selector in [kAudioDevicePropertyMute, kAudioHardwareServiceDeviceProperty_VirtualMainVolume] {
            var a = address(selector)
            var settable = DarwinBoolean(false)
            if AudioObjectHasProperty(device, &a), AudioObjectIsPropertySettable(device, &a, &settable) == noErr,
               settable.boolValue { return true }
        }
        return false
    }

    /// Whether any app is capturing from the default input right now.
    public static func microphoneInUse() -> Bool {
        guard let device = defaultInput() else { return false }
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                           mScope: kAudioObjectPropertyScopeGlobal,
                                           mElement: kAudioObjectPropertyElementMain)
        var value = UInt32(0); var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr && value != 0
    }

    /// The default input device's name, for messages.
    public static func inputName() -> String? {
        guard let device = defaultInput() else { return nil }
        var a = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
                                           mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    public static func cameraInUse() -> Bool {
        var address = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, size, &used, &devices) == noErr
        else { return false }
        for device in devices {
            var running = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            var value: UInt32 = 0
            var got: UInt32 = 0
            if CMIOObjectGetPropertyData(device, &running, 0, nil, UInt32(MemoryLayout<UInt32>.size), &got, &value) == noErr,
               value != 0 { return true }
        }
        return false
    }
}
