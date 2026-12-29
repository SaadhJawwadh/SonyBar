import Foundation
import Combine
import CoreAudio
import AudioToolbox

/// Native macOS CoreAudio output volume, mute, device routing, and live listener controller (0...100%).
@MainActor
public final class SystemAudioService: ObservableObject {
    @Published public var outputVolume: Double = 50
    @Published public var isMuted: Bool = false
    @Published public private(set) var currentOutputDeviceName: String = ""

    private let listenerState = ListenerState()
    private var isUpdatingFromCoreAudio = false
    private var lastVolumeWriteAt: Date?
    private var lastVolumeWritePercent: Double?
    private var lastMuteWriteAt: Date?

    private static let echoSuppressionInterval: TimeInterval = 0.2

    /// Holds CoreAudio listener blocks and observed device ID in a thread-safe box so
    /// `deinit` (nonisolated) can detach listeners cleanly under Swift 5.9 and Swift 6.
    private final class ListenerState: @unchecked Sendable {
        private let lock = NSLock()
        private var defaultOutputListener: AudioObjectPropertyListenerBlock?
        private var observedDeviceID: AudioDeviceID?
        private var volumeListener: AudioObjectPropertyListenerBlock?
        private var muteListener: AudioObjectPropertyListenerBlock?

        var currentObservedDeviceID: AudioDeviceID? {
            lock.lock()
            defer { lock.unlock() }
            return observedDeviceID
        }

        var hasDefaultOutputListener: Bool {
            lock.lock()
            defer { lock.unlock() }
            return defaultOutputListener != nil
        }

        func setDefaultOutputListener(_ block: AudioObjectPropertyListenerBlock?) {
            lock.lock()
            defaultOutputListener = block
            lock.unlock()
        }

        func setDeviceListeners(
            deviceID: AudioDeviceID,
            volume: AudioObjectPropertyListenerBlock?,
            mute: AudioObjectPropertyListenerBlock?
        ) {
            lock.lock()
            observedDeviceID = deviceID
            volumeListener = volume
            muteListener = mute
            lock.unlock()
        }

        func removeDeviceListeners() {
            lock.lock()
            let deviceID = observedDeviceID
            let volBlock = volumeListener
            let muteBlock = muteListener
            observedDeviceID = nil
            volumeListener = nil
            muteListener = nil
            lock.unlock()

            guard let deviceID else { return }

            if let volBlock {
                var address = AudioObjectPropertyAddress(
                    mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: kAudioObjectPropertyElementMain
                )
                AudioObjectRemovePropertyListenerBlock(deviceID, &address, DispatchQueue.main, volBlock)
            }

            if let muteBlock {
                var address = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyMute,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: kAudioObjectPropertyElementMain
                )
                AudioObjectRemovePropertyListenerBlock(deviceID, &address, DispatchQueue.main, muteBlock)
            }
        }

        func removeAllListeners() {
            lock.lock()
            let defaultBlock = defaultOutputListener
            defaultOutputListener = nil
            lock.unlock()

            if let defaultBlock {
                var address = AudioObjectPropertyAddress(
                    mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                AudioObjectRemovePropertyListenerBlock(
                    AudioObjectID(kAudioObjectSystemObject),
                    &address,
                    DispatchQueue.main,
                    defaultBlock
                )
            }

            removeDeviceListeners()
        }
    }

    public init() {
        startListening()
        refresh()
    }

    deinit {
        listenerState.removeAllListeners()
    }

    public func stopListening() {
        listenerState.removeAllListeners()
    }

    public func refresh() {
        let deviceID = defaultOutputDeviceID()
        updateDeviceListeners(for: deviceID)

        guard let deviceID else {
            if !currentOutputDeviceName.isEmpty {
                currentOutputDeviceName = ""
            }
            return
        }

        let newName = deviceName(for: deviceID) ?? ""
        if currentOutputDeviceName != newName {
            currentOutputDeviceName = newName
        }

        isUpdatingFromCoreAudio = true
        defer { isUpdatingFromCoreAudio = false }

        if let vol = getVolume(deviceID: deviceID) {
            let percent = Double(round(vol * 100.0))
            if outputVolume != percent {
                outputVolume = percent
            }
        }
        let muted = getMuted(deviceID: deviceID) ?? false
        if isMuted != muted {
            isMuted = muted
        }
    }

