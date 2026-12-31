import Foundation
import Combine

public enum MenuBarDisplayStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case iconAndBattery = "Icon & Battery"
    case iconOnly = "Icon Only"
    case compact = "Compact"

    public var id: String { rawValue }
}

public enum MenuBarVisibility: String, CaseIterable, Identifiable, Codable, Sendable {
    case always = "Always"
    case whenConnected = "When Connected"
    case whenActiveAudioOutput = "When Active Output"

    public var id: String { rawValue }
}

public enum OnConnectModePreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case keepCurrent = "Keep Headset Setting"
    case noiseCanceling = "Noise Canceling"
    case ambientSound = "Ambient Sound"
    case off = "Off"

    public var id: String { rawValue }
}

@MainActor
public final class AppSettings: ObservableObject {
    private enum Keys {
        static let speakOnConnect = "sonybar.speakOnConnect"
        static let speakOnDisconnect = "sonybar.speakOnDisconnect"
        static let showBannerNotification = "sonybar.showBannerNotification"
        static let includeBatteryInAnnouncement = "sonybar.includeBatteryInAnnouncement"
        static let speechRate = "sonybar.speechRate"
        static let speechVolume = "sonybar.speechVolume"
        static let speechVoiceIdentifier = "sonybar.speechVoiceIdentifier"
        static let lowBatteryAlertEnabled = "sonybar.lowBatteryAlertEnabled"
        static let lowBatteryThreshold = "sonybar.lowBatteryThreshold"
        static let speakLowBatteryAlert = "sonybar.speakLowBatteryAlert"
        static let onConnectModePreference = "sonybar.onConnectModePreference"
        static let menuBarDisplayStyle = "sonybar.menuBarDisplayStyle"
        static let menuBarVisibility = "sonybar.menuBarVisibility"
        static let showBatteryInMenuBar = "sonybar.showBatteryInMenuBar"
        static let hideIconWhenDisconnected = "sonybar.hideIconWhenDisconnected"
        static let hideDisconnectedDevices = "sonybar.hideDisconnectedDevices"
        static let globalHotkeysEnabled = "sonybar.globalHotkeysEnabled"
        static let autoCheckForUpdates = "sonybar.autoCheckForUpdates"
        static let includePrereleaseUpdates = "sonybar.includePrereleaseUpdates"
        static let skippedUpdateVersion = "sonybar.skippedUpdateVersion"
        static let lastUpdateCheckDate = "sonybar.lastUpdateCheckDate"
        static let lastUpdateETag = "sonybar.lastUpdateETag"
        static let lastUpdateETagEndpoint = "sonybar.lastUpdateETagEndpoint"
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
        didSet {
            let clamped = min(max(speechRate, 0.35), 0.65)
            if clamped != speechRate {
                speechRate = clamped
                return
            }
            defaults.set(speechRate, forKey: Keys.speechRate)
        }
    }

    /// AVSpeechUtterance volume (0.2 ... 1.0; default 0.95)
    @Published public var speechVolume: Float {
        didSet {
            let clamped = min(max(speechVolume, 0.2), 1.0)
            if clamped != speechVolume {
                speechVolume = clamped
                return
            }
            defaults.set(speechVolume, forKey: Keys.speechVolume)
        }
    }

    /// Optional voice identifier (empty = macOS system default voice)
    @Published public var speechVoiceIdentifier: String {
        didSet { defaults.set(speechVoiceIdentifier, forKey: Keys.speechVoiceIdentifier) }
    }

    @Published public var lowBatteryAlertEnabled: Bool {
        didSet { defaults.set(lowBatteryAlertEnabled, forKey: Keys.lowBatteryAlertEnabled) }
    }

    /// Low battery alert threshold percentage (10 ... 30; default 20)
    @Published public var lowBatteryThreshold: Int {
        didSet {
            let clamped = min(max(lowBatteryThreshold, 10), 30)
            if clamped != lowBatteryThreshold {
                lowBatteryThreshold = clamped
                return
            }
            defaults.set(lowBatteryThreshold, forKey: Keys.lowBatteryThreshold)
        }
    }

