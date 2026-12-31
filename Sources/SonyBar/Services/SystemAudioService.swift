import Foundation
import Combine
import CoreAudio
import AudioToolbox

/// Matches Bluetooth headphones to CoreAudio output devices, preferring Bluetooth MAC UID over name.
public enum AudioDeviceMatcher {
    private static let genericNames: Set<String> = [
        "sony",
        "headphones",
        "headset",
        "earbuds",
        "bluetooth",
        "audio",
        "stereo",
        "hands-free",
        "handsfree",
        "wireless",
        "pixel buds"
    ]

    public static func normalizeMAC(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    public static func normalizeName(_ raw: String) -> String {
        raw.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// Returns match priority (lower is better): `0` exact Bluetooth MAC in UID, `1` exact name,
    /// `2` whole-phrase containment, or `nil` when not matching.
    public static func matches(
        targetName: String,
        targetBluetoothAddress: String?,
        candidateName: String,
        candidateUID: String?
    ) -> Int? {
        if let rawAddress = targetBluetoothAddress, let rawUID = candidateUID {
            let mac = normalizeMAC(rawAddress)
            let uid = normalizeMAC(rawUID)
            if mac.count == 12 && mac.allSatisfy(\.isHexDigit) && uid.contains(mac) {
                return 0
            }
        }

        let target = normalizeName(targetName)
        let candidate = normalizeName(candidateName)
        guard !target.isEmpty, !candidate.isEmpty else { return nil }

        if target == candidate {
            return 1
        }

        let shorter = target.count <= candidate.count ? target : candidate
        let longer = target.count <= candidate.count ? candidate : target
        guard shorter.count >= 6, !genericNames.contains(shorter) else { return nil }
        return containsWholePhrase(longer, phrase: shorter) ? 2 : nil
    }

    private static func containsWholePhrase(_ haystack: String, phrase: String) -> Bool {
        var searchStart = haystack.startIndex
        while let range = haystack.range(of: phrase, range: searchStart..<haystack.endIndex) {
            let beforeOK: Bool
            if range.lowerBound == haystack.startIndex {
                beforeOK = true
            } else {
                let prev = haystack[haystack.index(before: range.lowerBound)]
                beforeOK = !prev.isLetter && !prev.isNumber
            }

            let afterOK: Bool
            if range.upperBound == haystack.endIndex {
                afterOK = true
            } else {
                let next = haystack[range.upperBound]
                afterOK = !next.isLetter && !next.isNumber
            }

            if beforeOK && afterOK { return true }
            searchStart = range.upperBound
        }
        return false
    }
}

/// Native macOS CoreAudio output volume, mute, device routing, and live listener controller (0...100%).
@MainActor
public final class SystemAudioService: ObservableObject {
    @Published public var outputVolume: Double = 50
    @Published public var isMuted: Bool = false
    @Published public private(set) var currentOutputDeviceName: String = ""
    @Published public private(set) var currentOutputDeviceUID: String = ""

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
            if !currentOutputDeviceUID.isEmpty {
                currentOutputDeviceUID = ""
            }
            return
        }

        let newName = deviceName(for: deviceID) ?? ""
        if currentOutputDeviceName != newName {
            currentOutputDeviceName = newName
        }

        let newUID = deviceUID(for: deviceID) ?? ""
        if currentOutputDeviceUID != newUID {
            currentOutputDeviceUID = newUID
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

    public func isCurrentOutput(matchingDeviceName name: String, bluetoothAddress: String? = nil) -> Bool {
        AudioDeviceMatcher.matches(
            targetName: name,
            targetBluetoothAddress: bluetoothAddress,
            candidateName: currentOutputDeviceName,
            candidateUID: currentOutputDeviceUID
        ) != nil
    }

    @discardableResult
    public func routeOutput(matchingDeviceName name: String, bluetoothAddress: String? = nil) -> Bool {
        let outputDevices = allDeviceIDs().filter { hasOutputStreams(deviceID: $0) }
        var bestMatch: (deviceID: AudioDeviceID, priority: Int)?

        for deviceID in outputDevices {
            let candidateName = deviceName(for: deviceID) ?? ""
            let candidateUID = deviceUID(for: deviceID)
            guard let priority = AudioDeviceMatcher.matches(
                targetName: name,
                targetBluetoothAddress: bluetoothAddress,
                candidateName: candidateName,
                candidateUID: candidateUID
            ) else { continue }

            if bestMatch == nil || priority < bestMatch!.priority {
                bestMatch = (deviceID, priority)
                if priority == 0 {
                    break
                }
            }
        }

        guard let selectedID = bestMatch?.deviceID else { return false }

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
        stringProperty(deviceID: deviceID, selector: kAudioObjectPropertyName)
    }

    private func deviceUID(for deviceID: AudioDeviceID) -> String? {
        stringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceUID)
    }

    private func stringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }

        var cfString: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &cfString) { pointer in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, UnsafeMutableRawPointer(pointer))
        }
        guard status == noErr, let value = cfString?.takeRetainedValue() else { return nil }
        return value as String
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