    public func setVolume(percent: Double) {
        guard !isUpdatingFromCoreAudio else { return }

        let clamped = max(0.0, min(100.0, percent))
        if outputVolume != clamped {
            outputVolume = clamped
        }
        lastVolumeWriteAt = Date()
        lastVolumeWritePercent = clamped

        guard let deviceID = defaultOutputDeviceID() else { return }
        var scalar = Float32(clamped / 100.0)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &address) {
            AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &scalar)
        }
        if clamped > 0 && isMuted {
            setMuted(false)
        }
    }

    public func setMuted(_ muted: Bool) {
        guard !isUpdatingFromCoreAudio else { return }

        if isMuted != muted {
            isMuted = muted
        }
        lastMuteWriteAt = Date()

        guard let deviceID = defaultOutputDeviceID() else { return }
        var value: UInt32 = muted ? 1 : 0
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &address) {
            AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        }
    }

    public func isCurrentOutput(matchingDeviceName name: String) -> Bool {
        let target = Self.normalizeDeviceName(name)
        let current = Self.normalizeDeviceName(currentOutputDeviceName)
        guard !target.isEmpty, !current.isEmpty else { return false }
        return current.contains(target) || target.contains(current)
    }

    @discardableResult
    public func routeOutput(matchingDeviceName name: String) -> Bool {
        let target = Self.normalizeDeviceName(name)
        guard !target.isEmpty else { return false }

        let outputDevices = allDeviceIDs().filter { hasOutputStreams(deviceID: $0) }
        var exactMatch: AudioDeviceID?
        var containmentMatch: AudioDeviceID?

        for deviceID in outputDevices {
            guard let candidateName = deviceName(for: deviceID) else { continue }
            let normalizedCandidate = Self.normalizeDeviceName(candidateName)
            guard !normalizedCandidate.isEmpty else { continue }

            if normalizedCandidate == target {
                exactMatch = deviceID
                break
            }
            if containmentMatch == nil && (normalizedCandidate.contains(target) || target.contains(normalizedCandidate)) {
                containmentMatch = deviceID
            }
        }

        guard let selectedID = exactMatch ?? containmentMatch else { return false }

        if defaultOutputDeviceID() == selectedID {
            refresh()
            return true
        }

        var newDeviceID = selectedID
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &newDeviceID
        )
        guard status == noErr else { return false }

        lastVolumeWriteAt = nil
        lastVolumeWritePercent = nil
        lastMuteWriteAt = nil
        refresh()
        return true
    }

    // MARK: - Live CoreAudio Listeners

    private func startListening() {
        guard !listenerState.hasDefaultOutputListener else { return }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.handleDefaultOutputChanged()
            }
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
        if status == noErr {
            listenerState.setDefaultOutputListener(block)
        }
    }

    private func updateDeviceListeners(for deviceID: AudioDeviceID?) {
        guard listenerState.currentObservedDeviceID != deviceID else { return }

        // Always detach listeners from the previous output device first.
        listenerState.removeDeviceListeners()

        guard let deviceID else { return }

        var registeredVolumeBlock: AudioObjectPropertyListenerBlock?
        var volumeAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &volumeAddress) {
            let volBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.handleVolumeChanged()
                }
            }
            if AudioObjectAddPropertyListenerBlock(deviceID, &volumeAddress, DispatchQueue.main, volBlock) == noErr {
                registeredVolumeBlock = volBlock
            }
        }

        var registeredMuteBlock: AudioObjectPropertyListenerBlock?
        var muteAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &muteAddress) {
            let muteBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.handleMuteChanged()
                }
            }
            if AudioObjectAddPropertyListenerBlock(deviceID, &muteAddress, DispatchQueue.main, muteBlock) == noErr {
                registeredMuteBlock = muteBlock
            }
        }

        listenerState.setDeviceListeners(
            deviceID: deviceID,
            volume: registeredVolumeBlock,
            mute: registeredMuteBlock
        )
    }

    private func handleDefaultOutputChanged() {
        lastVolumeWriteAt = nil
        lastVolumeWritePercent = nil
        lastMuteWriteAt = nil
        refresh()
    }

    private func handleVolumeChanged() {
        if let lastWrite = lastVolumeWriteAt,
           Date().timeIntervalSince(lastWrite) < Self.echoSuppressionInterval {
            return
        }
        guard let deviceID = defaultOutputDeviceID(),
              let vol = getVolume(deviceID: deviceID) else {
            return
        }
        let percent = Double(round(vol * 100.0))
        if let target = lastVolumeWritePercent,
           let lastWrite = lastVolumeWriteAt,
           Date().timeIntervalSince(lastWrite) < 0.5,
           abs(percent - target) <= 0.5 {
            lastVolumeWritePercent = nil
            return
        }
        lastVolumeWritePercent = nil
        guard outputVolume != percent else { return }

        isUpdatingFromCoreAudio = true
        outputVolume = percent
        isUpdatingFromCoreAudio = false
    }

    private func handleMuteChanged() {
        if let lastWrite = lastMuteWriteAt,
           Date().timeIntervalSince(lastWrite) < Self.echoSuppressionInterval {
            return
        }
        guard let deviceID = defaultOutputDeviceID(),
              let muted = getMuted(deviceID: deviceID),
              isMuted != muted else {
            return
        }

        isUpdatingFromCoreAudio = true
        isMuted = muted
        isUpdatingFromCoreAudio = false
    }

    // MARK: - CoreAudio Helpers

    private static func normalizeDeviceName(_ raw: String) -> String {
        raw.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return (status == noErr && deviceID != 0) ? deviceID : nil
    }

    private func allDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioDeviceID>.size) else {
            return []
        }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = Array(repeating: AudioDeviceID(0), count: count)
        var actualSize = UInt32(count * MemoryLayout<AudioDeviceID>.size)
        let status: OSStatus = deviceIDs.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else {
                return OSStatus(kAudioHardwareUnspecifiedError)
            }
            return AudioObjectGetPropertyData(systemObject, &address, 0, nil, &actualSize, baseAddress)
        }
        guard status == noErr else { return [] }

        let actualCount = Int(actualSize) / MemoryLayout<AudioDeviceID>.size
        return Array(deviceIDs.prefix(actualCount))
    }

    private func hasOutputStreams(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size)
        return status == noErr && size > 0
    }

    private func deviceName(for deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }

        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &cfName) { pointer in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, UnsafeMutableRawPointer(pointer))
        }
        guard status == noErr, let name = cfName?.takeRetainedValue() else { return nil }
        return name as String
    }

    private func getVolume(deviceID: AudioDeviceID) -> Float32? {
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        return AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume) == noErr ? volume : nil
    }

    private func getMuted(deviceID: AudioDeviceID) -> Bool? {
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        return AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted) == noErr ? (muted != 0) : nil
    }
}
