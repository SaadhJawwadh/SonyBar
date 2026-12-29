import Foundation

public struct SemanticVersion: Comparable, Equatable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        if let prerelease, !prerelease.isEmpty {
            self.prerelease = prerelease
        } else {
            self.prerelease = nil
        }
    }

    public init?(_ raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }

        // Strip +build metadata first (both prerelease and build may contain '-')
        let withoutBuild: Substring
        if let plusIndex = trimmed.firstIndex(of: "+") {
            let buildPart = trimmed[trimmed.index(after: plusIndex)...]
            guard Self.isValidDotIdentifiers(buildPart) else { return nil }
            withoutBuild = trimmed[..<plusIndex]
        } else {
            withoutBuild = trimmed[...]
        }

        // Split optional -prerelease suffix
        let corePart: Substring
        let prereleaseValue: String?
        if let dashIndex = withoutBuild.firstIndex(of: "-") {
            let prePart = withoutBuild[withoutBuild.index(after: dashIndex)...]
            guard Self.isValidDotIdentifiers(prePart) else { return nil }
            prereleaseValue = String(prePart)
            corePart = withoutBuild[..<dashIndex]
        } else {
            prereleaseValue = nil
            corePart = withoutBuild
        }

        let coreComponents = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard coreComponents.count == 2 || coreComponents.count == 3 else { return nil }

        guard
            Self.isASCIIDigits(coreComponents[0]),
            Self.isASCIIDigits(coreComponents[1]),
            let parsedMajor = Int(coreComponents[0]),
            let parsedMinor = Int(coreComponents[1]),
            parsedMajor >= 0,
            parsedMinor >= 0
        else {
            return nil
        }

        let parsedPatch: Int
        if coreComponents.count == 3 {
            guard
                Self.isASCIIDigits(coreComponents[2]),
                let patchValue = Int(coreComponents[2]),
                patchValue >= 0
            else {
                return nil
            }
            parsedPatch = patchValue
        } else {
            parsedPatch = 0
        }

        self.init(major: parsedMajor, minor: parsedMinor, patch: parsedPatch, prerelease: prereleaseValue)
    }

    public var description: String {
        if let prerelease {
            return "\(major).\(minor).\(patch)-\(prerelease)"
        }
        return "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (nil, .some):
            return false // Stable release has higher precedence than prerelease
        case (.some, nil):
            return true // Prerelease has lower precedence than stable release
        case let (.some(lhsPre), .some(rhsPre)):
            let lhsIds = lhsPre.split(separator: ".", omittingEmptySubsequences: false)
            let rhsIds = rhsPre.split(separator: ".", omittingEmptySubsequences: false)
            let commonCount = min(lhsIds.count, rhsIds.count)

            for index in 0..<commonCount {
                let l = lhsIds[index]
                let r = rhsIds[index]
                if l == r { continue }

                let lIsNumeric = isASCIIDigits(l)
                let rIsNumeric = isASCIIDigits(r)

                if lIsNumeric && rIsNumeric {
                    let cmp = compareNumericIdentifiers(l, r)
                    if cmp != .orderedSame {
                        return cmp == .orderedAscending
                    }
                    continue
                }
                if lIsNumeric != rIsNumeric {
                    // Numeric identifiers always have lower precedence than non-numeric
                    return lIsNumeric
                }
                return l.utf8.lexicographicallyPrecedes(r.utf8)
            }

            return lhsIds.count < rhsIds.count
        }
    }

    private static func isASCIIDigits(_ value: Substring) -> Bool {
        !value.isEmpty && value.unicodeScalars.allSatisfy { scalar in
            scalar.value >= 48 && scalar.value <= 57
        }
    }

    private static func isValidDotIdentifiers(_ value: Substring) -> Bool {
        guard !value.isEmpty else { return false }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return parts.allSatisfy { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy { scalar in
                let v = scalar.value
                return (v >= 48 && v <= 57)   // 0-9
                    || (v >= 65 && v <= 90)   // A-Z
                    || (v >= 97 && v <= 122)  // a-z
                    || v == 45                // -
            }
        }
    }

    private static func compareNumericIdentifiers(_ lhs: Substring, _ rhs: Substring) -> ComparisonResult {
        let lTrimmed = stripLeadingZeros(lhs)
        let rTrimmed = stripLeadingZeros(rhs)
        if lTrimmed.count != rTrimmed.count {
            return lTrimmed.count < rTrimmed.count ? .orderedAscending : .orderedDescending
        }
        if lTrimmed == rTrimmed {
            return .orderedSame
        }
        return lTrimmed.utf8.lexicographicallyPrecedes(rTrimmed.utf8) ? .orderedAscending : .orderedDescending
    }

    private static func stripLeadingZeros(_ value: Substring) -> Substring {
        var idx = value.startIndex
        let lastIndex = value.index(before: value.endIndex)
        while idx < lastIndex && value[idx] == "0" {
            idx = value.index(after: idx)
        }
        return value[idx...]
    }
}
