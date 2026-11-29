import Foundation
import AppKit
import UserNotifications

/// Announces Sony & Pixel Buds connection/disconnection events inside macOS using
/// AppKit's NSSpeechSynthesizer and native UNUserNotificationCenter banners.
@MainActor
public final class AnnouncementService: NSObject, UNUserNotificationCenterDelegate {
    private let synthesizer = NSSpeechSynthesizer()
    private let settings: AppSettings

    public struct VoiceOption: Identifiable, Hashable {
        public let id: String
        public let displayName: String
    }

    public init(settings: AppSettings) {
        self.settings = settings
        super.init()
        configureNotifications()
    }

    private func configureNotifications() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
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
        if settings.speakOnConnect { speak(spoken) }
        if settings.showBannerNotification {
            let modeLabel = device.noiseControlMode.label(for: device.modelFamily)
            let subtitle = device.battery.compactLabel.map { "Connected • Battery \($0) • \(modeLabel)" } ?? "Connected to your MacBook"
            postBanner(title: device.name, body: subtitle)
        }
    }

    public func announceDisconnected(deviceName: String) {
        let cleanName = friendlySpokenName(for: deviceName)
        if settings.speakOnDisconnect { speak("\(cleanName) disconnected.") }
        if settings.showBannerNotification { postBanner(title: deviceName, body: "Disconnected") }
    }

    public func testAnnouncement() {
        speak("Sony W H 1000 X M 6 connected, battery at 88 percent.")
        postBanner(title: "WH-1000XM6", body: "Connected • Battery 88% • ANC")
    }

    public func speak(_ text: String) {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking() }
        if !settings.speechVoiceIdentifier.isEmpty {
            synthesizer.setVoice(NSSpeechSynthesizer.VoiceName(rawValue: settings.speechVoiceIdentifier))
        } else {
            synthesizer.setVoice(nil)
        }
        let normalized = max(0.35, min(0.65, settings.speechRate))
        synthesizer.rate = Float(135.0 + ((normalized - 0.35) / 0.30) * 110.0)
        synthesizer.volume = 0.95
        synthesizer.startSpeaking(text)
    }

    public static func availableEnglishVoices() -> [VoiceOption] {
        NSSpeechSynthesizer.availableVoices.compactMap { voiceName in
            let attrs = NSSpeechSynthesizer.attributes(forVoice: voiceName)
            let locale = (attrs[.localeIdentifier] as? String) ?? ""
            guard locale.lowercased().hasPrefix("en") else { return nil }
            let name = (attrs[.name] as? String) ?? voiceName.rawValue
            return VoiceOption(id: voiceName.rawValue, displayName: "\(name) (\(locale))")
        }.sorted { $0.displayName < $1.displayName }
    }

    private func postBanner(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body; content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "sonybar.event.\(UUID().uuidString)", content: content, trigger: nil))
    }

    private func friendlySpokenName(for rawName: String) -> String {
        rawName
            .replacingOccurrences(of: "WH-1000XM6", with: "Sony W H 1000 X M 6")
            .replacingOccurrences(of: "WH-1000XM5", with: "Sony W H 1000 X M 5")
            .replacingOccurrences(of: "WH-1000XM4", with: "Sony W H 1000 X M 4")
            .replacingOccurrences(of: "WF-1000XM6", with: "Sony W F 1000 X M 6")
            .replacingOccurrences(of: "WF-1000XM5", with: "Sony W F 1000 X M 5")
            .replacingOccurrences(of: "WF-1000XM4", with: "Sony W F 1000 X M 4")
            .replacingOccurrences(of: "WF-1000XM3", with: "Sony W F 1000 X M 3")
    }
}
