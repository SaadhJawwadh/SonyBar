import SwiftUI
import AppKit

public struct MenuBarPopoverView: View {
    @ObservedObject var bluetooth: BluetoothManager
    @ObservedObject var systemAudio: SystemAudioService
    @ObservedObject var updater: UpdateService
    private let onOpenSettings: (SettingsTab) -> Void

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    public init(
        bluetooth: BluetoothManager,
        systemAudio: SystemAudioService,
        updater: UpdateService,
        onOpenSettings: @escaping (SettingsTab) -> Void
    ) {
        self.bluetooth = bluetooth
        self.systemAudio = systemAudio
        self.updater = updater
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        VStack(spacing: 10) {
            if updater.state.shouldShowBanner {
                UpdateBannerView(updater: updater, style: .compact)
                    .padding(.horizontal, 10)

                ControlCenterDivider()
            }

            if !bluetooth.isBluetoothPoweredOn {
                bluetoothOffState
            } else if let device = bluetooth.selectedDevice {
                DeviceHeaderView(
                    devices: bluetooth.devices,
                    selectedDevice: device,
                    isCurrentAudioOutput: systemAudio.isCurrentOutput(matchingDeviceName: device.name),
                    onSelect: { bluetooth.selectedDeviceID = $0 },
                    onConnectToggle: {
                        device.isConnected
                            ? bluetooth.disconnect(deviceID: device.id)
                            : bluetooth.connect(deviceID: device.id)
                    },
                    onRetryControl: { bluetooth.reconnectControlChannel(for: device.id) },
                    onRouteAudioHere: { _ = systemAudio.routeOutput(matchingDeviceName: device.name) }
                )

                if device.isConnected {
                    ControlCenterDivider()

                    NoiseControlView(
                        device: device,
                        onModeChange: { bluetooth.setNoiseControl(mode: $0, for: device.id) },
                        onAmbientLevelChange: {
                            bluetooth.setNoiseControl(mode: .ambientSound, ambientLevel: $0, for: device.id)
                        },
                        onFocusVoiceToggle: {
                            bluetooth.setNoiseControl(mode: .ambientSound, focusOnVoice: $0, for: device.id)
                        }
                    )

                    ControlCenterDivider()

                    QuickTogglesView(
                        device: device,
                        systemAudio: systemAudio,
                        onVolumeChange: { bluetooth.setVolume($0, for: device.id) },
                        onEQChange: { bluetooth.setEQPreset($0, for: device.id) },
                        onSpeakToChatToggle: { bluetooth.setSpeakToChat($0, for: device.id) },
                        onDSEEToggle: { bluetooth.setDSEEExtreme($0, for: device.id) },
                        onRingPixelBuds: { bluetooth.ringPixelBuds(mask: $0, for: device.id) }
                    )
                } else {
                    disconnectedPrompt(for: device)
                }
            } else {
                emptyDevicesState
            }

            ControlCenterDivider()

            footerMenu
        }
        .padding(.vertical, 8)
        .frame(width: SonyBarTheme.popoverWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background { keyboardShortcutHandlers }
    }

    // MARK: - Footer Menu

    private var footerMenu: some View {
        VStack(spacing: 1) {
            if let device = bluetooth.selectedDevice, bluetooth.isBluetoothPoweredOn, device.isConnected {
                ControlCenterMenuRow("Announce Status", systemImage: "speaker.wave.2") {
                    bluetooth.announceCurrentStatus(for: device.id)
                }
            }

            ControlCenterMenuRow("Refresh Devices", systemImage: "arrow.clockwise", action: triggerRefresh) {
                if bluetooth.isRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 14, height: 14)
                } else {
                    Text("⌘R")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.tertiary)
                }
            }

            ControlCenterMenuRow(
                "Settings…",
                systemImage: "gearshape",
                shortcut: "⌘,",
                badgeColor: updater.hasAvailableUpdate ? .accentColor : nil
            ) {
                openSettingsWindow(tab: updater.hasAvailableUpdate ? .updates : .general)
            }

            ControlCenterMenuRow("Quit SonyBar", systemImage: "power", shortcut: "⌘Q") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(.horizontal, 6)
    }

    // MARK: - Minimal Secondary States

    private var bluetoothOffState: some View {
        VStack(spacing: 8) {
            Image(systemName: "bolt.horizontal.circle")
                .font(.system(size: 26))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.red)
                .accessibilityHidden(true)

            Text("Bluetooth is Turned Off")
                .font(.system(size: 12.5, weight: .semibold))

            Text("Turn on Bluetooth in System Settings to connect your headphones.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button("Open Bluetooth Settings…", action: openBluetoothSettings)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .padding(.top, 2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
    }

    private func disconnectedPrompt(for device: SonyDevice) -> some View {
        VStack(spacing: 6) {
            Text("Power on your headphones to connect automatically.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity)
    }

    private var emptyDevicesState: some View {
        VStack(spacing: 8) {
            Image(systemName: "headphones")
                .font(.system(size: 26))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("No Supported Headphones")
                .font(.system(size: 12.5, weight: .semibold))

            Text(bluetooth.statusMessage)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button("Open Bluetooth Settings…", action: openBluetoothSettings)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .padding(.top, 2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Keyboard Shortcuts

    private var keyboardShortcutHandlers: some View {
        Group {
            if bluetooth.isBluetoothPoweredOn,
               let device = bluetooth.selectedDevice,
               device.isConnected {
                Button("") { bluetooth.setNoiseControl(mode: .noiseCanceling, for: device.id) }
                    .keyboardShortcut("1", modifiers: [])
                Button("") { bluetooth.setNoiseControl(mode: .ambientSound, for: device.id) }
                    .keyboardShortcut("2", modifiers: [])
                Button("") { bluetooth.setNoiseControl(mode: .off, for: device.id) }
                    .keyboardShortcut("3", modifiers: [])
            }

            Button("") { triggerRefresh() }
                .keyboardShortcut("r", modifiers: .command)

            Button("") { openSettingsWindow(tab: updater.hasAvailableUpdate ? .updates : .general) }
                .keyboardShortcut(",", modifiers: .command)

            Button("") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Actions

    private func triggerRefresh() {
        bluetooth.refreshPairedDevices(announceNewlyConnected: false)
        bluetooth.pollAllConnectedDevices()
        systemAudio.refresh()
    }

    private func openSettingsWindow(tab: SettingsTab) {
        onOpenSettings(tab)
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        openWindow(id: "settings")
        NSApp.activate()
        dismiss()
    }

    private func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }
}
