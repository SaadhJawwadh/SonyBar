import SwiftUI
import AppKit
import UserNotifications

public enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general = "General"
    case voice = "Voice"
    case updates = "Updates"
    case system = "System"

    public var id: String { rawValue }
}

/// Inline 4-tab Settings panel rendered directly inside SonyBar's frosted rounded popover.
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
    @State private var thresholdSlider: Double = 20
    @State private var isDraggingThreshold = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let lastCheckFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private static let logTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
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
        VStack(alignment: .leading, spacing: 10) {
            PopoverSegmentedBar(
                items: SettingsTab.allCases,
                selection: activeTabBinding,
                title: { $0.rawValue }
            )

            ZStack(alignment: .top) {
                activeTabContent
                    .id(activeTabBinding.wrappedValue)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
            }
            .animation(reduceMotion ? nil : SonyBarTheme.liquidSpring, value: activeTabBinding.wrappedValue)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            announcements.refreshNotificationStatus()
            announcements.loadVoicesIfNeeded()
            launchAtLogin.refresh()
            thresholdSlider = Double(settings.lowBatteryThreshold)
        }
        .onChange(of: settings.lowBatteryThreshold) { _, newValue in
            if !isDraggingThreshold {
                thresholdSlider = Double(newValue)
            }
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    @ViewBuilder
    private var activeTabContent: some View {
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

    // MARK: - General Tab

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            SonyBarCard {
                VStack(alignment: .leading, spacing: 8) {
                    cardTitle("Menu Bar & Startup")

                    HStack {
                        Text("Menu Bar Icon")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("Menu Bar Icon", selection: $settings.menuBarVisibility) {
                            ForEach(MenuBarVisibility.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170, alignment: .trailing)
                    }
                    .help("Choose when SonyBar appears in the menu bar. Relaunch SonyBar anytime to reveal it.")

                    AlignedToggleRow("Only show connected devices", isOn: $settings.hideDisconnectedDevices)
                        .help("Hides disconnected paired headphones from the main header while another device is connected.")

                    HStack {
                        Text("Menu Bar Style")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("Menu Bar Style", selection: $settings.menuBarDisplayStyle) {
                            ForEach(MenuBarDisplayStyle.allCases) { style in
                                Text(style.rawValue).tag(style)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170, alignment: .trailing)
                    }

                    AlignedToggleRow(
                        "Launch SonyBar at login",
                        isOn: Binding(
                            get: { launchAtLogin.isEnabled },
                            set: { launchAtLogin.setEnabled($0) }
                        )
                    )

                    if launchAtLogin.requiresApproval {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.orange)
                                .accessibilityHidden(true)
                            Text("Approval required in Login Items.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            Button("Open Login Items") {
                                SonyBarHaptics.tap()
                                launchAtLogin.openLoginItemsSettings()
                            }
                            .sonyBarGlassButton()
                            .controlSize(.mini)
                        }
                    }

                    if let loginError = launchAtLogin.lastError, !loginError.isEmpty {
                        Text(loginError)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            SonyBarCard {
                VStack(alignment: .leading, spacing: 8) {
                    cardTitle("Behavior & Battery")

                    HStack {
                        Text("On Connect")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("On Connect", selection: $settings.onConnectModePreference) {
                            ForEach(OnConnectModePreference.allCases) { pref in
                                Text(pref.rawValue).tag(pref)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170, alignment: .trailing)
                    }
                    .help("Keeping headset setting sends read-only queries on connect so Sony Sound Connect preferences remain untouched.")

                    Divider()

                    AlignedToggleRow("Low-Battery Alert", isOn: $settings.lowBatteryAlertEnabled)

                    if settings.lowBatteryAlertEnabled {
                        let snappedThreshold = max(10, min(30, Int((thresholdSlider / 5.0).rounded()) * 5))
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("Alert Threshold")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(snappedThreshold)%")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .contentTransition(.numericText())
                                    .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: snappedThreshold)
                            }
                            Slider(value: $thresholdSlider, in: 10...30) { editing in
                                isDraggingThreshold = editing
                                if !editing {
                                    let snapped = max(10, min(30, Int((thresholdSlider / 5.0).rounded()) * 5))
                                    thresholdSlider = Double(snapped)
                                    settings.lowBatteryThreshold = snapped
                                }
                            }
                            .onChange(of: snappedThreshold) { _, newValue in
                                if isDraggingThreshold && settings.lowBatteryThreshold != newValue {
                                    SonyBarHaptics.selection()
                                    settings.lowBatteryThreshold = newValue
                                }
                            }
                        }

                        AlignedToggleRow("Speak low-battery warning", isOn: $settings.speakLowBatteryAlert)
                    }
                }
            }

            SonyBarCard {
                VStack(alignment: .leading, spacing: 8) {
                    cardTitle("Global Shortcuts")

                    AlignedToggleRow("Enable global hotkeys", isOn: $settings.globalHotkeysEnabled)

                    VStack(spacing: 5) {
                        ForEach(HotkeyAction.allCases) { action in
                            HStack(spacing: 7) {
                                Image(systemName: action.symbolName)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 14, alignment: .center)
                                    .accessibilityHidden(true)
                                Text(action.title)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(settings.globalHotkeysEnabled ? Color.primary : Color.secondary)
                                Spacer(minLength: 4)
                                KeyCapBadge(action.shortcutDisplay)
                            }
                            .opacity(settings.globalHotkeysEnabled ? 1.0 : 0.65)
                        }
                    }

                    if let hotkeyError = hotkeys.lastError, !hotkeyError.isEmpty {
                        Label(hotkeyError, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: - Voice Tab

    private var voiceTab: some View {
        SonyBarCard {
            VStack(alignment: .leading, spacing: 8) {
                cardTitle("Connection Announcements")

                AlignedToggleRow("Announce aloud when connected", isOn: $settings.speakOnConnect)
                AlignedToggleRow("Announce aloud when disconnected", isOn: $settings.speakOnDisconnect)
                AlignedToggleRow("Include battery level", isOn: $settings.includeBatteryInAnnouncement)
                AlignedToggleRow("Show notification banner", isOn: $settings.showBannerNotification)

                notificationPermissionRow

                Divider()
                    .padding(.vertical, 2)

                HStack {
                    Text("Voice")
                        .font(.system(size: 11.5))
                    Spacer()
                    Picker("Voice", selection: $settings.speechVoiceIdentifier) {
                        Text("System Default").tag("")
                        ForEach(announcements.availableVoices) { voice in
                            Text(voice.displayName).tag(voice.id)
                        }
                    }
                    .labelsHidden()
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
                            .contentTransition(.numericText())
                            .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: Int((settings.speechVolume * 100).rounded()))
                    }
                    Slider(value: $settings.speechVolume, in: 0.2...1.0)
                }

                Button {
                    SonyBarHaptics.tap()
                    announcements.testAnnouncement(for: bluetooth.selectedDevice)
                } label: {
                    Label("Test Connection Announcement", systemImage: "speaker.wave.2.fill")
                        .frame(maxWidth: .infinity)
                }
                .sonyBarGlassButton()
                .controlSize(.small)
                .padding(.top, 2)
            }
        }
        .onAppear {
            announcements.refreshNotificationStatus()
            announcements.loadVoicesIfNeeded()
        }
    }

    @ViewBuilder
    private var notificationPermissionRow: some View {
        HStack(spacing: 6) {
            switch announcements.notificationAuthStatus {
            case .authorized, .provisional, .ephemeral:
                StatusDot(color: .green, size: 6)
                Text("Notifications Authorized")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            case .denied:
                StatusDot(color: .orange, size: 6)
                Text("Notifications Blocked")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
                Spacer(minLength: 4)
                Button("Open Settings") {
                    SonyBarHaptics.tap()
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .sonyBarGlassButton()
                .controlSize(.mini)
            case .notDetermined:
                StatusDot(color: .secondary, size: 6)
                Text("Notification Permission Not Determined")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("Allow") {
                    SonyBarHaptics.tap()
                    announcements.requestNotificationAuthorization()
                }
                .sonyBarGlassButton()
                .controlSize(.mini)
            @unknown default:
                StatusDot(color: .secondary, size: 6)
                Text("Notification Status Unknown")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(.top, 2)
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
                    HStack {
                        cardTitle("Software Updates")
                        Spacer()
                        Text("v\(appVersion)")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                        Text("build \(appBuild)")
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }

                    AlignedToggleRow("Check for updates automatically", isOn: $settings.autoCheckForUpdates)
                    AlignedToggleRow("Include pre-release updates", isOn: $settings.includePrereleaseUpdates)

                    Divider()

                    HStack(spacing: 6) {
                        Text("Last Checked")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(lastCheckedDescription)
                            .font(.system(size: 11))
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
                        Button("GitHub Releases") {
                            SonyBarHaptics.tap()
                            updater.openReleasePage()
                        }
                        .sonyBarGlassButton()
                        .controlSize(.small)

                        Spacer(minLength: 4)

                        Button {
                            SonyBarHaptics.tap()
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
                        .sonyBarGlassButton(prominent: true)
                        .controlSize(.small)
                        .disabled(updater.state.isUpdateOperationInFlight)
                    }
                    .padding(.top, 2)
                }
            }

            if updater.state.shouldShowBanner {
                UpdateBannerView(updater: updater, style: .detailed)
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

    // MARK: - System Tab

    private var systemTab: some View {
        let connectedCount = bluetooth.devices.filter(\.isConnected).count
        let logContainerShape = RoundedRectangle(cornerRadius: SonyBarTheme.innerCornerRadius, style: .continuous)

        return VStack(alignment: .leading, spacing: 10) {
            SonyBarCard {
                VStack(alignment: .leading, spacing: 8) {
                    cardTitle("Live Status")

                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 8),
                            GridItem(.flexible(), spacing: 8)
                        ],
                        spacing: 8
                    ) {
                        statusTile(
                            label: "Bluetooth",
                            value: bluetooth.isBluetoothPoweredOn ? "Powered On" : "Turned Off",
                            dotColor: bluetooth.isBluetoothPoweredOn ? .green : .red
                        )
                        statusTile(
                            label: "Devices",
                            value: "\(connectedCount) / \(bluetooth.devices.count) connected",
                            dotColor: connectedCount > 0 ? .green : .secondary
                        )
                        statusTile(
                            label: "Protocol",
                            value: activeProtocolSummary,
                            dotColor: connectedCount > 0 ? .accentColor : .secondary
                        )
                        statusTile(
                            label: "Hotkeys",
                            value: hotkeys.isActive ? "Active" : "Off",
                            dotColor: hotkeys.isActive ? .green : .secondary
                        )
                    }
                }
            }

            SonyBarCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 4) {
                        cardTitle("Diagnostics Log")
                        Text("(\(diagnostics.entries.count))")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                            .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: diagnostics.entries.count)
                    }

                    if diagnostics.entries.isEmpty {
                        Text("No diagnostic events recorded yet.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 80, alignment: .center)
                    } else {
                        ScrollView(.vertical, showsIndicators: true) {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(diagnostics.entries.reversed())) { entry in
                                    diagnosticRow(entry)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 152)
                        .background(Color.primary.opacity(0.05), in: logContainerShape)
                        .overlay {
                            logContainerShape
                                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
                                .allowsHitTesting(false)
                        }
                    }

                    HStack(spacing: 8) {
                        Button("Clear") {
                            SonyBarHaptics.tap()
                            diagnostics.clear()
                        }
                        .sonyBarGlassButton()
                        .controlSize(.small)
                        .disabled(diagnostics.entries.isEmpty)

                        Spacer(minLength: 4)

                        Button {
                            SonyBarHaptics.tap()
                            copyDiagnosticsReport()
                        } label: {
                            Label(
                                didCopyReport ? "Copied!" : "Copy Report",
                                systemImage: didCopyReport ? "checkmark" : "doc.on.doc"
                            )
                            .contentTransition(.symbolEffect(.replace))
                        }
                        .sonyBarGlassButton(prominent: true)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private func statusTile(label: String, value: String, dotColor: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: SonyBarTheme.innerCornerRadius, style: .continuous)

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                StatusDot(color: dotColor, size: 5.5)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55), in: shape)
        .overlay {
            shape
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                .allowsHitTesting(false)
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
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .monospacedDigit()

            Text(entry.category.rawValue)
                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(tint)
                .padding(.horizontal, 4)
                .padding(.vertical, 0.5)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))

            Text(entry.message)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(entry.level == .info ? Color.primary : tint)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cardTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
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
