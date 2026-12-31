import Foundation
import AVFoundation
import Combine
import UserNotifications

/// Announces Sony & Pixel Buds connection, disconnection, low-battery, and update events
/// inside macOS using AVFoundation's AVSpeechSynthesizer and native UNUserNotificationCenter banners.
@MainActor
public final class AnnouncementService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published public private(set) var notificationAuthStatus: UNAuthorizationStatus = .notDetermined
    @Published public private(set) var availableVoices: [VoiceOption] = []

    private lazy var synthesizer: AVSpeechSynthesizer? = {
        guard Bundle.main.bundleIdentifier != nil else { return nil }
        return AVSpeechSynthesizer()
    }()
    private let settings: AppSettings
    private let observerStorage = VoiceObserverStorage()
    private var didLoadVoices = false

    public struct VoiceOption: Identifiable, Hashable, Sendable {
        public let id: String
        public let displayName: String

        public init(id: String, displayName: String) {
            self.id = id
            self.displayName = displayName
        }
    }

    private final class VoiceObserverStorage: @unchecked Sendable {
        private let lock = NSLock()
        private var observer: NSObjectProtocol?

        func set(_ newObserver: NSObjectProtocol?) {
            lock.lock()
            let old = observer
            observer = newObserver
            lock.unlock()
            if let old {
                NotificationCenter.default.removeObserver(old)
            }
        }
    }

    private enum SpokenNameTable {
        static let replacements: [(pattern: String, replacement: String)] = [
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
            ("LinkBuds", "Sony LinkBuds"),
            ("Pixel Buds Pro 2", "Google Pixel Buds Pro 2"),
            ("Pixel Buds Pro", "Google Pixel Buds Pro"),
            ("Pixel Buds A-Series", "Google Pixel Buds A Series"),
            ("Pixel Buds 2a", "Google Pixel Buds 2 A")
        ]
    }

    public init(settings: AppSettings) {
        self.settings = settings
        super.init()
        configureNotifications()
        observeVoiceChanges()
    }

    deinit {
        observerStorage.set(nil)
    }

    private func observeVoiceChanges() {
        let token = NotificationCenter.default.addObserver(
            forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.didLoadVoices else { return }
                self.availableVoices = Self.availableEnglishVoices()
            }
        }
        observerStorage.set(token)
    }

    public func loadVoicesIfNeeded() {
        guard !didLoadVoices else { return }
        didLoadVoices = true
        availableVoices = Self.availableEnglishVoices()
    }

    private func configureNotifications() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        requestNotificationAuthorization()
    }

    public func requestNotificationAuthorization() {
        guard Bundle.main.bundleIdentifier != nil else {
            notificationAuthStatus = .notDetermined
            return
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] _, _ in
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
        let cleanName = Self.friendlySpokenName(for: device.name)
        var spoken = "\(cleanName) connected."
        if settings.includeBatteryInAnnouncement, let batterySpeech = device.battery.spokenSummary {
            spoken = "\(cleanName) connected, \(batterySpeech)."
        }
        if settings.speakOnConnect {
            speak(spoken)
        }
        if settings.showBannerNotification {
            let modeLabel = device.noiseControlMode.label(for: device.modelFamily)
            let subtitle = device.battery.compactLabel.map { "Connected • Battery \($0) • \(modeLabel)" } ?? "Connected to your Mac"
            postBanner(title: device.name, body: subtitle)
        }
    }

    public func announceDisconnected(deviceName: String) {
        let cleanName = Self.friendlySpokenName(for: deviceName)
        if settings.speakOnDisconnect {
            speak("\(cleanName) disconnected.")
        }
        if settings.showBannerNotification {
            postBanner(title: deviceName, body: "Disconnected")
        }
    }

    public func announceLowBattery(device: SonyDevice, level: Int) {
        let cleanName = Self.friendlySpokenName(for: device.name)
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
            let cleanName = Self.friendlySpokenName(for: device.name)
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
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        let utterance = AVSpeechUtterance(string: text)
        if !settings.speechVoiceIdentifier.isEmpty,
           let selected = AVSpeechSynthesisVoice(identifier: settings.speechVoiceIdentifier) {
            utterance.voice = selected
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        }
        utterance.rate = min(
            max(settings.speechRate, AVSpeechUtteranceMinimumSpeechRate),
            AVSpeechUtteranceMaximumSpeechRate
        )
        utterance.volume = min(max(settings.speechVolume, 0.2), 1.0)
        synthesizer.speak(utterance)
    }

    nonisolated public static func availableEnglishVoices() -> [VoiceOption] {
        var seen = Set<String>()
        var options: [VoiceOption] = []
        for voice in AVSpeechSynthesisVoice.speechVoices() {
            guard voice.language.lowercased().hasPrefix("en"),
                  seen.insert(voice.identifier).inserted else {
                continue
            }
            options.append(VoiceOption(id: voice.identifier, displayName: "\(voice.name) (\(voice.language))"))
        }
        return options.sorted { $0.displayName < $1.displayName }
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

    nonisolated public static func friendlySpokenName(for rawName: String) -> String {
        var result = rawName
        for entry in SpokenNameTable.replacements {
            if result.range(of: entry.pattern, options: .caseInsensitive) != nil {
                result = result.replacingOccurrences(of: entry.pattern, with: entry.replacement, options: .caseInsensitive)
                break
            }
        }
        while result.range(of: "Sony Sony ", options: .caseInsensitive) != nil {
            result = result.replacingOccurrences(of: "Sony Sony ", with: "Sony ", options: .caseInsensitive)
        }
        while result.range(of: "Google Google ", options: .caseInsensitive) != nil {
            result = result.replacingOccurrences(of: "Google Google ", with: "Google ", options: .caseInsensitive)
        }
        return result
    }
}
