import SwiftUI
import AppKit
import UserNotifications

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case voice = "Voice"
    case updates = "Updates"
    case system = "System"

    var id: String { rawValue }
}

public struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var announcements: AnnouncementService
    @ObservedObject var launchAtLogin: LaunchAtLoginService
    @ObservedObject var updater: UpdateService
    @ObservedObject var diagnostics: DiagnosticsLogger
    @ObservedObject var bluetooth: BluetoothManager
    @ObservedObject var hotkeys: HotkeyService

    @State private var internalTab: SettingsTab
    private let externalTab: Binding<SettingsTab>?
    @State private var didCopyReport = false
    @State private var copyResetTask: Task<Void, Never>?

    private let voices = AnnouncementService.availableEnglishVoices()

    private static let lastCheckFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private static let logTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    public init(
        settings: AppSettings,
        announcements: AnnouncementService,
        launchAtLogin: LaunchAtLoginService,
        updater: UpdateService,
        diagnostics: DiagnosticsLogger,
        bluetooth: BluetoothManager,
        hotkeys: HotkeyService
    ) {
        self.settings = settings
        self.announcements = announcements
        self.launchAtLogin = launchAtLogin
        self.updater = updater
        self.diagnostics = diagnostics
        self.bluetooth = bluetooth
        self.hotkeys = hotkeys
        self.externalTab = nil
        _internalTab = State(initialValue: .general)
    }

    init(
        settings: AppSettings,
        announcements: AnnouncementService,
        launchAtLogin: LaunchAtLoginService,
        updater: UpdateService,
        diagnostics: DiagnosticsLogger,
        bluetooth: BluetoothManager,
        hotkeys: HotkeyService,
        selectedTab: Binding<SettingsTab>
    ) {
        self.settings = settings
        self.announcements = announcements
        self.launchAtLogin = launchAtLogin
        self.updater = updater
        self.diagnostics = diagnostics
        self.bluetooth = bluetooth
        self.hotkeys = hotkeys
        self.externalTab = selectedTab
        _internalTab = State(initialValue: selectedTab.wrappedValue)
    }

    private var activeTabBinding: Binding<SettingsTab> {
        externalTab ?? $internalTab
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? updater.currentVersion.description
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Settings Section", selection: activeTabBinding) {
                ForEach(SettingsTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)

            Group {
                switch activeTabBinding.wrappedValue {
                case .general:
                    generalTab
                case .voice:
                    voiceTab
                case .updates:
                    updatesTab
                case .system:
                    systemTab
                }
            }
        }
        .padding(12)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            announcements.refreshNotificationStatus()
            launchAtLogin.refresh()
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    // MARK: - General Tab

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            SonyBarCard {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Menu Bar")

                    Toggle("Only show menu bar icon when connected", isOn: $settings.hideIconWhenDisconnected)

                    HStack(spacing: 8) {
                        Text("Display Style")
                            .font(.system(size: 11.5))
                        Spacer(minLength: 4)
                        Picker("Display Style", selection: $settings.menuBarDisplayStyle) {
                            ForEach(MenuBarDisplayStyle.allCases) { style in
                                Text(style.rawValue).tag(style)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 148)
                    }

                    Toggle(
                        "Launch SonyBar at login",
                        isOn: Binding(
                            get: { launchAtLogin.isEnabled },
                            set: { launchAtLogin.setEnabled($0) }
                        )
                    )

                    if launchAtLogin.requiresApproval {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                            Text("Approval required in Login Items")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            Spacer(minLength: 4)
                            Button("Open Login Items") {
                                launchAtLogin.openLoginItemsSettings()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        .padding(7)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.orange.opacity(0.10))
                        )
                    }

                    if let loginError = launchAtLogin.lastError, !loginError.isEmpty {
                        Text(loginError)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 11.5))
            }

            SonyBarCard {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Behavior")

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("On Connect Mode")
                                .font(.system(size: 11.5))
                            Spacer(minLength: 4)
                            Picker("On Connect Mode", selection: $settings.onConnectModePreference) {
                                ForEach(OnConnectModePreference.allCases) { pref in
                                    Text(pref.rawValue).tag(pref)
                                }
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: 158)
                        }
                        Text("Default keeps mobile app settings untouched.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }

                    Divider().padding(.vertical, 1)

                    Toggle("Low-battery alert", isOn: $settings.lowBatteryAlertEnabled)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Alert Threshold")
                                .font(.system(size: 11.5))
                            Spacer()
                            Text("\(settings.lowBatteryThreshold)%")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(settings.lowBatteryThreshold) },
                                set: { settings.lowBatteryThreshold = Int($0.rounded()) }
                            ),
                            in: 10...30,
                            step: 5
                        )
                    }
                    .disabled(!settings.lowBatteryAlertEnabled)
                    .opacity(settings.lowBatteryAlertEnabled ? 1.0 : 0.5)

                    Toggle("Speak low-battery warning", isOn: $settings.speakLowBatteryAlert)
                        .disabled(!settings.lowBatteryAlertEnabled)
                        .opacity(settings.lowBatteryAlertEnabled ? 1.0 : 0.5)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 11.5))
            }

            SonyBarCard {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Global Shortcuts")

                    Toggle("Enable global shortcuts", isOn: $settings.globalHotkeysEnabled)

                    VStack(spacing: 5) {
                        ForEach(HotkeyAction.allCases) { action in
                            HStack(spacing: 7) {
                                Image(systemName: action.symbolName)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 14)
                                Text(action.title)
                                    .font(.system(size: 11))
                                    .foregroundStyle(settings.globalHotkeysEnabled ? Color.primary : Color.secondary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                KeyCapBadge(action.shortcutDisplay)
                            }
                        }
                    }
                    .opacity(settings.globalHotkeysEnabled ? 1.0 : 0.65)

                    if let hotkeyError = hotkeys.lastError, !hotkeyError.isEmpty {
                        HStack(alignment: .top, spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.orange)
                                .padding(.top, 1)
                            Text(hotkeyError)
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 11.5))
            }
        }
    }

    // MARK: - Voice Tab

    private var voiceTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            SonyBarCard {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Announcements")

                    Toggle("Announce aloud when connected", isOn: $settings.speakOnConnect)
                    Toggle("Announce aloud when disconnected", isOn: $settings.speakOnDisconnect)
                    Toggle("Include battery level in announcement", isOn: $settings.includeBatteryInAnnouncement)
                    Toggle("Show macOS notification banner", isOn: $settings.showBannerNotification)

                    Divider().padding(.vertical, 1)

                    notificationPermissionRow
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 11.5))
            }

            SonyBarCard {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Speech Voice")

                    HStack(spacing: 8) {
                        Text("Voice")
                            .font(.system(size: 11.5))
                        Spacer(minLength: 4)
                        Picker("Voice", selection: $settings.speechVoiceIdentifier) {
                            Text("System Default").tag("")
                            ForEach(voices) { voice in
                                Text(voice.displayName).tag(voice.id)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 175)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Speech Rate")
                                .font(.system(size: 11.5))
                            Spacer()
                            Text(speechRateLabel)
                                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.speechRate, in: 0.35...0.65)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Speech Volume")
                                .font(.system(size: 11.5))
                            Spacer()
                            Text("\(Int((settings.speechVolume * 100).rounded()))%")
                                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.speechVolume, in: 0.2...1.0)
                    }

                    Button {
                        announcements.testAnnouncement(for: bluetooth.selectedDevice)
                    } label: {
                        Label("Test Announcement", systemImage: "speaker.wave.2.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .onAppear {
            announcements.refreshNotificationStatus()
        }
    }

    @ViewBuilder
    private var notificationPermissionRow: some View {
        HStack(spacing: 6) {
            switch announcements.notificationAuthStatus {
            case .authorized, .provisional, .ephemeral:
                StatusDot(color: .green, size: 6)
                Text("Banner Notifications Authorized")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            case .denied:
                StatusDot(color: .orange, size: 6)
                Text("Notifications Blocked")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
                Spacer(minLength: 4)
                Button("Open Notification Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            case .notDetermined:
                StatusDot(color: .secondary, size: 6)
                Text("Notification Permission Not Determined")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            @unknown default:
                StatusDot(color: .secondary, size: 6)
                Text("Notification Status Unknown")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
    }

    private var speechRateLabel: String {
        if settings.speechRate < 0.45 { return "Slow" }
        if settings.speechRate > 0.55 { return "Fast" }
        return "Normal"
    }

    // MARK: - Updates Tab

    private var updatesTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            SonyBarCard {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Software Updates") {
                        Text("v\(appVersion)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }

                    Toggle("Check for updates automatically", isOn: $settings.autoCheckForUpdates)
                    Toggle("Include pre-release updates", isOn: $settings.includePrereleaseUpdates)

                    Divider().padding(.vertical, 1)

                    HStack {
                        Text("Last Checked")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(lastCheckedDescription)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 6) {
                        updateStatusIndicator
                        Text(updateStatusSummary)
                            .font(.system(size: 11))
                            .foregroundStyle(updateStatusColor)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 8) {
                        Button {
                            updater.checkForUpdates(userInitiated: true)
                        } label: {
                            HStack(spacing: 5) {
                                if case .checking = updater.state {
                                    ProgressView()
                                        .controlSize(.mini)
                                }
                                Text("Check for Updates")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(updater.state.isUpdateOperationInFlight)

                        Button("View Releases on GitHub") {
                            updater.openReleasePage()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 11.5))
            }

            if updater.state.shouldShowBanner {
                UpdateBannerView(updater: updater)
            }
        }
    }

    private var lastCheckedDescription: String {
        guard let date = settings.lastUpdateCheckDate else { return "Never" }
        return Self.lastCheckFormatter.string(from: date)
    }

    @ViewBuilder
    private var updateStatusIndicator: some View {
        switch updater.state {
        case .checking, .downloading, .verifying, .installing:
            ProgressView()
                .controlSize(.mini)
        case .upToDate, .readyToOpenInstaller:
            StatusDot(color: .green, size: 6)
        case .available:
            StatusDot(color: .accentColor, size: 6, isPulsing: true)
        case .error:
            StatusDot(color: .orange, size: 6)
        case .idle:
            StatusDot(color: .secondary, size: 6)
        }
    }

    private var updateStatusSummary: String {
        switch updater.state {
        case .idle:
            return "Ready to check GitHub Releases."
        case .checking:
            return "Checking GitHub Releases…"
        case .upToDate:
            return "SonyBar v\(appVersion) is up to date."
        case .available(let release):
            return "SonyBar v\(release.version.description) is available."
        case .downloading(let release, let progress, _, _):
            return "Downloading v\(release.version.description) (\(Int((min(1.0, max(0.0, progress)) * 100).rounded()))%)…"
        case .verifying(let release):
            return "Verifying v\(release.version.description)…"
        case .installing(let release):
            return "Installing v\(release.version.description)…"
        case .readyToOpenInstaller(let release, _):
            return "Installer for v\(release.version.description) is ready."
        case .error(let message, _):
            return message
        }
    }

    private var updateStatusColor: Color {
        switch updater.state {
        case .error:
            return .orange
        case .available:
            return .accentColor
        case .upToDate, .readyToOpenInstaller:
            return .green
        case .idle, .checking, .downloading, .verifying, .installing:
            return .secondary
        }
    }

    // MARK: - System Tab

    private var systemTab: some View {
        let connectedCount = bluetooth.devices.filter(\.isConnected).count
        let protocolSummary = activeProtocolSummary

        return VStack(alignment: .leading, spacing: 10) {
            SonyBarCard {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Live Status")

                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                        alignment: .leading,
                        spacing: 7
                    ) {
                        statusMetric(
                            title: "Bluetooth",
                            value: bluetooth.isBluetoothPoweredOn ? "Powered On" : "Off",
                            dotColor: bluetooth.isBluetoothPoweredOn ? .green : .red
                        )
                        statusMetric(
                            title: "Connected",
                            value: "\(connectedCount) / \(bluetooth.devices.count)",
                            dotColor: connectedCount > 0 ? .green : .secondary
                        )
                        statusMetric(
                            title: "Protocol",
                            value: protocolSummary,
                            dotColor: connectedCount > 0 ? .accentColor : .secondary
                        )
                        statusMetric(
                            title: "Global Hotkeys",
                            value: hotkeys.isActive ? "Active" : "Off",
                            dotColor: hotkeys.isActive ? .green : .secondary
                        )
                    }
                }
            }

            SonyBarCard {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Diagnostics Log") {
                        Text("\(diagnostics.entries.count)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }

                    if diagnostics.entries.isEmpty {
                        Text("No diagnostic events recorded yet.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 72, alignment: .center)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.primary.opacity(0.04))
                            )
                    } else {
                        ScrollView(.vertical, showsIndicators: true) {
                            LazyVStack(alignment: .leading, spacing: 5) {
                                ForEach(Array(diagnostics.entries.reversed())) { entry in
                                    diagnosticRow(entry)
                                }
                            }
                            .padding(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 145)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.045))
                        )
                    }

                    HStack(spacing: 6) {
                        Button {
                            copyDiagnosticsReport()
                        } label: {
                            Label(
                                didCopyReport ? "Copied!" : "Copy Report",
                                systemImage: didCopyReport ? "checkmark" : "doc.on.doc"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("Clear") {
                            diagnostics.clear()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(diagnostics.entries.isEmpty)

                        Spacer(minLength: 2)

                        Button("GitHub") {
                            updater.openReleasePage()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private var activeProtocolSummary: String {
        if let active = bluetooth.selectedDevice, active.isConnected {
            return active.protocolVersion.rawValue
        }
        let connected = bluetooth.devices.filter(\.isConnected)
        if connected.isEmpty {
            return "Idle"
        }
        let unique = Array(Set(connected.map { $0.protocolVersion.rawValue })).sorted()
        return unique.joined(separator: ", ")
    }

    private func statusMetric(title: String, value: String, dotColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 2.5) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            HStack(spacing: 5) {
                StatusDot(color: dotColor, size: 5.5)
                Text(value)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }

    private func diagnosticRow(_ entry: DiagnosticEntry) -> some View {
        let tint: Color = {
            switch entry.level {
            case .info: return .secondary
            case .warning: return .orange
            case .error: return .red
            }
        }()

        return HStack(alignment: .top, spacing: 5) {
            Text(Self.logTimeFormatter.string(from: entry.timestamp))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .monospacedDigit()

            Text(entry.category.rawValue)
                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(tint)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))

            Text(entry.message)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(entry.level == .info ? Color.primary : tint)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func copyDiagnosticsReport() {
        let report = diagnostics.exportReport(
            appVersion: appVersion,
            devices: bluetooth.devices,
            bluetoothPoweredOn: bluetooth.isBluetoothPoweredOn
        )
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(report, forType: .string)

        didCopyReport = true
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            didCopyReport = false
        }
    }
}
