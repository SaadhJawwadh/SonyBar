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
        VStack(alignment: .leading, spacing: 8) {
            if devices.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(devices) { item in
                            DeviceSwitcherPill(
                                device: item,
                                isSelected: item.id == selectedDevice.id,
                                action: { onSelect(item.id) }
                            )
                        }
                    }
                    .padding(.vertical, 1)
                }
                .frame(height: 28)
            }

            SonyBarCard(padding: 12, cornerRadius: SonyBarTheme.cardCornerRadius) {
                VStack(alignment: .leading, spacing: 10) {
                    heroRow

                    if selectedDevice.isConnected && effectiveChannelState != .ready {
                        controlChannelBanner
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }

                    if selectedDevice.isConnected && !isCurrentAudioOutput {
                        Button(action: onRouteAudioHere) {
                            HStack(spacing: 6) {
                                Image(systemName: "speaker.wave.2.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                Text("Route Audio Here")
                                    .font(.system(size: 11.5, weight: .medium))
                                Spacer()
                                Image(systemName: "arrow.turn.down.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(HoverTileButtonStyle(isSelected: false, cornerRadius: 8))
                        .accessibilityHint("Sets \(selectedDevice.name) as the macOS audio output device")
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }

                    if selectedDevice.isConnected {
                        batterySection
                    }
                }
                .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: effectiveChannelState)
                .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: isCurrentAudioOutput)
            }
        }
    }

    // MARK: - Sections

    private var heroRow: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                let iconShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                iconShape
                    .fill(selectedDevice.isConnected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                iconShape
                    .strokeBorder(
                        selectedDevice.isConnected ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.08),
                        lineWidth: 0.75
                    )
                Image(systemName: selectedDevice.formFactor.sfSymbolName)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(selectedDevice.isConnected ? Color.accentColor : Color.secondary)
            }
            .frame(width: 42, height: 42)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(selectedDevice.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)

                HStack(spacing: 4) {
                    metadataBadge(selectedDevice.protocolVersion.rawValue)
                    if let fw = selectedDevice.firmwareVersion, !fw.isEmpty {
                        metadataBadge("FW \(fw)")
                    }
                }

                statusLine
            }

            Spacer(minLength: 6)

            Button(selectedDevice.isConnected ? "Disconnect" : "Connect", action: onConnectToggle)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private var statusLine: some View {
        HStack(spacing: 5) {
            if !selectedDevice.isConnected {
                StatusDot(color: .orange, size: 6.5)
                Text("Disconnected")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                switch effectiveChannelState {
                case .ready:
                    StatusDot(color: .green, size: 6.5)
                    Text("Connected • Ready")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                case .connecting:
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 11, height: 11)
                    Text("Connecting control link…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                case .retrying(let attempt):
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 11, height: 11)
                    Text("Retrying link (\(attempt))…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                case .failed:
                    StatusDot(color: .red, size: 6.5)
                    Text("Control link unavailable")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.red)
                        .lineLimit(1)
                case .disconnected:
                    StatusDot(color: .yellow, size: 6.5, isPulsing: true)
                    Text(selectedDevice.isPixelBuds ? "Syncing Fast Pair…" : "Syncing control link…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private var controlChannelBanner: some View {
        let isFailed: Bool = {
            if case .failed = effectiveChannelState { return true }
            return false
        }()
        let tint: Color = isFailed ? .red : .orange
        let bannerShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        HStack(alignment: .center, spacing: 6) {
            switch effectiveChannelState {
            case .connecting, .retrying:
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 12, height: 12)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red)
            case .disconnected, .ready:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
            }

            Text(bannerMessage)
                .font(.system(size: 10.5))
                .foregroundStyle(isFailed ? Color.primary : Color.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            Button("Retry Link", action: onRetryControl)
                .buttonStyle(.bordered)
                .controlSize(.mini)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.09), in: bannerShape)
        .overlay {
            bannerShape
                .strokeBorder(tint.opacity(0.22), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }

    private var batterySection: some View {
        VStack(alignment: .leading, spacing: 5) {
            BatteryStatusRow(
                battery: selectedDevice.battery,
                formFactor: selectedDevice.formFactor,
                isPixelBuds: selectedDevice.isPixelBuds,
                leftBudActive: selectedDevice.leftBudActive,
                rightBudActive: selectedDevice.rightBudActive
            )

            let telemetry = selectedDevice.isPixelBuds ? pixelTelemetryLine : nil
            let showIOKitHint = selectedDevice.batterySource == .iokit && !selectedDevice.battery.isEmpty

            if telemetry != nil || showIOKitHint {
                HStack(spacing: 6) {
                    if let telemetry {
                        Text(telemetry)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if showIOKitHint {
                        Text("via macOS")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func metadataBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Color.primary.opacity(0.06), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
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

    private var bannerMessage: String {
        switch effectiveChannelState {
        case .failed(let reason):
            let detail = selectedDevice.lastControlError ?? reason
            return detail.isEmpty ? "Unable to open control channel." : detail
        case .connecting:
            return selectedDevice.isPixelBuds ? "Opening Fast Pair channel…" : "Opening Sony control channel…"
        case .retrying(let attempt):
            return "Retrying control channel (attempt \(attempt))…"
        case .disconnected, .ready:
            return selectedDevice.isPixelBuds ? "Fast Pair link syncing…" : "Control channel syncing…"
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
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }
}

// MARK: - Subviews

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
        guard device.isConnected else { return .secondary.opacity(0.45) }
        if case .failed = device.controlChannelState { return .red }
        return device.isControlChannelReady || device.controlChannelState == .ready ? .green : .yellow
    }

    private var fillColor: Color {
        if isSelected {
            return isHovered ? Color.accentColor.opacity(0.24) : Color.accentColor.opacity(0.18)
        }
        return isHovered ? Color.primary.opacity(0.11) : Color.primary.opacity(0.06)
    }

    private var borderColor: Color {
        if isSelected {
            return Color.accentColor.opacity(0.40)
        }
        return Color.primary.opacity(isHovered ? 0.14 : 0.08)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                StatusDot(color: dotColor, size: 5.5, isPulsing: isPulsing)

                Text(device.name)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .lineLimit(1)

                if device.isConnected, let batteryLabel = device.battery.compactLabel {
                    Text(batteryLabel)
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(
                            isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06),
                            in: Capsule()
                        )
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(fillColor, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(borderColor, lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(device.name)
        .accessibilityValue(accessibilitySummary)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var accessibilitySummary: String {
        var parts = [device.isConnected ? "connected" : "disconnected"]
        if device.isConnected, let batteryLabel = device.battery.compactLabel {
            parts.append("battery \(batteryLabel)")
        }
        return parts.joined(separator: ", ")
    }
}

private struct BatteryStatusRow: View {
    let battery: BatteryState
    let formFactor: SonyDeviceFormFactor
    let isPixelBuds: Bool
    let leftBudActive: Bool?
    let rightBudActive: Bool?

    var body: some View {
        HStack(spacing: 6) {
            if formFactor == .earbuds && (battery.leftLevel != nil || battery.rightLevel != nil || battery.singleLevel == nil) {
                BatteryMeterView(
                    label: "L",
                    level: battery.leftLevel,
                    charging: battery.leftCharging,
                    emptyText: "—",
                    isActive: isPixelBuds ? leftBudActive : nil,
                    compact: true
                )
                BatteryMeterView(
                    label: "R",
                    level: battery.rightLevel,
                    charging: battery.rightCharging,
                    emptyText: "—",
                    isActive: isPixelBuds ? rightBudActive : nil,
                    compact: true
                )
                BatteryMeterView(
                    label: "Case",
                    level: battery.caseLevel,
                    charging: battery.caseCharging,
                    emptyText: isPixelBuds ? "Closed" : "—",
                    compact: true
                )
            } else {
                BatteryMeterView(
                    label: "Battery",
                    level: battery.singleLevel,
                    charging: battery.singleCharging,
                    emptyText: "Syncing…",
                    compact: false
                )
            }
        }
    }
}
