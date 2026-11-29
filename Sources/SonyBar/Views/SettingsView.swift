import SwiftUI

public struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    let announcements: AnnouncementService
    @ObservedObject var launchAtLogin: LaunchAtLoginService

    private let voices = AnnouncementService.availableEnglishVoices()

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Connection Announcements").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                Toggle("Announce aloud when connected", isOn: $settings.speakOnConnect)
                Toggle("Announce aloud when disconnected", isOn: $settings.speakOnDisconnect)
                Toggle("Include battery level in announcement", isOn: $settings.includeBatteryInAnnouncement)
                Toggle("Show macOS notification banner", isOn: $settings.showBannerNotification)
                Divider().padding(.vertical, 2)
                HStack {
                    Text("Voice").font(.system(size: 11.5))
                    Spacer()
                    Picker("", selection: $settings.speechVoiceIdentifier) {
                        Text("System Default").tag("")
                        ForEach(voices) { voice in Text(voice.displayName).tag(voice.id) }
                    }.labelsHidden().frame(width: 175)
                }
                HStack {
                    Text("Speech Rate").font(.system(size: 11.5))
                    Slider(value: $settings.speechRate, in: 0.35...0.65)
                }
                Button { announcements.testAnnouncement() } label: {
                    Label("Test Connection Announcement", systemImage: "speaker.wave.2.fill").frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).controlSize(.small)
            }
            .toggleStyle(.switch).controlSize(.small).font(.system(size: 12)).padding(12)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 8) {
                Text("Menu Bar & Startup").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                Toggle("Only show menu bar icon when connected", isOn: $settings.hideIconWhenDisconnected)
                Toggle("Show battery % next to menu bar icon", isOn: $settings.showBatteryInMenuBar)
                Toggle("Launch SonyBar at login", isOn: Binding(get: { launchAtLogin.isEnabled }, set: { launchAtLogin.setEnabled($0) }))
            }
            .toggleStyle(.switch).controlSize(.small).font(.system(size: 12)).padding(12)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
        }
        .padding(12).fixedSize(horizontal: false, vertical: true)
    }
}
