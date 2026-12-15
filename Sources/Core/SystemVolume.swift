// <module id="Core.SystemVolume" version="1.0.0" domain="DOM-WIDGETS" layer="LAY-IO">
//   <purpose>Reads the system output volume and mute state, for the level a knob shows on a key while it turns.</purpose>
//   <context>CoreAudio on the default output device: the virtual main volume (0–1) and the mute property. Some devices (HDMI, many USB interfaces such as an Audient iD4) expose neither; then this returns nil and the readout says the volume is fixed, rather than showing a made-up number. Called from the render queue, never the main thread.</context>
//   <depends>CoreAudio</depends>
//   <map>
//     <symbol name="SystemVolume">namespace</symbol>
//     <symbol name="SystemVolume.Reading">level 0–1 and whether output is muted</symbol>
//     <symbol name="SystemVolume.outputName">the default output device's name</symbol>
//     <symbol name="SystemVolume.current">the default output's reading, or nil when it has no volume</symbol>
//   </map>
//   <changes>[v1.0.0 — knob levels: created]</changes>
// </module>

import Foundation
import CoreAudio
import AudioToolbox

public enum SystemVolume {

    public struct Reading: Equatable, Sendable {
        public var level: Double
        public var muted: Bool
    }

    /// The default output device's name ("Audient iD4"), for a readout when it has no volume.
    public static func outputName() -> String? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr
        else { return nil }
        address.mSelector = kAudioObjectPropertyName
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    public static func current() -> Reading? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }

        var volume = Float32(0)
        size = UInt32(MemoryLayout<Float32>.size)
        address = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                             mScope: kAudioDevicePropertyScopeOutput,
                                             mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(device, &address),
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr else { return nil }

        var mute = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyMute
        let muted = AudioObjectHasProperty(device, &address)
            && AudioObjectGetPropertyData(device, &address, 0, nil, &size, &mute) == noErr && mute != 0
        return Reading(level: Double(max(0, min(1, volume))), muted: muted)
    }
}
