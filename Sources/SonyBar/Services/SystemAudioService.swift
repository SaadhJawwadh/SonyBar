import Foundation
import CoreAudio
import AudioToolbox

/// Native macOS CoreAudio output volume controller (0...100%).
@MainActor
public final class SystemAudioService: ObservableObject {
    @Published public var outputVolume: Double = 50
    @Published public var isMuted: Bool = false

    public init() { refresh() }

    public func refresh() {
        guard let deviceID = defaultOutputDeviceID() else { return }
        if let vol = getVolume(deviceID: deviceID) { outputVolume = Double(round(vol * 100.0)) }
        isMuted = getMuted(deviceID: deviceID) ?? false
    }

    public func setVolume(percent: Double) {
        let clamped = max(0.0, min(100.0, percent))
        outputVolume = clamped
        guard let deviceID = defaultOutputDeviceID() else { return }
        var scalar = Float32(clamped / 100.0)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectHasProperty(deviceID, &address) {
            AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &scalar)
        }
        if clamped > 0 && isMuted { setMuted(false) }
    }

    public func setMuted(_ muted: Bool) {
        isMuted = muted
        guard let deviceID = defaultOutputDeviceID() else { return }
        var value: UInt32 = muted ? 1 : 0
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectHasProperty(deviceID, &address) {
            AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        }
    }

    private func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return (status == noErr && deviceID != 0) ? deviceID : nil
    }
    private func getVolume(deviceID: AudioDeviceID) -> Float32? {
        var volume: Float32 = 0; var size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        return AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume) == noErr ? volume : nil
    }
    private func getMuted(deviceID: AudioDeviceID) -> Bool? {
        var muted: UInt32 = 0; var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        return AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted) == noErr ? (muted != 0) : nil
    }
}
