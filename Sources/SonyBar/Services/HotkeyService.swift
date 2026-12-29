import Foundation
import Combine
import Carbon.HIToolbox

public enum HotkeyAction: UInt32, CaseIterable, Identifiable, Sendable {
    case cycleNoiseControl = 1
    case toggleSecondaryControl = 2
    case announceStatus = 3

    public var id: UInt32 { rawValue }

    public var title: String {
        switch self {
        case .cycleNoiseControl:
            return "Cycle Noise Control"
        case .toggleSecondaryControl:
            return "Toggle Speak-to-Chat / Mute"
        case .announceStatus:
            return "Announce Status & Battery"
        }
    }

    public var shortcutDisplay: String {
        switch self {
        case .cycleNoiseControl:
            return "⌃⌥N"
        case .toggleSecondaryControl:
            return "⌃⌥S"
        case .announceStatus:
            return "⌃⌥B"
        }
    }

    public var symbolName: String {
        switch self {
        case .cycleNoiseControl:
            return "waveform.circle"
        case .toggleSecondaryControl:
            return "bubble.left.and.text.bubble.right"
        case .announceStatus:
            return "megaphone"
        }
    }

    public var keyCode: UInt32 {
        switch self {
        case .cycleNoiseControl:
            return UInt32(kVK_ANSI_N)
        case .toggleSecondaryControl:
            return UInt32(kVK_ANSI_S)
        case .announceStatus:
            return UInt32(kVK_ANSI_B)
        }
    }
}

private let sonyBarHotkeySignature: OSType = 0x534E4252 // 'SNBR'

private func hotkeyEventHandlerCallback(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else {
        return OSStatus(eventNotHandledErr)
    }

    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr,
          hotKeyID.signature == sonyBarHotkeySignature,
          let action = HotkeyAction(rawValue: hotKeyID.id) else {
        return OSStatus(eventNotHandledErr)
    }

    let service = Unmanaged<HotkeyService>.fromOpaque(userData).takeUnretainedValue()
    Task { @MainActor [weak service] in
        service?.dispatch(action)
    }
    return noErr
}

/// Manages global Carbon keyboard shortcuts for SonyBar (⌃⌥N, ⌃⌥S, ⌃⌥B).
@MainActor
public final class HotkeyService: ObservableObject {
    @Published public private(set) var isActive: Bool = false
    @Published public private(set) var lastError: String?

    private let onAction: @MainActor (HotkeyAction) -> Void
    private let storage = RegistrationStorage()

    private static let modifiers: UInt32 = UInt32(controlKey | optionKey)

    /// Stores Carbon references in a thread-safe container so `deinit` (nonisolated)
    /// can unregister hotkeys and remove the event handler cleanly on Swift 5.9 and Swift 6.
    private final class RegistrationStorage: @unchecked Sendable {
        private let lock = NSLock()
        private var eventHandlerRef: EventHandlerRef?
        private var hotKeyRefs: [EventHotKeyRef] = []

        func setEventHandler(_ ref: EventHandlerRef?) {
            lock.lock()
            eventHandlerRef = ref
            lock.unlock()
        }

        func appendHotKey(_ ref: EventHotKeyRef) {
            lock.lock()
            hotKeyRefs.append(ref)
            lock.unlock()
        }

        func unregisterAll() {
            lock.lock()
            let refs = hotKeyRefs
            hotKeyRefs.removeAll()
            let handler = eventHandlerRef
            eventHandlerRef = nil
            lock.unlock()

            for ref in refs {
                UnregisterEventHotKey(ref)
            }
            if let handler {
                RemoveEventHandler(handler)
            }
        }
    }

    public init(onAction: @escaping @MainActor (HotkeyAction) -> Void) {
        self.onAction = onAction
    }

    deinit {
        storage.unregisterAll()
    }

    public func setEnabled(_ enabled: Bool) {
        guard enabled else {
            lastError = nil
            unregisterAll()
            return
        }

        if isActive && lastError == nil {
            return
        }

        unregisterAll()
        lastError = nil

        guard let target = GetApplicationEventTarget() else {
            isActive = false
            lastError = "Unable to access application event target for global hotkeys."
            return
        }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var handlerRef: EventHandlerRef?
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            target,
            hotkeyEventHandlerCallback,
            1,
            &eventType,
            userData,
            &handlerRef
        )
        guard installStatus == noErr, let installedHandler = handlerRef else {
            isActive = false
            lastError = "Unable to install global hotkey handler (OSStatus \(installStatus))."
            return
        }
        storage.setEventHandler(installedHandler)

        var registeredCount = 0
        var failures: [String] = []

        for action in HotkeyAction.allCases {
            var hotKeyRef: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: sonyBarHotkeySignature, id: action.rawValue)
            let status = RegisterEventHotKey(
                action.keyCode,
                Self.modifiers,
                hotKeyID,
                target,
                0,
                &hotKeyRef
            )
            if status == noErr, let ref = hotKeyRef {
                storage.appendHotKey(ref)
                registeredCount += 1
            } else {
                let reason = (status == OSStatus(eventHotKeyExistsErr)) ? "already in use" : "error \(status)"
                failures.append("\(action.shortcutDisplay) (\(reason))")
            }
        }

        if registeredCount == 0 {
            storage.unregisterAll()
            isActive = false
            lastError = "Could not register global hotkeys: \(failures.joined(separator: ", "))."
            return
        }

        isActive = true
        if !failures.isEmpty {
            lastError = "Some hotkeys could not be registered: \(failures.joined(separator: ", "))."
        }
    }

    public func unregisterAll() {
        storage.unregisterAll()
        if isActive {
            isActive = false
        }
    }

    fileprivate func dispatch(_ action: HotkeyAction) {
        guard isActive else { return }
        onAction(action)
    }
}
