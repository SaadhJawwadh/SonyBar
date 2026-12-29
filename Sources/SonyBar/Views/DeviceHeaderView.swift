import SwiftUI

public struct DeviceHeaderView: View {
    private let devices: [SonyDevice]
    private let selectedDevice: SonyDevice
    private let isCurrentAudioOutput: Bool
    private let onSelect: (String) -> Void
    private let onConnectToggle: () -> Void
    private let onRetryControl: () -> Void
    private let onRouteAudioHere: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        devices: [SonyDevice],
        selectedDevice: SonyDevice,
        isCurrentAudioOutput: Bool,
        onSelect: @escaping (String) -> Void,
        onConnectToggle: @escaping () -> Void,
        onRetryControl: @escaping () -> Void,
        onRouteAudioHere: @escaping () -> Void
    ) {
        self.devices = devices
        self.selectedDevice = selectedDevice
        self.isCurrentAudioOutput = isCurrentAudioOutput
        self.onSelect = onSelect
        self.onConnectToggle = onConnectToggle
        self.onRetryControl = onRetryControl
        self.onRouteAudioHere = onRouteAudioHere
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if devices.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(devices) { item in
                            DeviceSwitcherPill(
                                device: item,
                                isSelected: item.id == selectedDevice.id,
                                action: { onSelect(item.id) }
                            )
                        }
                    }
                    .padding(.horizontal, SonyBarTheme.horizontalPadding)
                }
            }

            heroRow
                .padding(.horizontal, SonyBarTheme.horizontalPadding)

            if selectedDevice.isConnected && effectiveChannelState != .ready {
                controlLinkRow
                    .padding(.horizontal, SonyBarTheme.horizontalPadding)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }

            if selectedDevice.isConnected {
                batteryStrip
                    .padding(.horizontal, SonyBarTheme.horizontalPadding)
            }

            if selectedDevice.isConnected && !isCurrentAudioOutput {
                ControlCenterMenuRow(
                    "Set as Audio Output",
                    systemImage: "speaker.wave.2.fill",
                    trailingSystemImage: "chevron.right",
                    leadingTint: .accentColor,
                    action: onRouteAudioHere
                )
                .padding(.horizontal, 6)
                .accessibilityHint("Sets \(selectedDevice.name) as the macOS audio output device")
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: effectiveChannelState)
        .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: isCurrentAudioOutput)
    }

    // MARK: - Hero Row

    private var heroRow: some View {
        HStack(alignment: .center, spacing: 10) {
            ControlCenterCircleIcon(
                systemName: selectedDevice.formFactor.sfSymbolName,
                isActive: selectedDevice.isConnected,
                size: 34
            )

            VStack(alignment: .leading, spacing: 1.5) {
                Text(selectedDevice.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)

                statusLine
            }

            Spacer(minLength: 6)

            if selectedDevice.isConnected {
                DisconnectPillButton(action: onConnectToggle)
            } else {
                Button("Connect", action: onConnectToggle)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    private var statusLine: some View {
        HStack(spacing: 5) {
            if !selectedDevice.isConnected {
                Text("Not Connected")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                switch effectiveChannelState {
                case .ready:
                    Text(readySubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                case .connecting:
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 10, height: 10)
                    Text("Syncing…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                case .retrying(let attempt):
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 10, height: 10)
                    Text("Retrying (\(attempt))…")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                case .failed:
                    StatusDot(color: .orange, size: 6)
                    Text("Control link unavailable")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                case .disconnected:
                    StatusDot(color: .yellow, size: 6, isPulsing: true)
                    Text(selectedDevice.isPixelBuds ? "Syncing Fast Pair…" : "Syncing…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .help(protocolTooltip)
    }

    private var readySubtitle: String {
        if let fw = selectedDevice.firmwareVersion, !fw.isEmpty {
            return "Connected · FW \(fw)"
        }
        return "Connected"
    }

    private var protocolTooltip: String {
        if let fw = selectedDevice.firmwareVersion, !fw.isEmpty {
            return "\(selectedDevice.protocolVersion.rawValue) · Firmware \(fw)"
        }
        return selectedDevice.protocolVersion.rawValue
    }

    // MARK: - Control Link Warning Row

    private var controlLinkRow: some View {
        let isFailed: Bool = {
            if case .failed = effectiveChannelState { return true }
            return false
        }()

        return HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(isFailed ? Color.orange : Color.secondary)
                .accessibilityHidden(true)

            Text(controlLinkMessage)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            Button("Retry", action: onRetryControl)
                .buttonStyle(.bordered)
                .controlSize(.mini)
        }
    }

    // MARK: - Borderless Battery Strip

    private var batteryStrip: some View {
        let showIOKitHint = selectedDevice.batterySource == .iokit && !selectedDevice.battery.isEmpty
        let telemetry = selectedDevice.isPixelBuds ? pixelTelemetryLine : nil

        return VStack(alignment: .leading, spacing: 5) {
            if isEarbudsLayout {
                HStack(spacing: 0) {
                    earbudColumn(
                        label: "L",
                        level: selectedDevice.battery.leftLevel,
                        charging: selectedDevice.battery.leftCharging,
                        emptyText: "—",
                        isActive: selectedDevice.isPixelBuds ? selectedDevice.leftBudActive : nil
                    )
                    .padding(.trailing, 10)

                    verticalHairline

                    earbudColumn(
                        label: "R",
                        level: selectedDevice.battery.rightLevel,
                        charging: selectedDevice.battery.rightCharging,
                        emptyText: "—",
                        isActive: selectedDevice.isPixelBuds ? selectedDevice.rightBudActive : nil
                    )
                    .padding(.horizontal, 10)

                    verticalHairline

                    earbudColumn(
                        label: "Case",
                        level: selectedDevice.battery.caseLevel,
                        charging: selectedDevice.battery.caseCharging,
                        emptyText: selectedDevice.isPixelBuds ? "Closed" : "—",
                        isActive: nil
                    )
                    .padding(.leading, 10)
                }
                .help(showIOKitHint ? "Battery reported via macOS" : "")
            } else {
                singleBatteryRow
                    .help(showIOKitHint ? "Battery reported via macOS" : "")
            }

            if telemetry != nil || showIOKitHint {
                HStack(spacing: 6) {
                    if let telemetry {
                        Text(telemetry)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if showIOKitHint {
                        Text("macOS")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .help("Battery level read from macOS system report")
                    }
                }
            }
        }
        .padding(.top, 2)
    }

    private var singleBatteryRow: some View {
        let level = selectedDevice.battery.singleLevel
        let charging = selectedDevice.battery.singleCharging
        let tint = BatteryVisuals.tintColor(level: level)

        return HStack(spacing: 8) {
            Image(systemName: BatteryVisuals.symbolName(level: level, charging: charging))
                .font(.system(size: 13))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(level != nil ? tint : Color.secondary)
                .frame(width: 20, alignment: .leading)
                .accessibilityHidden(true)

            SlimBatteryBar(level: level)

            if let level {
                Text("\(min(max(level, 0), 100))%")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .frame(minWidth: 34, alignment: .trailing)
            } else {
                Text("Syncing…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(minHeight: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery")
        .accessibilityValue(batteryAccessibilityValue(level: level, charging: charging, emptyText: "syncing", isActive: nil))
    }

    private func earbudColumn(
        label: String,
        level: Int?,
        charging: Bool,
        emptyText: String,
        isActive: Bool?
    ) -> some View {
        let tint = BatteryVisuals.tintColor(level: level)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 3) {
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

                Spacer(minLength: 2)

                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.yellow)
                        .accessibilityHidden(true)
                }

                if let level {
                    Text("\(min(max(level, 0), 100))%")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tint)
                        .lineLimit(1)
                } else {
                    Text(emptyText)
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            SlimBatteryBar(level: level)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(batteryAccessibilityValue(level: level, charging: charging, emptyText: emptyText, isActive: isActive))
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1, height: 24)
            .accessibilityHidden(true)
    }

    // MARK: - Helpers

    private var isEarbudsLayout: Bool {
        selectedDevice.formFactor == .earbuds &&
            (selectedDevice.battery.leftLevel != nil ||
                selectedDevice.battery.rightLevel != nil ||
                selectedDevice.battery.singleLevel == nil)
    }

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

    private var controlLinkMessage: String {
        switch effectiveChannelState {
        case .failed(let reason):
            let detail = selectedDevice.lastControlError ?? reason
            return detail.isEmpty ? "Unable to open control channel." : detail
        case .connecting:
            return selectedDevice.isPixelBuds ? "Opening Fast Pair channel…" : "Opening control channel…"
        case .retrying(let attempt):
            return "Retrying control link (attempt \(attempt))…"
        case .disconnected, .ready:
            return selectedDevice.isPixelBuds ? "Waiting for Fast Pair link…" : "Waiting for control link…"
        }
    }

    private var pixelTelemetryLine: String? {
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
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func batteryAccessibilityValue(
        level: Int?,
        charging: Bool,
        emptyText: String,
        isActive: Bool?
    ) -> String {
        var parts: [String] = []
        if let level {
            parts.append("\(min(max(level, 0), 100)) percent")
        } else {
            parts.append(emptyText == "—" ? "unavailable" : emptyText)
        }
        if charging { parts.append("charging") }
        if let isActive { parts.append(isActive ? "active" : "inactive") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Subviews

private struct DisconnectPillButton: View {
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button("Disconnect", action: action)
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(isHovered ? Color.primary : Color.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(
                Capsule(style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.11) : Color.primary.opacity(0.06))
            )
            .contentShape(Capsule())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

private struct DeviceSwitcherPill: View {
    let device: SonyDevice
    let isSelected: Bool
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

    private var fillColor: Color {
        if isSelected {
            return isHovered ? Color.accentColor.opacity(0.20) : Color.accentColor.opacity(0.15)
        }
        return isHovered ? Color.primary.opacity(0.09) : Color.primary.opacity(0.045)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                StatusDot(color: dotColor, size: 5.5, isPulsing: isPulsing)

                Text(device.name)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(fillColor, in: Capsule(style: .continuous))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(device.name)
        .accessibilityValue(device.isConnected ? "connected" : "disconnected")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
