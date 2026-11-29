import Foundation
import Combine

@MainActor
public final class AppSettings: ObservableObject {
    private enum Keys {
        static let speakOnConnect = "sonybar.speakOnConnect"
        static let speakOnDisconnect = "sonybar.speakOnDisconnect"
        static let showBannerNotification = "sonybar.showBannerNotification"
        static let includeBatteryInAnnouncement = "sonybar.includeBatteryInAnnouncement"
        static let speechRate = "sonybar.speechRate"
        static let speechVoiceIdentifier = "sonybar.speechVoiceIdentifier"
        static let showBatteryInMenuBar = "sonybar.showBatteryInMenuBar"
        static let hideIconWhenDisconnected = "sonybar.hideIconWhenDisconnected"
    }

    private let defaults: UserDefaults

    @Published public var speakOnConnect: Bool {
        didSet { defaults.set(speakOnConnect, forKey: Keys.speakOnConnect) }
    }

    @Published public var speakOnDisconnect: Bool {
        didSet { defaults.set(speakOnDisconnect, forKey: Keys.speakOnDisconnect) }
    }

    @Published public var showBannerNotification: Bool {
        didSet { defaults.set(showBannerNotification, forKey: Keys.showBannerNotification) }
    }

    @Published public var includeBatteryInAnnouncement: Bool {
        didSet { defaults.set(includeBatteryInAnnouncement, forKey: Keys.includeBatteryInAnnouncement) }
    }

    /// AVSpeechUtterance rate (0.35 ... 0.65; default 0.50)
    @Published public var speechRate: Float {
        didSet { defaults.set(speechRate, forKey: Keys.speechRate) }
    }

    /// Optional voice identifier (empty = macOS system default voice)
    @Published public var speechVoiceIdentifier: String {
        didSet { defaults.set(speechVoiceIdentifier, forKey: Keys.speechVoiceIdentifier) }
    }

    @Published public var showBatteryInMenuBar: Bool {
        didSet { defaults.set(showBatteryInMenuBar, forKey: Keys.showBatteryInMenuBar) }
    }

    /// When true (default), the status bar icon only appears while a supported device is connected
    @Published public var hideIconWhenDisconnected: Bool {
        didSet { defaults.set(hideIconWhenDisconnected, forKey: Keys.hideIconWhenDisconnected) }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.speakOnConnect: true,
            Keys.speakOnDisconnect: false,
            Keys.showBannerNotification: true,
            Keys.includeBatteryInAnnouncement: true,
            Keys.speechRate: Float(0.50),
            Keys.speechVoiceIdentifier: "",
            Keys.showBatteryInMenuBar: true,
            Keys.hideIconWhenDisconnected: true
        ])

        self.speakOnConnect = defaults.bool(forKey: Keys.speakOnConnect)
        self.speakOnDisconnect = defaults.bool(forKey: Keys.speakOnDisconnect)
        self.showBannerNotification = defaults.bool(forKey: Keys.showBannerNotification)
        self.includeBatteryInAnnouncement = defaults.bool(forKey: Keys.includeBatteryInAnnouncement)
        self.speechRate = defaults.float(forKey: Keys.speechRate)
        self.speechVoiceIdentifier = defaults.string(forKey: Keys.speechVoiceIdentifier) ?? ""
        self.showBatteryInMenuBar = defaults.bool(forKey: Keys.showBatteryInMenuBar)
        self.hideIconWhenDisconnected = defaults.bool(forKey: Keys.hideIconWhenDisconnected)
    }
}
