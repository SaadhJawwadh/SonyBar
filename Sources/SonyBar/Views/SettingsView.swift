import SwiftUI
import AppKit
import UserNotifications

public enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general = "General"
    case announcements = "Announcements"
    case updates = "Updates"
    case diagnostics = "Diagnostics"

    public var id: String { rawValue }
}

/// Native macOS Settings window with system `TabView` tabs and grouped `Form` sections.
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

    public init(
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

    private var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    public var body: some View {
        TabView(selection: activeTabBinding) {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }
                .tag(SettingsTab.general)

            announcementsTab
                .tabItem {
                    Label("Announcements", systemImage: "megaphone")
                }
                .tag(SettingsTab.announcements)

            updatesTab
                .tabItem {
                    Label("Updates", systemImage: "arrow.down.circle")
                }
                .tag(SettingsTab.updates)

            diagnosticsTab
                .tabItem {
                    Label("Diagnostics", systemImage: "stethoscope")
                }
                .tag(SettingsTab.diagnostics)
        }
        .frame(
            width: SonyBarTheme.settingsWindowWidth,
            height: SonyBarTheme.settingsWindowHeight
        )
        .background(SettingsWindowAccessor())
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
        Form {
            Section("Menu Bar & Startup") {
                Toggle("Only show menu bar icon when connected", isOn: $settings.hideIconWhenDisconnected)

                Picker("Display Style", selection: $settings.menuBarDisplayStyle) {
                    ForEach(MenuBarDisplayStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }

                Toggle(
                    "Launch SonyBar at login",
                    isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { launchAtLogin.setEnabled($0) }
                    )
                )

                if launchAtLogin.requiresApproval {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                        Text("Approval required in Login Items.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items…") {
                            launchAtLogin.openLoginItemsSettings()
                        }
                        .controlSize(.small)
                    }
                }

                if let loginError = launchAtLogin.lastError, !loginError.isEmpty {
                    Text(loginError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section("Behavior & Battery") {
                Picker("On Connect Mode", selection: $settings.onConnectModePreference) {
                    ForEach(OnConnectModePreference.allCases) { pref in
                        Text(pref.rawValue).tag(pref)
                    }
                }

                Text("Keeping headset setting sends read-only queries on connect so Sony Sound Connect preferences remain untouched.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Low-battery alert", isOn: $settings.lowBatteryAlertEnabled)

                LabeledContent("Alert Threshold") {
                    HStack(spacing: 8) {
                        Slider(
                            value: Binding(
                                get: { Double(settings.lowBatteryThreshold) },
                                set: { settings.lowBatteryThreshold = Int($0.rounded()) }
                            ),
                            in: 10...30,
                            step: 5
                        )
                        .frame(width: 150)

                        Text("\(settings.lowBatteryThreshold)%")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                }
                .disabled(!settings.lowBatteryAlertEnabled)

                Toggle("Speak low-battery warning", isOn: $settings.speakLowBatteryAlert)
                    .disabled(!settings.lowBatteryAlertEnabled)
            }

            Section("Global Shortcuts") {
                Toggle("Enable global shortcuts", isOn: $settings.globalHotkeysEnabled)

                ForEach(HotkeyAction.allCases) { action in
                    HStack(spacing: 8) {
                        Image(systemName: action.symbolName)
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text(action.title)
                            .foregroundStyle(settings.globalHotkeysEnabled ? Color.primary : Color.secondary)
                        Spacer()
                        KeyCapBadge(action.shortcutDisplay)
                    }
                    .opacity(settings.globalHotkeysEnabled ? 1.0 : 0.6)
                }

                if let hotkeyError = hotkeys.lastError, !hotkeyError.isEmpty {
                    Label(hotkeyError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Announcements Tab

    private var announcementsTab: some View {
        Form {
            Section("Triggers") {
                Toggle("Announce aloud when connected", isOn: $settings.speakOnConnect)
                Toggle("Announce aloud when disconnected", isOn: $settings.speakOnDisconnect)
                Toggle("Include battery level in announcement", isOn: $settings.includeBatteryInAnnouncement)
                Toggle("Show macOS notification banner", isOn: $settings.showBannerNotification)

                notificationPermissionRow
            }

            Section("Voice") {
                Picker("Voice", selection: $settings.speechVoiceIdentifier) {
                    Text("System Default").tag("")
                    ForEach(voices) { voice in
                        Text(voice.displayName).tag(voice.id)
                    }
                }

                LabeledContent("Speech Rate") {
                    HStack(spacing: 8) {
                        Slider(value: $settings.speechRate, in: 0.35...0.65)
                            .frame(width: 170)
                        Text(speechRateLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }

                LabeledContent("Speech Volume") {
                    HStack(spacing: 8) {
                        Slider(value: $settings.speechVolume, in: 0.2...1.0)
                            .frame(width: 170)
                        Text("\(Int((settings.speechVolume * 100).rounded()))%")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }

                HStack {
                    Spacer()
                    Button {
                        announcements.testAnnouncement(for: bluetooth.selectedDevice)
                    } label: {
                        Label("Test Announcement", systemImage: "speaker.wave.2.fill")
                    }
                    .controlSize(.regular)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            announcements.refreshNotificationStatus()
        }
    }

    @ViewBuilder
    private var notificationPermissionRow: some View {
        LabeledContent("System Permission") {
            switch announcements.notificationAuthStatus {
            case .authorized, .provisional, .ephemeral:
                HStack(spacing: 6) {
                    StatusDot(color: .green, size: 6.5)
                    Text("Authorized")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            case .denied:
                HStack(spacing: 8) {
                    StatusDot(color: .orange, size: 6.5)
                    Text("Blocked")
                        .font(.callout)
                        .foregroundStyle(.orange)
                    Button("Open Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
            case .notDetermined:
                HStack(spacing: 6) {
                    StatusDot(color: .secondary, size: 6.5)
                    Text("Not Determined")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            @unknown default:
                HStack(spacing: 6) {
                    StatusDot(color: .secondary, size: 6.5)
                    Text("Unknown")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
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
        Form {
            Section("SonyBar") {
                LabeledContent("Version") {
                    Text("\(appVersion) (build \(appBuild))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Toggle("Check for updates automatically", isOn: $settings.autoCheckForUpdates)
                Toggle("Include pre-release updates", isOn: $settings.includePrereleaseUpdates)

                LabeledContent("Last Checked") {
                    Text(lastCheckedDescription)
                        .foregroundStyle(.secondary)
                }

                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        updateStatusIndicator
                        Text(updateStatusSummary)
                            .foregroundStyle(updateStatusColor)
                            .multilineTextAlignment(.trailing)
                    }
                }

                HStack(spacing: 8) {
                    Button("View Releases on GitHub…") {
                        updater.openReleasePage()
                    }
                    Spacer()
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
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(updater.state.isUpdateOperationInFlight)
                }
            }

            if updater.state.shouldShowBanner {
                Section("Available Update") {
                    UpdateBannerView(updater: updater, style: .detailed)
                }
            }
        }
        .formStyle(.grouped)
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
            StatusDot(color: .green, size: 6.5)
        case .available:
            StatusDot(color: .accentColor, size: 6.5, isPulsing: true)
        case .error:
            StatusDot(color: .orange, size: 6.5)
        case .idle:
            StatusDot(color: .secondary, size: 6.5)
        }
    }

    private var updateStatusSummary: String {
        switch updater.state {
        case .idle:
            return "Ready to check GitHub Releases"
        case .checking:
            return "Checking…"
        case .upToDate:
            return "Up to date"
        case .available(let release):
            return "v\(release.version.description) available"
        case .downloading(let release, let progress, _, _):
            return "Downloading v\(release.version.description) (\(Int((min(1.0, max(0.0, progress)) * 100).rounded()))%)"
        case .verifying(let release):
            return "Verifying v\(release.version.description)…"
        case .installing(let release):
            return "Installing v\(release.version.description)…"
        case .readyToOpenInstaller(let release, _):
            return "Installer ready for v\(release.version.description)"
        case .error(let message, _):
            return message
        }
    }

    private var updateStatusColor: Color {
        switch updater.state {
        case .error: return .orange
        case .available: return .accentColor
        case .upToDate, .readyToOpenInstaller: return .green
        case .idle, .checking, .downloading, .verifying, .installing: return .secondary
        }
    }

    // MARK: - Diagnostics Tab

    private var diagnosticsTab: some View {
        let connectedCount = bluetooth.devices.filter(\.isConnected).count

        return Form {
            Section("Live Status") {
                LabeledContent("Bluetooth") {
                    HStack(spacing: 6) {
                        StatusDot(color: bluetooth.isBluetoothPoweredOn ? .green : .red, size: 6.5)
                        Text(bluetooth.isBluetoothPoweredOn ? "Powered On" : "Turned Off")
                    }
                }
                LabeledContent("Connected Devices") {
                    Text("\(connectedCount) of \(bluetooth.devices.count) paired")
                        .monospacedDigit()
                }
                LabeledContent("Active Protocol") {
                    Text(activeProtocolSummary)
                }
                LabeledContent("Global Hotkeys") {
                    Text(hotkeys.isActive ? "Active" : "Off")
                        .foregroundStyle(hotkeys.isActive ? Color.green : Color.secondary)
                }
            }

            Section("Event Log (\(diagnostics.entries.count))") {
                if diagnostics.entries.isEmpty {
                    Text("No diagnostic events recorded yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 88, alignment: .center)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(alignment: .leading, spacing: 5) {
                            ForEach(Array(diagnostics.entries.reversed())) { entry in
                                diagnosticRow(entry)
                            }
                        }
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 150)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                    )
                }

                HStack(spacing: 8) {
                    Button {
                        copyDiagnosticsReport()
                    } label: {
                        Label(
                            didCopyReport ? "Copied!" : "Copy Report",
                            systemImage: didCopyReport ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Clear") {
                        diagnostics.clear()
                    }
                    .disabled(diagnostics.entries.isEmpty)

                    Spacer()

                    Button("GitHub Releases…") {
                        updater.openReleasePage()
                    }
                }
            }
        }
        .formStyle(.grouped)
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

    private func diagnosticRow(_ entry: DiagnosticEntry) -> some View {
        let tint: Color = {
            switch entry.level {
            case .info: return .secondary
            case .warning: return .orange
            case .error: return .red
            }
        }()

        return HStack(alignment: .top, spacing: 6) {
            Text(Self.logTimeFormatter.string(from: entry.timestamp))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)
                .monospacedDigit()

            Text(entry.category.rawValue)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(tint)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))

            Text(entry.message)
                .font(.system(size: 10.5, design: .monospaced))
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
