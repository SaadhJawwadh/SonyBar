import SwiftUI
import AppKit

struct VisibleEarbudPills: Equatable, Sendable {
    let showLeft: Bool
    let showRight: Bool
    let showCase: Bool
    let showSyncingFallback: Bool
}

public struct DeviceHeaderView: View {
    private let devices: [SonyDevice]
    private let selectedDevice: SonyDevice
    private let isCurrentAudioOutput: Bool
    private let hiddenDisconnectedDevices: [SonyDevice]
    private let onSelect: (String) -> Void
    private let onConnectToggle: () -> Void
    private let onRetryControl: () -> Void
    private let onRouteAudioHere: () -> Void
    private let onConnectHiddenDevice: ((String) -> Void)?

    @Namespace private var switcherNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func resolveEarbudPills(
        battery: BatteryState,
        isPixelBuds: Bool,
        leftBudActive: Bool?,
        rightBudActive: Bool?
    ) -> VisibleEarbudPills {
        let showCase = (battery.caseLevel != nil)
        let showLeft: Bool
        let showRight: Bool
        let showSyncingFallback: Bool

        if isPixelBuds,
           let leftActive = leftBudActive,
           let rightActive = rightBudActive,
           (leftActive || rightActive) {
            showLeft = leftActive
            showRight = rightActive
            showSyncingFallback = false
        } else {
            showLeft = (battery.leftLevel != nil)
            showRight = (battery.rightLevel != nil)
            showSyncingFallback = (!showLeft && !showRight && !showCase)
        }

        return VisibleEarbudPills(
            showLeft: showLeft,
            showRight: showRight,
            showCase: showCase,
            showSyncingFallback: showSyncingFallback
        )
    }

    public init(
        devices: [SonyDevice],
        selectedDevice: SonyDevice,
        isCurrentAudioOutput: Bool,
        hiddenDisconnectedDevices: [SonyDevice] = [],
        onSelect: @escaping (String) -> Void,
        onConnectToggle: @escaping () -> Void,
        onRetryControl: @escaping () -> Void,
        onRouteAudioHere: @escaping () -> Void,
        onConnectHiddenDevice: ((String) -> Void)? = nil
    ) {
        self.devices = devices
        self.selectedDevice = selectedDevice
        self.isCurrentAudioOutput = isCurrentAudioOutput
        self.hiddenDisconnectedDevices = hiddenDisconnectedDevices
        self.onSelect = onSelect
        self.onConnectToggle = onConnectToggle
        self.onRetryControl = onRetryControl
        self.onRouteAudioHere = onRouteAudioHere
        self.onConnectHiddenDevice = onConnectHiddenDevice
    }

