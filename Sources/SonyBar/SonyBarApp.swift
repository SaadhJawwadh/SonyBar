import SwiftUI
import AppKit

@main
struct SonyBarApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var bluetooth: BluetoothManager
    @StateObject private var launchAtLogin: LaunchAtLoginService
    @StateObject private var systemAudio: SystemAudioService
    private let announcements: AnnouncementService

    init() {
        let appSettings = AppSettings()
        let announcementService = AnnouncementService(settings: appSettings)
        let btManager = BluetoothManager(settings: appSettings, announcements: announcementService)
        let loginService = LaunchAtLoginService()
        let audioService = SystemAudioService()

        _settings = StateObject(wrappedValue: appSettings)
        _bluetooth = StateObject(wrappedValue: btManager)
        _launchAtLogin = StateObject(wrappedValue: loginService)
        _systemAudio = StateObject(wrappedValue: audioService)
        self.announcements = announcementService

        if appSettings.hideIconWhenDisconnected && !btManager.hasConnectedDevice {
            announcementService.announceBackgroundLaunchIfHidden()
        }
    }

    private var menuBarIsVisible: Binding<Bool> {
        Binding(
            get: { !settings.hideIconWhenDisconnected || bluetooth.hasConnectedDevice },
            set: { _ in }
        )
    }

    var body: some Scene {
        MenuBarExtra(isInserted: menuBarIsVisible) {
            MenuBarPopoverView(
                bluetooth: bluetooth,
                settings: settings,
                announcements: announcements,
                launchAtLogin: launchAtLogin,
                systemAudio: systemAudio
            )
            .frame(width: 344)
            .fixedSize(horizontal: false, vertical: true)
        } label: {
            MenuBarStatusLabel(bluetooth: bluetooth, settings: settings)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarStatusLabel: View {
    @ObservedObject var bluetooth: BluetoothManager
    @ObservedObject var settings: AppSettings

    var body: some View {
        HStack(spacing: 4) {
            if let active = bluetooth.selectedDevice, active.isConnected {
                Image(systemName: active.formFactor.sfSymbolName)
                if settings.showBatteryInMenuBar, let batteryText = active.battery.compactLabel {
                    Text(batteryText)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                }
            } else {
                Image(systemName: "headphones")
                    .opacity(0.65)
            }
        }
    }
}
