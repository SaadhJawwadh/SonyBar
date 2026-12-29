import Foundation
import IOKit

/// Fallback battery reader using targeted macOS IORegistry (`IOKit`) service classes.
public enum IOKitBatteryReader {
    public struct Snapshot: Sendable, Equatable {
        public var single: Int?
        public var left: Int?
        public var right: Int?
        public var cradle: Int?

        public init(
            single: Int? = nil,
            left: Int? = nil,
            right: Int? = nil,
            cradle: Int? = nil
        ) {
            self.single = single
            self.left = left
            self.right = right
            self.cradle = cradle
        }
    }

    private struct NormalizedTarget {
        let id: String
        let normalizedAddress: String
        let normalizedName: String
    }

    private struct MatchEntry {
        var snapshot: Snapshot
        var matchedByAddress: Bool
    }

    private static let serviceClasses: [String] = [
        "AppleDeviceManagementHIDEventService",
        "IOBluetoothDevice",
        "IOBluetoothHIDDriver"
    ]

    private static let genericNames: Set<String> = [
        "sony",
        "headphones",
        "headset",
        "earbuds",
        "bluetooth",
        "audio",
        "stereo",
        "hands-free",
        "handsfree",
        "wireless",
        "pixel buds"
    ]

    public static func readBattery(matchingAddress address: String, deviceName: String) -> Snapshot? {
        readAllBatteries(for: [(id: address, name: deviceName)])[address]
    }

    /// Reads battery snapshots for multiple devices in a single pass across targeted IOKit classes.
    public static func readAllBatteries(for targets: [(id: String, name: String)]) -> [String: Snapshot] {
        guard !targets.isEmpty else { return [:] }

        let normalizedTargets = targets.map {
            NormalizedTarget(
                id: $0.id,
                normalizedAddress: normalizeMAC($0.id),
                normalizedName: normalizeName($0.name)
            )
        }

        var matches: [String: MatchEntry] = [:]

        for serviceClass in serviceClasses {
            guard let matching = IOServiceMatching(serviceClass) else { continue }
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
                continue
            }
            defer { IOObjectRelease(iterator) }

            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }

                let single = intProperty(service, key: "BatteryPercent") ?? intProperty(service, key: "BatteryPercentSingle")
                let left = intProperty(service, key: "BatteryPercentLeft")
                let right = intProperty(service, key: "BatteryPercentRight")
                let cradle = intProperty(service, key: "BatteryPercentCase")
                guard single != nil || left != nil || right != nil || cradle != nil else { continue }

                let snapshot = Snapshot(single: single, left: left, right: right, cradle: cradle)
                let rawAddress = firstNonEmptyString(service, keys: ["DeviceAddress", "BluetoothAddress", "SerialNumber"])
                let entryAddress = normalizeMAC(rawAddress)
                let rawName = firstNonEmptyString(service, keys: ["Product", "DeviceName"])
                let entryName = normalizeName(rawName)
                let entryHasMAC = isLikelyMAC(entryAddress)

                var matchedByExactAddress = false
                for target in normalizedTargets where !target.normalizedAddress.isEmpty && !entryAddress.isEmpty {
                    if entryAddress == target.normalizedAddress {
                        matchedByExactAddress = true
                        merge(snapshot, forID: target.id, matchedByAddress: true, into: &matches)
                    }
                }

                // Do not fall back to fuzzy name matching when the entry already uniquely matched by MAC.
                guard !matchedByExactAddress else { continue }

                for target in normalizedTargets {
                    // Skip name fallback when both sides carry distinct full MAC addresses.
                    if entryHasMAC && isLikelyMAC(target.normalizedAddress) {
                        continue
                    }
                    if namesMatch(entryName: entryName, targetName: target.normalizedName) {
                        merge(snapshot, forID: target.id, matchedByAddress: false, into: &matches)
                    }
                }
            }
        }

        return matches.mapValues(\.snapshot)
    }

    private static func merge(
        _ incoming: Snapshot,
        forID id: String,
        matchedByAddress: Bool,
        into matches: inout [String: MatchEntry]
    ) {
        if var existing = matches[id] {
            if matchedByAddress && !existing.matchedByAddress {
                existing.snapshot = incoming
                existing.matchedByAddress = true
            } else if matchedByAddress == existing.matchedByAddress {
                existing.snapshot.single = existing.snapshot.single ?? incoming.single
                existing.snapshot.left = existing.snapshot.left ?? incoming.left
                existing.snapshot.right = existing.snapshot.right ?? incoming.right
                existing.snapshot.cradle = existing.snapshot.cradle ?? incoming.cradle
            }
            matches[id] = existing
        } else {
            matches[id] = MatchEntry(snapshot: incoming, matchedByAddress: matchedByAddress)
        }
    }

    private static func normalizeMAC(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    private static func isLikelyMAC(_ normalized: String) -> Bool {
        normalized.count == 12 && normalized.allSatisfy(\.isHexDigit)
    }

    private static func normalizeName(_ raw: String) -> String {
        raw.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private static func namesMatch(entryName: String, targetName: String) -> Bool {
        guard !entryName.isEmpty, !targetName.isEmpty else { return false }
        if entryName == targetName { return true }

        let shorter = entryName.count <= targetName.count ? entryName : targetName
        let longer = entryName.count <= targetName.count ? targetName : entryName
        guard shorter.count >= 6, !genericNames.contains(shorter) else { return false }
        return containsWholePhrase(longer, phrase: shorter)
    }

    private static func containsWholePhrase(_ haystack: String, phrase: String) -> Bool {
        var searchStart = haystack.startIndex
        while let range = haystack.range(of: phrase, range: searchStart..<haystack.endIndex) {
            let beforeOK: Bool
            if range.lowerBound == haystack.startIndex {
                beforeOK = true
            } else {
                let prev = haystack[haystack.index(before: range.lowerBound)]
                beforeOK = !prev.isLetter && !prev.isNumber
            }

            let afterOK: Bool
            if range.upperBound == haystack.endIndex {
                afterOK = true
            } else {
                let next = haystack[range.upperBound]
                afterOK = !next.isLetter && !next.isNumber
            }

            if beforeOK && afterOK { return true }
            searchStart = range.upperBound
        }
        return false
    }

    private static func firstNonEmptyString(_ service: io_object_t, keys: [String]) -> String {
        for key in keys {
            if let value = stringProperty(service, key: key)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                return value
            }
        }
        return ""
    }

    private static func intProperty(_ service: io_object_t, key: String) -> Int? {
        guard let ref = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        let value = ref.takeRetainedValue()
        guard CFGetTypeID(value) == CFNumberGetTypeID(),
              let num = value as? NSNumber else {
            return nil
        }
        let intVal = num.intValue
        return (0...100).contains(intVal) ? intVal : nil
    }

    private static func stringProperty(_ service: io_object_t, key: String) -> String? {
        guard let ref = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        return ref.takeRetainedValue() as? String
    }
}
