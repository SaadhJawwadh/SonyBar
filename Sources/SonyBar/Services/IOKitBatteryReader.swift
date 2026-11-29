import Foundation
import IOKit

/// Fallback battery reader using macOS IORegistry (`IOKit`).
public enum IOKitBatteryReader {
    public struct Snapshot {
        public var single: Int?, left: Int?, right: Int?, cradle: Int?
    }

    public static func readBattery(matchingAddress address: String, deviceName: String) -> Snapshot? {
        let normalizedTarget = normalizeMAC(address)
        let lowerName = deviceName.lowercased()
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOService"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer { IOObjectRelease(service); service = IOIteratorNext(iterator) }
            let single = intProperty(service, key: "BatteryPercent") ?? intProperty(service, key: "BatteryPercentSingle")
            let left = intProperty(service, key: "BatteryPercentLeft")
            let right = intProperty(service, key: "BatteryPercentRight")
            let cradle = intProperty(service, key: "BatteryPercentCase")
            guard single != nil || left != nil || right != nil || cradle != nil else { continue }

            let entryAddress = stringProperty(service, key: "DeviceAddress") ?? stringProperty(service, key: "SerialNumber") ?? ""
            let entryName = (stringProperty(service, key: "Product") ?? stringProperty(service, key: "DeviceName") ?? "").lowercased()
            let addressMatches = !normalizedTarget.isEmpty && normalizeMAC(entryAddress) == normalizedTarget
            let nameMatches = !lowerName.isEmpty && !entryName.isEmpty && (entryName.contains(lowerName) || lowerName.contains(entryName))
            if addressMatches || nameMatches {
                return Snapshot(single: single, left: left, right: right, cradle: cradle)
            }
        }
        return nil
    }

    private static func normalizeMAC(_ raw: String) -> String {
        raw.uppercased().replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ":", with: "")
    }
    private static func intProperty(_ service: io_object_t, key: String) -> Int? {
        guard let ref = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0),
              let num = ref.takeRetainedValue() as? NSNumber else { return nil }
        let v = num.intValue
        return (0...100).contains(v) ? v : nil
    }
    private static func stringProperty(_ service: io_object_t, key: String) -> String? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
    }
}
