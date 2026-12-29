import SwiftUI
import AppKit
import Combine

@MainActor
private final class AppCoordinator: ObservableObject {
    @Published var forceRevealMenuBar: Bool = false
    @Published var selectedSettingsTab: SettingsTab = .general
    private var cancellables: Set<AnyCancellable> = []

    func bind(
        settings: AppSettings,
        hotkeys: HotkeyService,
        diagnostics: DiagnosticsLogger
    ) {
        hotkeys.setEnabled(settings.globalHotkeysEnabled)

        settings.$globalHotkeysEnabled
            .removeDuplicates()
            .dropFirst()
            .sink { [weak hotkeys, weak diagnostics] enabled in
                Task { @MainActor [weak hotkeys, weak diagnostics] in
                    hotkeys?.setEnabled(enabled)
                    diagnostics?.log(
                        enabled ? "Global hotkeys enabled" : "Global hotkeys disabled",
                        category: .hotkey
                    )
                }
            }
            .store(in: &cancellables)

        hotkeys.$lastError
            .compactMap { $0 }
            .removeDuplicates()
            .sink { [weak diagnostics] errorText in
                Task { @MainActor [weak diagnostics] in
                    diagnostics?.log(errorText, category: .hotkey, level: .warning)
                }
            }
            .store(in: &cancellables)
    }
}

@MainActor
final class SonyBarAppDelegate: NSObject, NSApplicationDelegate {
    var onLaunch: (() -> Void)?
    var onReopen: (() -> Void)?
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        onLaunch?()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        onReopen?()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }
}

@main
struct SonyBarApp: App {
    @NSApplicationDelegateAdaptor(SonyBarAppDelegate.self) private var appDelegate

    @StateObject private var settings: AppSettings
    @StateObject private var diagnostics: DiagnosticsLogger
    @StateObject private var announcements: AnnouncementService
    @StateObject private var bluetooth: BluetoothManager
    @StateObject private var launchAtLogin: LaunchAtLoginService
    @StateObject private var systemAudio: SystemAudioService
    @StateObject private var updater: UpdateService
    @StateObject private var hotkeys: HotkeyService
    @StateObject private var coordinator: AppCoordinator

    init() {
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
        let appCoordinator = AppCoordinator()
        appCoordinator.bind(settings: appSettings, hotkeys: hotkeyService, diagnostics: diagLogger)

        _settings = StateObject(wrappedValue: appSettings)
        _diagnostics = StateObject(wrappedValue: diagLogger)
        _announcements = StateObject(wrappedValue: announcementService)
        _bluetooth = StateObject(wrappedValue: btManager)
        _launchAtLogin = StateObject(wrappedValue: loginService)
        _systemAudio = StateObject(wrappedValue: audioService)
        _updater = StateObject(wrappedValue: updateService)
        _hotkeys = StateObject(wrappedValue: hotkeyService)
        _coordinator = StateObject(wrappedValue: appCoordinator)

        appDelegate.onLaunch = { [weak updateService, weak diagLogger] in
            diagLogger?.log("SonyBar launched", category: .system)
            updateService?.startBackgroundChecks()
        }
        appDelegate.onReopen = { [weak appCoordinator, weak diagLogger] in
            appCoordinator?.forceRevealMenuBar = true
            diagLogger?.log("Reopen requested — revealing menu bar item", category: .system)
        }
        appDelegate.onTerminate = { [weak btManager, weak audioService, weak updateService, weak hotkeyService] in
            btManager?.stopMonitoring()
            audioService?.stopListening()
            updateService?.stopBackgroundChecks()
            hotkeyService?.unregisterAll()
        }

        if appSettings.hideIconWhenDisconnected && !btManager.hasConnectedDevice {
            announcementService.announceBackgroundLaunchIfHidden()
        }
    }

    private var menuBarIsVisible: Binding<Bool> {
        Binding(
            get: {
                coordinator.forceRevealMenuBar
                    || !settings.hideIconWhenDisconnected
                    || bluetooth.hasConnectedDevice
            },
            set: { _ in }
        )
    }

    var body: some Scene {
        MenuBarExtra(isInserted: menuBarIsVisible) {
            MenuBarPopoverView(
                bluetooth: bluetooth,
                systemAudio: systemAudio,
                updater: updater,
                onOpenSettings: { tab in
                    coordinator.selectedSettingsTab = tab
                }
            )
            .frame(width: SonyBarTheme.popoverWidth)
            .fixedSize(horizontal: false, vertical: true)
        } label: {
            MenuBarStatusLabel(bluetooth: bluetooth, settings: settings)
        }
        .menuBarExtraStyle(.window)

        Window("SonyBar Settings", id: "settings") {
            SettingsView(
                settings: settings,
                announcements: announcements,
                launchAtLogin: launchAtLogin,
                updater: updater,
                diagnostics: diagnostics,
                bluetooth: bluetooth,
                hotkeys: hotkeys,
                selectedTab: $coordinator.selectedSettingsTab
            )
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

private struct MenuBarStatusLabel: View {
    @ObservedObject var bluetooth: BluetoothManager
    @ObservedObject var settings: AppSettings

    var body: some View {
        HStack(spacing: 4) {
            if let active = bluetooth.selectedDevice, active.isConnected {
                switch settings.menuBarDisplayStyle {
                case .iconAndBattery:
                    Image(systemName: active.formFactor.sfSymbolName)
                    if let batteryText = active.battery.compactLabel {
                        batteryLabel(text: batteryText, charging: active.battery.isAnyCharging)
                    }
                case .iconOnly:
                    Image(systemName: active.formFactor.sfSymbolName)
                case .compact:
                    if let batteryText = active.battery.compactLabel {
                        batteryLabel(text: batteryText, charging: active.battery.isAnyCharging)
                    } else {
                        Image(systemName: active.formFactor.sfSymbolName)
                    }
                }
            } else {
                Image(systemName: "headphones")
                    .opacity(0.65)
            }
        }
    }

    private func batteryLabel(text: String, charging: Bool) -> some View {
        HStack(spacing: 2) {
            if charging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8, weight: .bold))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
        }
    }
}
