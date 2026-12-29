import Foundation
import AppKit
import Combine
import UserNotifications

/// Announces Sony & Pixel Buds connection, disconnection, low-battery, and update events
/// inside macOS using AppKit's NSSpeechSynthesizer and native UNUserNotificationCenter banners.
@MainActor
public final class AnnouncementService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published public private(set) var notificationAuthStatus: UNAuthorizationStatus = .notDetermined

    private lazy var synthesizer: NSSpeechSynthesizer? = {
        guard Bundle.main.bundleIdentifier != nil else { return nil }
        return NSSpeechSynthesizer()
    }()
    private let settings: AppSettings

    public struct VoiceOption: Identifiable, Hashable, Sendable {
        public let id: String
        public let displayName: String

        public init(id: String, displayName: String) {
            self.id = id
            self.displayName = displayName
        }
    }

    private static let spokenNameReplacements: [(pattern: String, replacement: String)] = [
        ("WH-1000XM6", "Sony W H 1000 X M 6"),
        ("WH-1000XM5", "Sony W H 1000 X M 5"),
        ("WH-1000XM4", "Sony W H 1000 X M 4"),
        ("WH-1000XM3", "Sony W H 1000 X M 3"),
        ("WH-1000XM2", "Sony W H 1000 X M 2"),
        ("WH-CH720N", "Sony W H C H 720 N"),
        ("WH-CH520", "Sony W H C H 520"),
        ("WH-ULT900N", "Sony Ult Wear"),
        ("ULT WEAR", "Sony Ult Wear"),
        ("WH-XB910N", "Sony W H X B 910 N"),
        ("WH-XB900N", "Sony W H X B 900 N"),
        ("MDR-1000X", "Sony M D R 1000 X"),
        ("WF-1000XM6", "Sony W F 1000 X M 6"),
        ("WF-1000XM5", "Sony W F 1000 X M 5"),
        ("WF-1000XM4", "Sony W F 1000 X M 4"),
        ("WF-1000XM3", "Sony W F 1000 X M 3"),
        ("WF-C710N", "Sony W F C 710 N"),
        ("WF-C700N", "Sony W F C 700 N"),
        ("WF-C510", "Sony W F C 510"),
        ("WF-C500", "Sony W F C 500"),
        ("WF-SP800N", "Sony W F S P 800 N"),
        ("INZONE BUDS", "Sony Inzone Buds"),
        ("LinkBuds S", "Sony LinkBuds S"),
        ("LinkBuds Fit", "Sony LinkBuds Fit"),
        ("LinkBuds Open", "Sony LinkBuds Open"),
        ("Pixel Buds Pro 2", "Google Pixel Buds Pro 2"),
        ("Pixel Buds Pro", "Google Pixel Buds Pro"),
        ("Pixel Buds A-Series", "Google Pixel Buds A Series"),
        ("Pixel Buds 2a", "Google Pixel Buds 2 A")
    ]

    public init(settings: AppSettings) {
        self.settings = settings
        super.init()
        configureNotifications()
    }

    private func configureNotifications() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshNotificationStatus()
            }
        }
        refreshNotificationStatus()
    }

    public func refreshNotificationStatus() {
        guard Bundle.main.bundleIdentifier != nil else {
            notificationAuthStatus = .notDetermined
            return
        }
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            Task { @MainActor [weak self] in
                self?.notificationAuthStatus = status
            }
        }
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    public func announceBackgroundLaunchIfHidden() {
        guard settings.showBannerNotification else { return }
        postBanner(
            title: "SonyBar is Running",
            body: "The menu bar icon will appear automatically when your Sony headphones or Pixel Buds connect."
        )
    }

    public func announceConnected(device: SonyDevice) {
        let cleanName = friendlySpokenName(for: device.name)
        var spoken = "\(cleanName) connected."
        if settings.includeBatteryInAnnouncement, let batterySpeech = device.battery.spokenSummary {
            spoken = "\(cleanName) connected, \(batterySpeech)."
        }
        if settings.speakOnConnect {
            speak(spoken)
        }
        if settings.showBannerNotification {
            let modeLabel = device.noiseControlMode.label(for: device.modelFamily)
            let subtitle = device.battery.compactLabel.map { "Connected • Battery \($0) • \(modeLabel)" } ?? "Connected to your MacBook"
            postBanner(title: device.name, body: subtitle)
        }
    }

    public func announceDisconnected(deviceName: String) {
        let cleanName = friendlySpokenName(for: deviceName)
        if settings.speakOnDisconnect {
            speak("\(cleanName) disconnected.")
        }
        if settings.showBannerNotification {
            postBanner(title: deviceName, body: "Disconnected")
        }
    }

    public func announceLowBattery(device: SonyDevice, level: Int) {
        let cleanName = friendlySpokenName(for: device.name)
        if settings.speakLowBatteryAlert {
            speak("Low battery on \(cleanName), \(level) percent remaining.")
        }
        if settings.showBannerNotification {
            postBanner(
                title: "Low Battery: \(device.name)",
                body: "\(level)% remaining — consider charging soon.",
                identifier: "sonybar.lowbattery.\(device.id)"
            )
        }
    }

    public func announceUpdateAvailable(version: String) {
        guard settings.showBannerNotification else { return }
        postBanner(
            title: "SonyBar Update Available",
            body: "Version \(version) is ready to install.",
            identifier: "sonybar.update.\(version)"
        )
    }

    public func testAnnouncement(for device: SonyDevice? = nil) {
        if let device {
            let cleanName = friendlySpokenName(for: device.name)
            let modeLabel = device.noiseControlMode.label(for: device.modelFamily)
            let batterySpeech = device.battery.spokenSummary ?? "battery status pending"
            speak("\(cleanName) connected, \(batterySpeech), \(modeLabel) active.")
            let body = device.battery.compactLabel.map { "Connected • Battery \($0) • \(modeLabel)" }
                ?? "Connected • \(modeLabel)"
            postBanner(title: device.name, body: body)
        } else {
            speak("Sony W H 1000 X M 6 connected, battery at 88 percent.")
            postBanner(title: "WH-1000XM6", body: "Connected • Battery 88% • ANC")
        }
    }

    public func speak(_ text: String) {
        guard let synthesizer else { return }
        if synthesizer.isSpeaking { synthesizer.stopSpeaking() }
        if !settings.speechVoiceIdentifier.isEmpty {
            synthesizer.setVoice(NSSpeechSynthesizer.VoiceName(rawValue: settings.speechVoiceIdentifier))
        } else {
            synthesizer.setVoice(nil)
        }
        let normalizedRate = max(0.35, min(0.65, settings.speechRate))
        synthesizer.rate = Float(135.0 + ((normalizedRate - 0.35) / 0.30) * 110.0)
        synthesizer.volume = max(0.2, min(1.0, settings.speechVolume))
        synthesizer.startSpeaking(text)
    }

    nonisolated public static func availableEnglishVoices() -> [VoiceOption] {
        NSSpeechSynthesizer.availableVoices.compactMap { voiceName in
            let attrs = NSSpeechSynthesizer.attributes(forVoice: voiceName)
            let locale = (attrs[.localeIdentifier] as? String) ?? ""
            guard locale.lowercased().hasPrefix("en") else { return nil }
            let name = (attrs[.name] as? String) ?? voiceName.rawValue
            return VoiceOption(id: voiceName.rawValue, displayName: "\(name) (\(locale))")
        }.sorted { $0.displayName < $1.displayName }
    }

    private func postBanner(title: String, body: String, identifier: String? = nil) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let requestID = identifier ?? "sonybar.event.\(UUID().uuidString)"
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: requestID, content: content, trigger: nil)
        )
    }

    private func friendlySpokenName(for rawName: String) -> String {
        var result = rawName
        for entry in Self.spokenNameReplacements {
            result = result.replacingOccurrences(of: entry.pattern, with: entry.replacement, options: .caseInsensitive)
        }
        result = result.replacingOccurrences(of: "Sony Sony ", with: "Sony ", options: .caseInsensitive)
        result = result.replacingOccurrences(of: "Google Google ", with: "Google ", options: .caseInsensitive)
        return result
    }
}