    public var body: some View {
        SonyBarCard(prominence: .elevated) {
            VStack(alignment: .leading, spacing: 10) {
                if devices.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        deviceSwitcherRow
                    }
                    .frame(height: 28)
                }

                heroRow

                if selectedDevice.isConnected && effectiveChannelState != .ready {
                    controlLinkRow
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }

                if selectedDevice.isConnected && !isCurrentAudioOutput {
                    routeAudioRow
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }

                if selectedDevice.isConnected {
                    BatteryStatusRow(
                        battery: selectedDevice.battery,
                        formFactor: selectedDevice.formFactor,
                        isPixelBuds: selectedDevice.isPixelBuds,
                        leftBudActive: selectedDevice.leftBudActive,
                        rightBudActive: selectedDevice.rightBudActive,
                        batterySource: selectedDevice.batterySource
                    )

                    if let bottomNote = telemetryLine {
                        HStack(spacing: 6) {
                            Text(bottomNote)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if selectedDevice.batterySource == .iokit && !selectedDevice.battery.isEmpty {
                                Text("macOS")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.tertiary)
                                    .help("Battery level read from macOS system report")
                            }
                        }
                    } else if selectedDevice.batterySource == .iokit && !selectedDevice.battery.isEmpty {
                        HStack {
                            Spacer()
                            Text("macOS")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .help("Battery level read from macOS system report")
                        }
                    }
                }
            }
            .animation(reduceMotion ? nil : SonyBarTheme.liquidSpring, value: effectiveChannelState)
            .animation(reduceMotion ? nil : SonyBarTheme.liquidSpring, value: isCurrentAudioOutput)
        }
    }

    @ViewBuilder
    private var deviceSwitcherRow: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 0) {
                switcherPillsHStack(useLiquidGlass: true)
            }
        } else {
            switcherPillsHStack(useLiquidGlass: false)
        }
        #else
        switcherPillsHStack(useLiquidGlass: false)
        #endif
    }

    private func switcherPillsHStack(useLiquidGlass: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(devices) { item in
                DeviceSwitcherPill(
                    device: item,
                    isSelected: item.id == selectedDevice.id,
                    useLiquidGlass: useLiquidGlass,
                    namespace: switcherNamespace,
                    action: {
                        if item.id != selectedDevice.id {
                            SonyBarHaptics.selection()
                        }
                        if reduceMotion {
                            onSelect(item.id)
                        } else {
                            withAnimation(SonyBarTheme.liquidSpring) {
                                onSelect(item.id)
                            }
                        }
                    }
                )
            }
        }
    }

    // MARK: - Hero Row

    private var heroRow: some View {
        HStack(spacing: 10) {
            heroIconBadge

            VStack(alignment: .leading, spacing: 3) {
                Text(selectedDevice.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)

                HStack(spacing: 5) {
                    StatusDot(color: statusDotColor, size: 7, isPulsing: isStatusPulsing)
                    Text(statusSubtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(statusTextColor)
                        .lineLimit(1)
                }
                .help(protocolTooltip)
            }

            Spacer(minLength: 4)

            if !hiddenDisconnectedDevices.isEmpty, let onConnectHiddenDevice {
                Menu {
                    ForEach(hiddenDisconnectedDevices) { item in
                        Button {
                            SonyBarHaptics.tap()
                            onConnectHiddenDevice(item.id)
                        } label: {
                            Label("Connect \(item.name)", systemImage: item.formFactor.sfSymbolName)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Other paired devices")
                .accessibilityLabel("Other paired devices")
            }

            Button(selectedDevice.isConnected ? "Disconnect" : "Connect") {
                SonyBarHaptics.tap()
                onConnectToggle()
            }
            .sonyBarGlassButton()
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private var heroIconBadge: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let symbol = Image(systemName: selectedDevice.formFactor.sfSymbolName)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(selectedDevice.isConnected ? Color.accentColor : Color.secondary)
            .symbolEffect(.bounce, value: selectedDevice.isConnected)
            .accessibilityHidden(true)

        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            symbol
                .frame(width: 42, height: 42)
                .glassEffect(
                    selectedDevice.isConnected
                        ? .regular.tint(Color.accentColor.opacity(0.28))
                        : .regular,
                    in: shape
                )
        } else {
            ZStack {
                shape
                    .fill(selectedDevice.isConnected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.12))
                    .frame(width: 42, height: 42)
                symbol
            }
        }
        #else
        ZStack {
            shape
                .fill(selectedDevice.isConnected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.12))
                .frame(width: 42, height: 42)
            symbol
        }
        #endif
    }

    // MARK: - Control Link & Routing Rows

    private var controlLinkRow: some View {
        let isFailed: Bool = {
            if case .failed = effectiveChannelState { return true }
            return false
        }()

        return HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(controlLinkMessage)
                .font(.system(size: 10.5))
                .foregroundStyle(isFailed ? Color.orange : Color.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Retry Link") {
                SonyBarHaptics.tap()
                onRetryControl()
            }
            .sonyBarGlassButton()
            .controlSize(.mini)
        }
    }

    private var routeAudioRow: some View {
        let shape = RoundedRectangle(cornerRadius: SonyBarTheme.innerCornerRadius, style: .continuous)

        return HStack(spacing: 6) {
            Image(systemName: "speaker.wave.2")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Not current Mac output")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("Route Here") {
                SonyBarHaptics.tap()
                onRouteAudioHere()
            }
            .sonyBarGlassButton()
            .controlSize(.mini)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45), in: shape)
        .overlay {
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.22), Color.primary.opacity(0.06)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.6
                )
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Sets \(selectedDevice.name) as the macOS audio output device")
    }

    // MARK: - Derived State

    private var effectiveChannelState: ControlChannelState {
        guard selectedDevice.isConnected else { return .disconnected }
        switch selectedDevice.controlChannelState {
        case .ready:
            return .ready
        case .connecting, .retrying, .failed:
            return selectedDevice.controlChannelState
        case .disconnected:
            return selectedDevice.isControlChannelReady ? .ready : .disconnected
        }
    }

    private var isStatusPulsing: Bool {
        guard selectedDevice.isConnected else { return false }
        switch effectiveChannelState {
        case .connecting, .retrying, .disconnected:
            return true
        case .ready, .failed:
            return false
        }
    }

    private var statusDotColor: Color {
        guard selectedDevice.isConnected else { return .orange }
        switch effectiveChannelState {
        case .ready:
            return .green
        case .failed:
            return .orange
        case .connecting, .retrying, .disconnected:
            return .yellow
        }
    }

    private var statusTextColor: Color {
        if case .failed = effectiveChannelState, selectedDevice.isConnected {
            return .orange
        }
        return .secondary
    }

    private var statusSubtitle: String {
        guard selectedDevice.isConnected else { return "Disconnected" }
        switch effectiveChannelState {
        case .ready:
            return "Ready • \(selectedDevice.protocolVersion.rawValue)"
        case .connecting:
            return "Syncing…"
        case .retrying(let attempt):
            return "Retrying (\(attempt))…"
        case .failed:
            return "Control link failed"
        case .disconnected:
            return "Opening \(selectedDevice.protocolVersion.rawValue)…"
        }
    }

    private var protocolTooltip: String {
        if let fw = selectedDevice.firmwareVersion, !fw.isEmpty {
            return "\(selectedDevice.protocolVersion.rawValue) • Firmware \(fw)"
        }
        return selectedDevice.protocolVersion.rawValue
    }

    private var controlLinkMessage: String {
        switch effectiveChannelState {
        case .failed(let reason):
            let detail = selectedDevice.lastControlError ?? reason
            return detail.isEmpty ? "Unable to open control channel." : detail
        case .connecting:
            return selectedDevice.isPixelBuds ? "Fast Pair link syncing…" : "Control channel syncing…"
        case .retrying(let attempt):
            return "Retrying control link (attempt \(attempt))…"
        case .disconnected, .ready:
            return selectedDevice.isPixelBuds ? "Fast Pair link syncing…" : "Control channel syncing…"
        }
    }

    private var telemetryLine: String? {
        guard selectedDevice.isPixelBuds else { return nil }
        var parts: [String] = []
        if let left = selectedDevice.leftBudActive, let right = selectedDevice.rightBudActive {
            switch (left, right) {
            case (true, true): parts.append("Both buds active")
            case (true, false): parts.append("Left bud active")
            case (false, true): parts.append("Right bud active")
            case (false, false): parts.append("Buds in case")
            }
        }
        if let mins = selectedDevice.remainingBatteryMinutes, mins > 0 {
            let hrs = mins / 60
            let rem = mins % 60
            parts.append(hrs > 0 ? "~\(hrs)h \(rem)m left" : "~\(rem)m left")
        }
        if let fw = selectedDevice.firmwareVersion, !fw.isEmpty {
            parts.append("FW \(fw)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }
}

// MARK: - Subviews

private struct DeviceSwitcherPill: View {
    let device: SonyDevice
    let isSelected: Bool
    let useLiquidGlass: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isPulsing: Bool {
        guard device.isConnected else { return false }
        switch device.controlChannelState {
        case .connecting, .retrying:
            return true
        case .disconnected:
            return !device.isControlChannelReady
        case .ready, .failed:
            return false
        }
    }

    private var dotColor: Color {
        guard device.isConnected else { return .secondary.opacity(0.4) }
        if case .failed = device.controlChannelState { return .orange }
        return device.isControlChannelReady || device.controlChannelState == .ready ? .green : .yellow
    }

    var body: some View {
        let pillLabel = HStack(spacing: 5) {
            StatusDot(color: dotColor, size: 6, isPulsing: isPulsing)
            Text(device.name)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .contentShape(Capsule())

        Button(action: action) {
            styledPill(pillLabel)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(device.name)
        .accessibilityValue(device.isConnected ? "connected" : "disconnected")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private func styledPill<Label: View>(_ pillLabel: Label) -> some View {
        #if compiler(>=6.2)
        if useLiquidGlass, #available(macOS 26.0, *) {
            pillLabel
                .glassEffect(
                    isSelected
                        ? .regular.tint(Color.accentColor.opacity(0.25)).interactive()
                        : .clear.interactive(),
                    in: Capsule()
                )
                .glassEffectID(device.id, in: namespace)
        } else {
            pillLabel.background { legacyBackground }
        }
        #else
        pillLabel.background { legacyBackground }
        #endif
    }

    private var legacyBackground: some View {
        if isSelected {
            return AnyView(
                Capsule()
                    .fill(isHovered ? Color.accentColor.opacity(0.24) : Color.accentColor.opacity(0.18))
                    .matchedGeometryEffect(id: "activeDevicePill", in: namespace)
            )
        }
        return AnyView(
            Capsule()
                .fill(isHovered ? Color.secondary.opacity(0.18) : Color.secondary.opacity(0.12))
        )
    }
}

private struct BatteryStatusRow: View {
    let battery: BatteryState
    let formFactor: SonyDeviceFormFactor
    let isPixelBuds: Bool
    let leftBudActive: Bool?
    let rightBudActive: Bool?
    let batterySource: BatterySource

    private var isEarbudsLayout: Bool {
        formFactor == .earbuds &&
            (battery.leftLevel != nil || battery.rightLevel != nil || battery.singleLevel == nil)
    }

    var body: some View {
        HStack(spacing: 8) {
            if isEarbudsLayout {
                let pills = DeviceHeaderView.resolveEarbudPills(
                    battery: battery,
                    isPixelBuds: isPixelBuds,
                    leftBudActive: leftBudActive,
                    rightBudActive: rightBudActive
                )

                if pills.showLeft {
                    BatteryPill(
                        label: "L",
                        level: battery.leftLevel,
                        charging: battery.leftCharging,
                        emptyText: "—",
                        isActive: isPixelBuds ? leftBudActive : nil,
                        fullWidth: true
                    )
                }
                if pills.showRight {
                    BatteryPill(
                        label: "R",
                        level: battery.rightLevel,
                        charging: battery.rightCharging,
                        emptyText: "—",
                        isActive: isPixelBuds ? rightBudActive : nil,
                        fullWidth: true
                    )
                }
                if pills.showCase {
                    BatteryPill(
                        label: "Case",
                        level: battery.caseLevel,
                        charging: battery.caseCharging,
                        emptyText: "—",
                        isActive: nil,
                        fullWidth: true
                    )
                }
                if pills.showSyncingFallback {
                    BatteryPill(
                        label: "Battery",
                        level: nil,
                        charging: false,
                        emptyText: "Syncing…",
                        isActive: nil,
                        fullWidth: true
                    )
                }
            } else {
                BatteryPill(
                    label: "Battery",
                    level: battery.singleLevel,
                    charging: battery.singleCharging,
                    emptyText: "Syncing…",
                    isActive: nil,
                    fullWidth: true
                )
            }
        }
        .help(batterySource == .iokit && !battery.isEmpty ? "Battery reported via macOS" : "")
    }
}

private struct BatteryPill: View {
    let label: String
    let level: Int?
    let charging: Bool
    var emptyText: String = "—"
    var isActive: Bool? = nil
    var fullWidth: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clampedLevel: Int? {
        guard let level else { return nil }
        return min(max(level, 0), 100)
    }

    private var tintColor: Color {
        BatteryVisuals.tintColor(level: clampedLevel)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SonyBarTheme.innerCornerRadius, style: .continuous)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if let isActive {
                    Circle()
                        .fill(isActive ? Color.green : Color.secondary.opacity(0.35))
                        .frame(width: 4.5, height: 4.5)
                        .accessibilityHidden(true)
                }

                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 3)

                if let clampedLevel {
                    if charging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.yellow)
                            .accessibilityHidden(true)
                    }
                    Text("\(clampedLevel)%")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tintColor)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: clampedLevel)
                } else {
                    Text(emptyText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            GeometryReader { geometry in
                let width = geometry.size.width
                let fillWidth: CGFloat = {
                    guard let value = clampedLevel, value > 0, width > 0 else { return 0 }
                    return min(width, max(3, width * CGFloat(value) / 100.0))
                }()

                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                    if fillWidth > 0 {
                        Capsule(style: .continuous)
                            .fill(tintColor)
                            .frame(width: fillWidth)
                    }
                }
            }
            .frame(height: 2.5)
            .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: clampedLevel)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 9)
        .padding(.top, 6)
        .padding(.bottom, 5)
        .frame(maxWidth: fullWidth ? .infinity : nil)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45), in: shape)
        .overlay {
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.22), Color.primary.opacity(0.06)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.6
                )
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        var parts: [String] = []
        if let clampedLevel {
            parts.append("\(clampedLevel) percent")
        } else {
            parts.append(emptyText == "—" ? "unavailable" : emptyText)
        }
        if charging { parts.append("charging") }
        if let isActive { parts.append(isActive ? "active" : "inactive") }
        return parts.joined(separator: ", ")
    }
}
