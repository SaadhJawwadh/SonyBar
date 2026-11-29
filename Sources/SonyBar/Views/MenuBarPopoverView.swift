import SwiftUI
import AppKit

public struct MenuBarPopoverView: View {
    @ObservedObject var bluetooth: BluetoothManager
    @ObservedObject var settings: AppSettings
    let announcements: AnnouncementService
    @ObservedObject var launchAtLogin: LaunchAtLoginService
    @ObservedObject var systemAudio: SystemAudioService

    @State private var showingSettings = false

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.badge.mic").foregroundStyle(.tint).font(.system(size: 13, weight: .semibold))
                    Text("SonyBar").font(.system(size: 13, weight: .semibold))
                    Text("v1.4.0").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1).background(.quaternary, in: Capsule())
                }
                Spacer()
                Button {
                    bluetooth.refreshPairedDevices(announceNewlyConnected: false)
                    bluetooth.pollAllConnectedDevices()
                    systemAudio.refresh()
                } label: { Image(systemName: "arrow.clockwise").font(.system(size: 12)) }
                .buttonStyle(.plain).help("Refresh paired Sony & Pixel Buds devices")

                Button { showingSettings.toggle() } label: {
                    Image(systemName: showingSettings ? "chevron.left.circle.fill" : "gearshape").font(.system(size: 13))
                }
                .buttonStyle(.plain).padding(.leading, 8).help(showingSettings ? "Back to Controls" : "Announcement & App Settings")
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Divider()

            if showingSettings {
                SettingsView(settings: settings, announcements: announcements, launchAtLogin: launchAtLogin)
            } else if let device = bluetooth.selectedDevice {
                VStack(spacing: 10) {
                    DeviceHeaderView(
                        devices: bluetooth.devices, selectedDevice: device,
                        onSelect: { bluetooth.selectedDeviceID = $0 },
                        onConnectToggle: { device.isConnected ? bluetooth.disconnect(deviceID: device.id) : bluetooth.connect(deviceID: device.id) },
                        onRetryControl: { bluetooth.reconnectControlChannel(for: device.id) }
                    )
                    if device.isConnected {
                        NoiseControlView(
                            device: device,
                            onModeChange: { bluetooth.setNoiseControl(mode: $0, for: device.id) },
                            onAmbientLevelChange: { bluetooth.setNoiseControl(mode: .ambientSound, ambientLevel: $0, for: device.id) },
                            onFocusVoiceToggle: { bluetooth.setNoiseControl(mode: .ambientSound, focusOnVoice: $0, for: device.id) }
                        )
                        QuickTogglesView(
                            device: device, settings: settings, systemAudio: systemAudio,
                            onVolumeChange: { bluetooth.setVolume($0, for: device.id) },
                            onEQChange: { bluetooth.setEQPreset($0, for: device.id) },
                            onSpeakToChatToggle: { bluetooth.setSpeakToChat($0, for: device.id) },
                            onDSEEToggle: { bluetooth.setDSEEExtreme($0, for: device.id) },
                            onRingPixelBuds: { bluetooth.ringPixelBuds(mask: $0, for: device.id) },
                            onAnnounceNow: { bluetooth.announceCurrentStatus(for: device.id) }
                        )
                    } else {
                        DisconnectedCardView(device: device) { bluetooth.connect(deviceID: device.id) }
                    }
                }
                .padding(12).fixedSize(horizontal: false, vertical: true)
            } else {
                EmptyDevicesView(message: bluetooth.statusMessage) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") { NSWorkspace.shared.open(url) }
                }
            }

            Divider()
            HStack {
                Text(bluetooth.statusMessage).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
        }
        .frame(width: 344).fixedSize(horizontal: false, vertical: true)
    }
}

private struct DisconnectedCardView: View {
    let device: SonyDevice; let onConnect: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: device.formFactor.sfSymbolName).font(.system(size: 28)).foregroundStyle(.secondary)
            Text("\(device.name) is currently disconnected").font(.system(size: 12.5, weight: .medium))
            Text("SonyBar will automatically announce the connection as soon as your headphones power on and connect.").font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Connect Now", action: onConnect).buttonStyle(.borderedProminent).controlSize(.small)
        }
        .padding(16).frame(maxWidth: .infinity).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct EmptyDevicesView: View {
    let message: String; let onOpenBluetoothSettings: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "headphones").font(.system(size: 32)).foregroundStyle(.secondary)
            Text("No Supported Headphones Found").font(.system(size: 13, weight: .semibold))
            Text(message).font(.system(size: 11.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Open Bluetooth Settings", action: onOpenBluetoothSettings).buttonStyle(.borderedProminent).controlSize(.small)
        }
        .padding(24).frame(maxWidth: .infinity)
    }
}
