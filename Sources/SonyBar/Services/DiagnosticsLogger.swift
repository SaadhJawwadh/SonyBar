import Foundation
import Combine

public enum DiagnosticCategory: String, CaseIterable, Sendable {
    case bluetooth = "BT"
    case protocolLayer = "PROTO"
    case audio = "AUDIO"
    case updater = "OTA"
    case hotkey = "KEY"
    case system = "SYS"
}

public enum DiagnosticLevel: String, Sendable {
    case info, warning, error
}

public struct DiagnosticEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let category: DiagnosticCategory
    public let level: DiagnosticLevel
    public let message: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        category: DiagnosticCategory,
        level: DiagnosticLevel = .info,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.level = level
        self.message = message
    }
}

@MainActor
public final class DiagnosticsLogger: ObservableObject {
    @Published public private(set) var entries: [DiagnosticEntry] = []

    private let maxEntries: Int

    public init(maxEntries: Int = 200) {
        self.maxEntries = max(1, maxEntries)
    }

    public func log(_ message: String, category: DiagnosticCategory, level: DiagnosticLevel = .info) {
        let entry = DiagnosticEntry(category: category, level: level, message: message)
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    public func clear() {
        entries.removeAll()
    }

    public func exportReport(appVersion: String, devices: [SonyDevice], bluetoothPoweredOn: Bool) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var lines: [String] = []
        lines.append("SonyBar Diagnostics Report")
        lines.append("Generated: \(formatter.string(from: Date()))")
        lines.append("App Version: \(appVersion)")
        lines.append("OS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("Bluetooth Powered On: \(bluetoothPoweredOn)")
        lines.append("")
        lines.append("Devices (\(devices.count)):")
        if devices.isEmpty {
            lines.append("  None")
        } else {
            for device in devices {
                let batteryText = device.battery.compactLabel ?? "unknown"
                let firmwareText = device.firmwareVersion ?? "unknown"
                let errorText = device.lastControlError.map { " error=\($0)" } ?? ""
                lines.append(
                    "  - \(device.name) [family=\(device.modelFamily.rawValue) proto=\(device.protocolVersion.rawValue) "
                    + "connected=\(device.isConnected) control=\(device.controlChannelState) "
                    + "battery=\(batteryText) source=\(device.batterySource.rawValue) "
                    + "fw=\(firmwareText)\(errorText)]"
                )
            }
        }
        lines.append("")
        lines.append("Log Entries (\(entries.count)):")
        if entries.isEmpty {
            lines.append("  None")
        } else {
            for entry in entries {
                let ts = formatter.string(from: entry.timestamp)
                lines.append("  [\(ts)] [\(entry.level.rawValue.uppercased())] [\(entry.category.rawValue)] \(entry.message)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
