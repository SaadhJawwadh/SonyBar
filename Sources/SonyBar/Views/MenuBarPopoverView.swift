import SwiftUI
import AppKit

public struct MenuBarPopoverView: View {
    @ObservedObject var bluetooth: BluetoothManager
    @ObservedObject var settings: AppSettings
    @ObservedObject var announcements: AnnouncementService
    @ObservedObject var launchAtLogin: LaunchAtLoginService
    @ObservedObject var systemAudio: SystemAudioService
    @ObservedObject var updater: UpdateService
    @ObservedObject var diagnostics: DiagnosticsLogger
    @ObservedObject var hotkeys: HotkeyService

    @State private var showingSettings = false
    @State private var settingsTab: SettingsTab = .general
    @State private var refreshRotation: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        bluetooth: BluetoothManager,
        settings: AppSettings,
        announcements: AnnouncementService,
        launchAtLogin: LaunchAtLoginService,
        systemAudio: SystemAudioService,
        updater: UpdateService,
        diagnostics: DiagnosticsLogger,
        hotkeys: HotkeyService
    ) {
        self.bluetooth = bluetooth
        self.settings = settings
        self.announcements = announcements
        self.launchAtLogin = launchAtLogin
        self.systemAudio = systemAudio
        self.updater = updater
        self.diagnostics = diagnostics
        self.hotkeys = hotkeys
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? updater.currentVersion.description
    }

    private var footerStatusColor: Color {
        if !bluetooth.isBluetoothPoweredOn { return .red }
        if let device = bluetooth.selectedDevice, device.isConnected {
            switch device.controlChannelState {
            case .ready:
                return .green
            case .connecting, .retrying:
                return .orange
            case .failed:
                return .red
            case .disconnected:
                return device.isControlChannelReady ? .green : .orange
            }
        }
        return .secondary
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if showingSettings {
                SettingsView(
                    settings: settings,
                    announcements: announcements,
                    launchAtLogin: launchAtLogin,
                    updater: updater,
                    diagnostics: diagnostics,
                    bluetooth: bluetooth,
                    hotkeys: hotkeys,
                    selectedTab: $settingsTab
                )
            } else {
                mainContent
            }

            Divider()
            footerBar
        }
        .frame(width: SonyBarTheme.popoverWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background { keyboardShortcutHandlers }
        .onAppear {
            syncRefreshRotation(isRefreshing: bluetooth.isRefreshing)
        }
        .onChange(of: bluetooth.isRefreshing) { _, isRefreshing in
            syncRefreshRotation(isRefreshing: isRefreshing)
        }
        .onChange(of: reduceMotion) { _, _ in
            syncRefreshRotation(isRefreshing: bluetooth.isRefreshing)
        }
    }

    // MARK: - Header & Footer

    private var headerBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.badge.mic")
                    .foregroundStyle(.tint)
                    .font(.system(size: 13.5, weight: .semibold))
                    .accessibilityHidden(true)

                Text("SonyBar")
                    .font(.system(size: 13, weight: .semibold))

                Text("v\(appVersion)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(.quaternary, in: Capsule())
            }

            Spacer(minLength: 4)

            if updater.hasAvailableUpdate {
                let versionLabel = updater.availableRelease.map { "v\($0.version.description)" } ?? "new version"
                Button {
                    toggleUpdatesView()
                } label: {
                    StatusDot(color: .accentColor, size: 7, isPulsing: true)
                }
                .buttonStyle(HoverIconButtonStyle(size: 22, cornerRadius: 6))
                .help("Update \(versionLabel) available")
                .accessibilityLabel("Update \(versionLabel) available")
            }

            Button {
                triggerRefresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .rotationEffect(.degrees(refreshRotation))
            }
            .buttonStyle(HoverIconButtonStyle(size: 24, cornerRadius: 6))
            .help("Refresh paired Sony & Pixel Buds devices (⌘R)")
            .accessibilityLabel("Refresh paired devices")

            Button {
                toggleSettings()
            } label: {
                Image(systemName: showingSettings ? "chevron.left.circle.fill" : "gearshape")
                    .font(.system(size: 13))
            }
            .buttonStyle(HoverIconButtonStyle(size: 24, cornerRadius: 6))
            .help(showingSettings ? "Back to Controls (⌘,)" : "Settings (⌘,)")
            .accessibilityLabel(showingSettings ? "Back to Controls" : "Settings")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var footerBar: some View {
        HStack(spacing: 7) {
            StatusDot(
                color: footerStatusColor,
                size: 6,
                isPulsing: bluetooth.isRefreshing
            )

            Text(bluetooth.statusMessage)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .help("Quit SonyBar (⌘Q)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - Main Content

    private var mainContent: some View {
        VStack(spacing: 10) {
            if updater.state.shouldShowBanner {
                UpdateBannerView(updater: updater)
            }

            if !bluetooth.isBluetoothPoweredOn {
                BluetoothOffCardView {
                    openBluetoothSettings()
                }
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

                    QuickTogglesView(
                        device: device,
                        settings: settings,
                        systemAudio: systemAudio,
                        onVolumeChange: { bluetooth.setVolume($0, for: device.id) },
                        onEQChange: { bluetooth.setEQPreset($0, for: device.id) },
                        onSpeakToChatToggle: { bluetooth.setSpeakToChat($0, for: device.id) },
                        onDSEEToggle: { bluetooth.setDSEEExtreme($0, for: device.id) },
                        onRingPixelBuds: { bluetooth.ringPixelBuds(mask: $0, for: device.id) },
                        onAnnounceNow: { bluetooth.announceCurrentStatus(for: device.id) }
                    )
                } else {
                    DisconnectedCardView(device: device) {
                        bluetooth.connect(deviceID: device.id)
                    }
                }
            } else {
                EmptyDevicesView(message: bluetooth.statusMessage) {
                    openBluetoothSettings()
                }
            }
        }
        .padding(12)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Keyboard Shortcuts

    private var keyboardShortcutHandlers: some View {
        Group {
            if !showingSettings,
               bluetooth.isBluetoothPoweredOn,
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

            Button("") { toggleSettings() }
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

    private func toggleSettings() {
        if showingSettings {
            showingSettings = false
            settingsTab = .general
        } else {
            settingsTab = .general
            showingSettings = true
        }
    }

    private func toggleUpdatesView() {
        if showingSettings && settingsTab == .updates {
            showingSettings = false
            settingsTab = .general
        } else {
            settingsTab = .updates
            showingSettings = true
        }
    }

    private func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }

    private func syncRefreshRotation(isRefreshing: Bool) {
        if isRefreshing && !reduceMotion {
            guard refreshRotation == 0 else { return }
            withAnimation(.linear(duration: 0.8).repeatForever(autoreverses: false)) {
                refreshRotation = 360
            }
        } else {
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) {
                refreshRotation = 0
            }
        }
    }
}

// MARK: - Secondary State Cards

private struct BluetoothOffCardView: View {
    let onOpenBluetoothSettings: () -> Void

    var body: some View {
        SonyBarCard(padding: 18) {
            VStack(spacing: 10) {
                Image(systemName: "bolt.horizontal.circle")
                    .font(.system(size: 30))
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)

                Text("Bluetooth is Turned Off")
                    .font(.system(size: 13, weight: .semibold))

                Text("Turn on Bluetooth in System Settings to connect and control your Sony headphones or Pixel Buds.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Open Bluetooth Settings", action: onOpenBluetoothSettings)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

private struct DisconnectedCardView: View {
    let device: SonyDevice
    let onConnect: () -> Void

    var body: some View {
        SonyBarCard(padding: 16) {
            VStack(spacing: 10) {
                Image(systemName: device.formFactor.sfSymbolName)
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Text("\(device.name) is currently disconnected")
                    .font(.system(size: 12.5, weight: .medium))
                    .multilineTextAlignment(.center)

                Text("SonyBar will automatically announce the connection as soon as your headphones power on and connect.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Connect Now", action: onConnect)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

private struct EmptyDevicesView: View {
    let message: String
    let onOpenBluetoothSettings: () -> Void

    var body: some View {
        SonyBarCard(padding: 22) {
            VStack(spacing: 10) {
                Image(systemName: "headphones")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Text("No Supported Headphones Found")
                    .font(.system(size: 13, weight: .semibold))

                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Open Bluetooth Settings", action: onOpenBluetoothSettings)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity)
        }
    }
}
