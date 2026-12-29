import SwiftUI
import AppKit
import Combine

@MainActor
final class SonyBarAppDelegate: NSObject, NSApplicationDelegate {
    private var settings: AppSettings?
    private var diagnostics: DiagnosticsLogger?
    private var announcements: AnnouncementService?
    private var bluetooth: BluetoothManager?
    private var launchAtLogin: LaunchAtLoginService?
    private var systemAudio: SystemAudioService?
    private var updater: UpdateService?
    private var hotkeys: HotkeyService?
    private var popoverController: StatusBarPopoverController?
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let appSettings = AppSettings()
        let diagLogger = DiagnosticsLogger()
        let announcementService = AnnouncementService(settings: appSettings)
        let btManager = BluetoothManager(
            settings: appSettings,
            announcements: announcementService,
            diagnostics: diagLogger
        )
        let loginService = LaunchAtLoginService()
        let audioService = SystemAudioService()
        let updateService = UpdateService(
            settings: appSettings,
            diagnostics: diagLogger,
            onUpdateFound: { [weak announcementService] release in
                announcementService?.announceUpdateAvailable(version: release.version.description)
            }
        )
        let hotkeyService = HotkeyService { [weak btManager, weak audioService, weak diagLogger] action in
            guard let btManager else { return }
            guard let active = btManager.selectedDevice else {
                diagLogger?.log("Hotkey \(action.shortcutDisplay) ignored — no device selected", category: .hotkey)
                return
            }
            switch action {
            case .cycleNoiseControl:
                btManager.cycleNoiseControl(for: active.id)
            case .toggleSecondaryControl:
                if active.isPixelBuds {
                    let nextMuted = !(audioService?.isMuted ?? false)
                    audioService?.setMuted(nextMuted)
                    diagLogger?.log(
                        "Hotkey \(action.shortcutDisplay) \(nextMuted ? "muted" : "unmuted") system audio",
                        category: .hotkey
                    )
                } else {
                    let nextEnabled = !active.speakToChatEnabled
                    btManager.setSpeakToChat(nextEnabled, for: active.id)
                    diagLogger?.log(
                        "Hotkey \(action.shortcutDisplay) turned Speak-to-Chat \(nextEnabled ? "on" : "off")",
                        category: .hotkey
                    )
                }
            case .announceStatus:
                btManager.announceCurrentStatus(for: active.id)
                diagLogger?.log("Hotkey \(action.shortcutDisplay) announced device status", category: .hotkey)
            }
        }

        hotkeyService.setEnabled(appSettings.globalHotkeysEnabled)

        appSettings.$globalHotkeysEnabled
            .removeDuplicates()
            .dropFirst()
            .sink { [weak hotkeyService, weak diagLogger] enabled in
                Task { @MainActor [weak hotkeyService, weak diagLogger] in
                    hotkeyService?.setEnabled(enabled)
                    diagLogger?.log(
                        enabled ? "Global hotkeys enabled" : "Global hotkeys disabled",
                        category: .hotkey
                    )
                }
            }
            .store(in: &cancellables)

        hotkeyService.$lastError
            .compactMap { $0 }
            .removeDuplicates()
            .sink { [weak diagLogger] errorText in
                Task { @MainActor [weak diagLogger] in
                    diagLogger?.log(errorText, category: .hotkey, level: .warning)
                }
            }
            .store(in: &cancellables)

        let controller = StatusBarPopoverController(
            bluetooth: btManager,
            settings: appSettings,
            announcements: announcementService,
            launchAtLogin: loginService,
            systemAudio: audioService,
            updater: updateService,
            diagnostics: diagLogger,
            hotkeys: hotkeyService
        )

        self.settings = appSettings
        self.diagnostics = diagLogger
        self.announcements = announcementService
        self.bluetooth = btManager
        self.launchAtLogin = loginService
        self.systemAudio = audioService
        self.updater = updateService
        self.hotkeys = hotkeyService
        self.popoverController = controller

        controller.start()
        diagLogger.log("SonyBar launched", category: .system)
        updateService.startBackgroundChecks()

        if appSettings.hideIconWhenDisconnected && !btManager.hasConnectedDevice {
            announcementService.announceBackgroundLaunchIfHidden()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        popoverController?.handleReopen()
        diagnostics?.log("Reopen requested — revealing menu bar item", category: .system)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        popoverController?.tearDown()
        bluetooth?.stopMonitoring()
        systemAudio?.stopListening()
        updater?.stopBackgroundChecks()
        hotkeys?.unregisterAll()
        cancellables.removeAll()
    }
}

@main
struct SonyBarApp: App {
    @NSApplicationDelegateAdaptor(SonyBarAppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