    @Published public var speakLowBatteryAlert: Bool {
        didSet { defaults.set(speakLowBatteryAlert, forKey: Keys.speakLowBatteryAlert) }
    }

    /// Defaults to `.keepCurrent` so initial connections remain GET-only unless opted in.
    @Published public var onConnectModePreference: OnConnectModePreference {
        didSet { defaults.set(onConnectModePreference.rawValue, forKey: Keys.onConnectModePreference) }
    }

    @Published public var menuBarDisplayStyle: MenuBarDisplayStyle {
        didSet {
            defaults.set(menuBarDisplayStyle.rawValue, forKey: Keys.menuBarDisplayStyle)
            defaults.set(menuBarDisplayStyle != .iconOnly, forKey: Keys.showBatteryInMenuBar)
        }
    }

    public var showBatteryInMenuBar: Bool {
        get { menuBarDisplayStyle != .iconOnly }
        set {
            if newValue {
                if menuBarDisplayStyle == .iconOnly {
                    menuBarDisplayStyle = .iconAndBattery
                } else {
                    defaults.set(true, forKey: Keys.showBatteryInMenuBar)
                }
            } else if menuBarDisplayStyle != .iconOnly {
                menuBarDisplayStyle = .iconOnly
            } else {
                defaults.set(false, forKey: Keys.showBatteryInMenuBar)
            }
        }
    }

    @Published public var menuBarVisibility: MenuBarVisibility {
        didSet {
            defaults.set(menuBarVisibility.rawValue, forKey: Keys.menuBarVisibility)
            defaults.set(menuBarVisibility != .always, forKey: Keys.hideIconWhenDisconnected)
        }
    }

    /// Legacy compatibility view over `menuBarVisibility`.
    public var hideIconWhenDisconnected: Bool {
        get { menuBarVisibility != .always }
        set { menuBarVisibility = newValue ? .whenConnected : .always }
    }

    /// When true (default), hides disconnected paired devices from the main header while another device is connected.
    @Published public var hideDisconnectedDevices: Bool {
        didSet { defaults.set(hideDisconnectedDevices, forKey: Keys.hideDisconnectedDevices) }
    }

    @Published public var globalHotkeysEnabled: Bool {
        didSet { defaults.set(globalHotkeysEnabled, forKey: Keys.globalHotkeysEnabled) }
    }

    @Published public var autoCheckForUpdates: Bool {
        didSet { defaults.set(autoCheckForUpdates, forKey: Keys.autoCheckForUpdates) }
    }

    @Published public var includePrereleaseUpdates: Bool {
        didSet { defaults.set(includePrereleaseUpdates, forKey: Keys.includePrereleaseUpdates) }
    }

    @Published public var skippedUpdateVersion: String {
        didSet { defaults.set(skippedUpdateVersion, forKey: Keys.skippedUpdateVersion) }
    }

    @Published public var lastUpdateCheckDate: Date? {
        didSet {
            if let date = lastUpdateCheckDate {
                defaults.set(date, forKey: Keys.lastUpdateCheckDate)
            } else {
                defaults.removeObject(forKey: Keys.lastUpdateCheckDate)
            }
        }
    }

    @Published public var lastUpdateETag: String {
        didSet { defaults.set(lastUpdateETag, forKey: Keys.lastUpdateETag) }
    }

