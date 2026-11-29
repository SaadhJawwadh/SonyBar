import SwiftUI

public struct DeviceHeaderView: View {
    let devices: [SonyDevice]
    let selectedDevice: SonyDevice
    let onSelect: (String) -> Void
    let onConnectToggle: () -> Void
    let onRetryControl: () -> Void

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if devices.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(devices) { item in
                            Button { onSelect(item.id) } label: {
                                HStack(spacing: 5) {
                                    Circle().fill(item.isConnected ? Color.green : Color.secondary.opacity(0.4)).frame(width: 6, height: 6)
                                    Text(item.name).font(.system(size: 11, weight: item.id == selectedDevice.id ? .semibold : .regular)).lineLimit(1)
                                }
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(item.id == selectedDevice.id ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12), in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(height: 26)
            }

            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(selectedDevice.isConnected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.12)).frame(width: 42, height: 42)
                    Image(systemName: selectedDevice.formFactor.sfSymbolName).font(.system(size: 19, weight: .medium)).foregroundStyle(selectedDevice.isConnected ? Color.accentColor : Color.secondary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(selectedDevice.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(statusDotColor).frame(width: 7, height: 7)
                        Text(statusSubtitle).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Button(selectedDevice.isConnected ? "Disconnect" : "Connect", action: onConnectToggle).buttonStyle(.bordered).controlSize(.small)
            }

            if selectedDevice.isConnected && !selectedDevice.isControlChannelReady {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10.5)).foregroundStyle(.orange)
                    Text(selectedDevice.isPixelBuds ? "Fast Pair link syncing…" : "Control channel syncing…").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Retry Link", action: onRetryControl).buttonStyle(.bordered).controlSize(.mini)
                }
            }

            if selectedDevice.isConnected {
                BatteryStatusRow(battery: selectedDevice.battery, formFactor: selectedDevice.formFactor, isPixelBuds: selectedDevice.isPixelBuds)
                if selectedDevice.isPixelBuds, let telemetry = pixelTelemetryLine {
                    Text(telemetry).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(12).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }

    private var pixelTelemetryLine: String? {
        var parts: [String] = []
        if let l = selectedDevice.leftBudActive, let r = selectedDevice.rightBudActive {
            switch (l, r) {
            case (true, true): parts.append("Both buds active")
            case (true, false): parts.append("Left bud active")
            case (false, true): parts.append("Right bud active")
            case (false, false): parts.append("Buds in case")
            }
        }
        if let mins = selectedDevice.remainingBatteryMinutes, mins > 0 {
            let hrs = mins / 60, rem = mins % 60
            parts.append(hrs > 0 ? "~\(hrs)h \(rem)m left" : "~\(rem)m left")
        }
        if let fw = selectedDevice.firmwareVersion, !fw.isEmpty { parts.append("FW \(fw)") }
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }

    private var statusDotColor: Color { !selectedDevice.isConnected ? .orange : (selectedDevice.isControlChannelReady ? .green : .yellow) }
    private var statusSubtitle: String {
        if !selectedDevice.isConnected { return "Disconnected" }
        return selectedDevice.isControlChannelReady ? "Connected • \(selectedDevice.protocolVersion.rawValue) Ready" : "Connected • Opening \(selectedDevice.protocolVersion.rawValue)"
    }
}

private struct BatteryStatusRow: View {
    let battery: BatteryState; let formFactor: SonyDeviceFormFactor; let isPixelBuds: Bool
    var body: some View {
        HStack(spacing: 8) {
            if formFactor == .earbuds && (battery.leftLevel != nil || battery.rightLevel != nil || battery.singleLevel == nil) {
                BatteryPill(label: "L", level: battery.leftLevel, charging: battery.leftCharging, emptyText: "—")
                BatteryPill(label: "R", level: battery.rightLevel, charging: battery.rightCharging, emptyText: "—")
                BatteryPill(label: "Case", level: battery.caseLevel, charging: battery.caseCharging, emptyText: isPixelBuds ? "Closed" : "—")
            } else {
                BatteryPill(label: "Battery", level: battery.singleLevel, charging: battery.singleCharging, emptyText: "Syncing…", fullWidth: true)
            }
        }
    }
}

private struct BatteryPill: View {
    let label: String; let level: Int?; let charging: Bool; var emptyText: String = "—"; var fullWidth: Bool = false
    private var tintColor: Color { guard let level else { return .secondary }; return level <= 20 ? .red : (level <= 40 ? .orange : .green) }
    var body: some View {
        HStack(spacing: 5) {
            Text(label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if let level {
                if charging { Image(systemName: "bolt.fill").font(.system(size: 9)).foregroundStyle(.yellow) }
                Text("\(level)%").font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(tintColor)
            } else {
                Text(emptyText).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 6).frame(maxWidth: fullWidth ? .infinity : nil)
        .background(.background.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
    }
}
