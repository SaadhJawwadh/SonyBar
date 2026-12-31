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
    @ObservedObject var navigation: PopoverNavigationState
    private let onDismissPopover: () -> Void

    @State private var refreshBounceCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        bluetooth: BluetoothManager,
        settings: AppSettings,
        announcements: AnnouncementService,
        launchAtLogin: LaunchAtLoginService,
        systemAudio: SystemAudioService,
        updater: UpdateService,
        diagnostics: DiagnosticsLogger,
        hotkeys: HotkeyService,
        navigation: PopoverNavigationState,
        onDismissPopover: @escaping () -> Void
    ) {
        self.bluetooth = bluetooth
        self.settings = settings
        self.announcements = announcements
        self.launchAtLogin = launchAtLogin
        self.systemAudio = systemAudio
        self.updater = updater
        self.diagnostics = diagnostics
        self.hotkeys = hotkeys
        self.navigation = navigation
        self.onDismissPopover = onDismissPopover
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? updater.currentVersion.description
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar

            ZStack(alignment: .top) {
                popoverBodyContent
                    .id(navigation.showingSettings ? "settings" : "controls")
                    .transition(pageTransition)
            }
            .clipped()
            .animation(reduceMotion ? nil : SonyBarTheme.liquidSpring, value: navigation.showingSettings)

            footerBar
        }
        .frame(width: SonyBarTheme.popoverWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background { keyboardShortcutHandlers }
    }

    private var pageTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        if navigation.showingSettings {
            return .asymmetric(
                insertion: .opacity.combined(with: .move(edge: .trailing)),
                removal: .opacity.combined(with: .move(edge: .leading))
            )
        }
        return .asymmetric(
            insertion: .opacity.combined(with: .move(edge: .leading)),
            removal: .opacity.combined(with: .move(edge: .trailing))
        )
    }

    @ViewBuilder
    private var popoverBodyContent: some View {
        if navigation.showingSettings {
            SettingsView(
                settings: settings,
                announcements: announcements,
                launchAtLogin: launchAtLogin,
                updater: updater,
                diagnostics: diagnostics,
                bluetooth: bluetooth,
                hotkeys: hotkeys,
                selectedTab: $navigation.selectedSettingsTab
            )
        } else if !bluetooth.isBluetoothPoweredOn {
            VStack(spacing: 10) {
                if updater.state.shouldShowBanner {
                    UpdateBannerView(updater: updater, style: .compact)
                }
                BluetoothOffView(onOpenBluetoothSettings: openBluetoothSettings)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .fixedSize(horizontal: false, vertical: true)
        } else if let selected = bluetooth.selectedDevice {
            let connectedDevices = bluetooth.devices.filter(\.isConnected)
            let disconnectedDevices = bluetooth.devices.filter { !$0.isConnected }
            let hideDisconnected = settings.hideDisconnectedDevices && !connectedDevices.isEmpty
            let visibleDevices = hideDisconnected ? connectedDevices : bluetooth.devices
            let hiddenDevices = hideDisconnected ? disconnectedDevices : []
            let device = (hideDisconnected && !selected.isConnected) ? (connectedDevices.first ?? selected) : selected
            let isCurrentOutput = systemAudio.isCurrentOutput(
                matchingDeviceName: device.name,
                bluetoothAddress: device.id
            )

            VStack(spacing: 10) {
                if updater.state.shouldShowBanner {
                    UpdateBannerView(updater: updater, style: .compact)
                }

                DeviceHeaderView(
                    devices: visibleDevices,
                    selectedDevice: device,
                    isCurrentAudioOutput: isCurrentOutput,
                    hiddenDisconnectedDevices: hiddenDevices,
                    onSelect: { bluetooth.selectedDeviceID = $0 },
                    onConnectToggle: {
                        device.isConnected
                            ? bluetooth.disconnect(deviceID: device.id)
                            : bluetooth.connect(deviceID: device.id)
                    },
                    onRetryControl: { bluetooth.reconnectControlChannel(for: device.id) },
                    onRouteAudioHere: {
                        _ = systemAudio.routeOutput(
                            matchingDeviceName: device.name,
                            bluetoothAddress: device.id
                        )
                    },
                    onConnectHiddenDevice: { id in
                        bluetooth.selectedDeviceID = id
                        bluetooth.connect(deviceID: id)
                    }
                )

                if device.isConnected {
                    if device.capabilities.supportsNoiseControl {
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
                    }

                    QuickTogglesView(
                        device: device,
                        settings: settings,
                        systemAudio: systemAudio,
                        isCurrentAudioOutput: isCurrentOutput,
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
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: 10) {
                if updater.state.shouldShowBanner {
                    UpdateBannerView(updater: updater, style: .compact)
                }
                EmptyDevicesView(
                    message: bluetooth.statusMessage,
                    onOpenBluetoothSettings: openBluetoothSettings
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.badge.mic")
                    .foregroundStyle(.tint)
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
                Text("SonyBar")
                    .font(.system(size: 13, weight: .semibold))
                Text("v\(appVersion)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }

            Spacer()

            topBarActionButtons
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var topBarActionButtons: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 0) {
                HStack(spacing: 6) {
                    refreshIconButton(useLiquidGlass: true)
                    settingsIconButton(useLiquidGlass: true)
                }
            }
        } else {
            HStack(spacing: 4) {
                refreshIconButton(useLiquidGlass: false)
                settingsIconButton(useLiquidGlass: false)
            }
        }
        #else
        HStack(spacing: 4) {
            refreshIconButton(useLiquidGlass: false)
            settingsIconButton(useLiquidGlass: false)
        }
        #endif
    }

    @ViewBuilder
    private func refreshIconButton(useLiquidGlass: Bool) -> some View {
        let icon = Group {
            if bluetooth.isRefreshing {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 12, height: 12)
            } else {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .symbolEffect(.bounce, value: refreshBounceCount)
            }
        }
        .frame(width: 28, height: 28)
        .foregroundStyle(Color.primary)
        .contentShape(Circle())

        #if compiler(>=6.2)
        if useLiquidGlass, #available(macOS 26.0, *) {
            Button(action: triggerRefresh) {
                icon
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(TactilePressButtonStyle(pressedScale: 0.93))
            .focusEffectDisabled()
            .help("Refresh paired devices (⌘R)")
            .accessibilityLabel("Refresh paired devices")
        } else {
            legacyRefreshButton(icon: icon)
        }
        #else
        legacyRefreshButton(icon: icon)
        #endif
    }

    private func legacyRefreshButton<Content: View>(icon: Content) -> some View {
        Button(action: triggerRefresh) {
            icon
        }
        .buttonStyle(HoverIconButtonStyle(size: 28, cornerRadius: 8))
        .focusEffectDisabled()
        .help("Refresh paired devices (⌘R)")
        .accessibilityLabel("Refresh paired devices")
    }

    @ViewBuilder
    private func settingsIconButton(useLiquidGlass: Bool) -> some View {
        let icon = Image(systemName: navigation.showingSettings ? "chevron.left" : "gearshape")
            .font(.system(size: navigation.showingSettings ? 12.5 : 13, weight: navigation.showingSettings ? .semibold : .medium))
            .contentTransition(.symbolEffect(.replace))
            .overlay(alignment: .topTrailing) {
                if updater.hasAvailableUpdate && !navigation.showingSettings {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 5, height: 5)
                        .offset(x: 2, y: -1)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 28, height: 28)
            .foregroundStyle(Color.primary)
            .contentShape(Circle())

        #if compiler(>=6.2)
        if useLiquidGlass, #available(macOS 26.0, *) {
            Button(action: toggleSettings) {
                icon
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(TactilePressButtonStyle(pressedScale: 0.93))
            .focusEffectDisabled()
            .help(navigation.showingSettings ? "Back to Controls (⌘,)" : "Settings (⌘,)")
            .accessibilityLabel(navigation.showingSettings ? "Back to Controls" : "Settings")
        } else {
            legacySettingsButton(icon: icon)
        }
        #else
        legacySettingsButton(icon: icon)
        #endif
    }

    private func legacySettingsButton<Content: View>(icon: Content) -> some View {
        Button(action: toggleSettings) {
            icon
        }
        .buttonStyle(HoverIconButtonStyle(size: 28, cornerRadius: 8))
        .focusEffectDisabled()
        .help(navigation.showingSettings ? "Back to Controls (⌘,)" : "Settings (⌘,)")
        .accessibilityLabel(navigation.showingSettings ? "Back to Controls" : "Settings")
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 8) {
            Text(bluetooth.statusMessage)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            QuitFooterButton {
                NSApplication.shared.terminate(nil)
            }
            .help("Quit SonyBar (⌘Q)")
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    // MARK: - Keyboard Shortcuts

    private var keyboardShortcutHandlers: some View {
        Group {
            if !navigation.showingSettings,
               bluetooth.isBluetoothPoweredOn,
               let device = bluetooth.selectedDevice,
               device.isConnected,
               device.capabilities.supportsNoiseControl {
                Button("") { bluetooth.setNoiseControl(mode: .noiseCanceling, for: device.id) }
                    .keyboardShortcut("1", modifiers: [])
                Button("") { bluetooth.setNoiseControl(mode: .ambientSound, for: device.id) }
                    .keyboardShortcut("2", modifiers: [])
                Button("") { bluetooth.setNoiseControl(mode: .off, for: device.id) }
                    .keyboardShortcut("3", modifiers: [])
            }

            Button("") {
                if navigation.showingSettings {
                    navigation.showingSettings = false
                } else {
                    onDismissPopover()
                }
            }
            .keyboardShortcut(.escape, modifiers: [])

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
        SonyBarHaptics.tap()
        refreshBounceCount &+= 1
        bluetooth.refreshPairedDevices(announceNewlyConnected: false)
        bluetooth.pollAllConnectedDevices()
        systemAudio.refresh()
    }

    private func toggleSettings() {
        SonyBarHaptics.tap()
        if !navigation.showingSettings && updater.hasAvailableUpdate {
            navigation.selectedSettingsTab = .updates
        }
        if reduceMotion {
            navigation.showingSettings.toggle()
        } else {
            withAnimation(SonyBarTheme.liquidSpring) {
                navigation.showingSettings.toggle()
            }
        }
    }

    private func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Subviews

private struct QuitFooterButton: View {
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button("Quit", action: action)
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(isHovered ? Color.primary : Color.secondary)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

private struct BluetoothOffView: View {
    let onOpenBluetoothSettings: () -> Void

    var body: some View {
        SonyBarCard(prominence: .elevated, padding: 18) {
            VStack(spacing: 10) {
                Image(systemName: "bolt.horizontal.circle")
                    .font(.system(size: 32))
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text("Bluetooth is Turned Off")
                    .font(.system(size: 13, weight: .semibold))
                Text("Turn on Bluetooth in System Settings to detect and control your headphones.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Bluetooth Settings", action: onOpenBluetoothSettings)
                    .sonyBarGlassButton(prominent: true)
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
                    .sonyBarGlassButton(prominent: true)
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
        SonyBarCard(prominence: .elevated, padding: 18) {
            VStack(spacing: 10) {
                Image(systemName: "headphones")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("No Supported Headphones Found")
                    .font(.system(size: 13, weight: .semibold))
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Bluetooth Settings", action: onOpenBluetoothSettings)
                    .sonyBarGlassButton(prominent: true)
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity)
        }
    }
}