    @Published public var lastUpdateETagEndpoint: String {
        didSet { defaults.set(lastUpdateETagEndpoint, forKey: Keys.lastUpdateETagEndpoint) }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let persistedStyleRaw = defaults.string(forKey: Keys.menuBarDisplayStyle)
        let persistedVisibilityRaw = defaults.string(forKey: Keys.menuBarVisibility)
        let persistedShowBattery = defaults.object(forKey: Keys.showBatteryInMenuBar) as? Bool
        let persistedHideIcon = defaults.object(forKey: Keys.hideIconWhenDisconnected) as? Bool

        defaults.register(defaults: [
            Keys.speakOnConnect: true,
            Keys.speakOnDisconnect: false,
            Keys.showBannerNotification: true,
            Keys.includeBatteryInAnnouncement: true,
            Keys.speechRate: Float(0.50),
            Keys.speechVolume: Float(0.95),
            Keys.speechVoiceIdentifier: "",
            Keys.lowBatteryAlertEnabled: true,
            Keys.lowBatteryThreshold: 20,
            Keys.speakLowBatteryAlert: true,
            Keys.onConnectModePreference: OnConnectModePreference.keepCurrent.rawValue,
            Keys.hideDisconnectedDevices: true,
            Keys.globalHotkeysEnabled: false,
            Keys.autoCheckForUpdates: true,
            Keys.includePrereleaseUpdates: false,
            Keys.skippedUpdateVersion: "",
            Keys.lastUpdateETag: "",
            Keys.lastUpdateETagEndpoint: ""
        ])

        self.speakOnConnect = defaults.bool(forKey: Keys.speakOnConnect)
        self.speakOnDisconnect = defaults.bool(forKey: Keys.speakOnDisconnect)
        self.showBannerNotification = defaults.bool(forKey: Keys.showBannerNotification)
        self.includeBatteryInAnnouncement = defaults.bool(forKey: Keys.includeBatteryInAnnouncement)
        self.speechRate = min(max(defaults.float(forKey: Keys.speechRate), 0.35), 0.65)
        self.speechVolume = min(max(defaults.float(forKey: Keys.speechVolume), 0.2), 1.0)
        self.speechVoiceIdentifier = defaults.string(forKey: Keys.speechVoiceIdentifier) ?? ""
        self.lowBatteryAlertEnabled = defaults.bool(forKey: Keys.lowBatteryAlertEnabled)
        self.lowBatteryThreshold = min(max(defaults.integer(forKey: Keys.lowBatteryThreshold), 10), 30)
        self.speakLowBatteryAlert = defaults.bool(forKey: Keys.speakLowBatteryAlert)
        self.onConnectModePreference = OnConnectModePreference(
            rawValue: defaults.string(forKey: Keys.onConnectModePreference) ?? ""
        ) ?? .keepCurrent

        if let rawStyle = persistedStyleRaw, let parsed = MenuBarDisplayStyle(rawValue: rawStyle) {
            self.menuBarDisplayStyle = parsed
        } else if persistedShowBattery == false {
            self.menuBarDisplayStyle = .iconOnly
        } else {
            self.menuBarDisplayStyle = .iconAndBattery
        }

        if let rawVisibility = persistedVisibilityRaw, let parsed = MenuBarVisibility(rawValue: rawVisibility) {
            self.menuBarVisibility = parsed
        } else if persistedHideIcon == false {
            self.menuBarVisibility = .always
        } else {
            self.menuBarVisibility = .whenConnected
        }

        self.hideDisconnectedDevices = defaults.bool(forKey: Keys.hideDisconnectedDevices)
        self.globalHotkeysEnabled = defaults.bool(forKey: Keys.globalHotkeysEnabled)
        self.autoCheckForUpdates = defaults.bool(forKey: Keys.autoCheckForUpdates)
        self.includePrereleaseUpdates = defaults.bool(forKey: Keys.includePrereleaseUpdates)
        self.skippedUpdateVersion = defaults.string(forKey: Keys.skippedUpdateVersion) ?? ""
        self.lastUpdateCheckDate = defaults.object(forKey: Keys.lastUpdateCheckDate) as? Date
        self.lastUpdateETag = defaults.string(forKey: Keys.lastUpdateETag) ?? ""
        self.lastUpdateETagEndpoint = defaults.string(forKey: Keys.lastUpdateETagEndpoint) ?? ""
    }
}
