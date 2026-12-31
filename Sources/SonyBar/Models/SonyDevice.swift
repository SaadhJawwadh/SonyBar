import Foundation

public enum SonyDeviceFormFactor: String, Codable, Sendable {
    case overEar
    case earbuds

    public var sfSymbolName: String {
        switch self {
        case .overEar: return "headphones"
        case .earbuds: return "earbuds"
        }
    }
}

public enum MDRProtocolVersion: String, Codable, Sendable {
    case v2 = "MDR V2"
    case v1 = "MDR V1"
    case fastPair = "Fast Pair"
}

public enum SonyModelFamily: String, Codable, Sendable {
    case wh1000xm6  // XM6 generation (WH-1000XM6 & WF-1000XM6): NCASM 0x19, Speak-to-Chat 0x02
    case v2Standard // Sony WH-1000XM5, WF-1000XM5/XM4: NCASM 0x17
    case v1Legacy   // Sony WH-1000XM4/XM3, WF-1000XM3: Battery 0x10, NCASM 0x02
    case pixelBuds  // Google Pixel Buds Pro 2 / Pro / A-Series / 2a (Fast Pair RFCOMM)
}

public struct DeviceCapabilities: Equatable, Sendable {
    public var supportsNoiseControl: Bool
    public var supportsFocusOnVoice: Bool
    public var supportsHeadphoneVolume: Bool
    public var supportsEQ: Bool
    public var supportsSpeakToChat: Bool
    public var supportsDSEE: Bool

    public init(
        supportsNoiseControl: Bool,
        supportsFocusOnVoice: Bool,
        supportsHeadphoneVolume: Bool,
        supportsEQ: Bool,
        supportsSpeakToChat: Bool,
        supportsDSEE: Bool
    ) {
        self.supportsNoiseControl = supportsNoiseControl
        self.supportsFocusOnVoice = supportsFocusOnVoice
        self.supportsHeadphoneVolume = supportsHeadphoneVolume
        self.supportsEQ = supportsEQ
        self.supportsSpeakToChat = supportsSpeakToChat
        self.supportsDSEE = supportsDSEE
    }
}

public enum BatterySource: String, Codable, Sendable {
    case none
    case iokit
    case rfcomm
}

public enum ControlChannelState: Equatable, Sendable {
    case disconnected
    case connecting
    case ready
    case retrying(attempt: Int)
    case failed(String)
}

public struct BatteryState: Equatable, Sendable {
    public var singleLevel: Int?
    public var singleCharging: Bool = false
    public var leftLevel: Int?
    public var leftCharging: Bool = false
    public var rightLevel: Int?
    public var rightCharging: Bool = false
    public var caseLevel: Int?
    public var caseCharging: Bool = false

    public init() {}

    public var isEmpty: Bool {
        singleLevel == nil && leftLevel == nil && rightLevel == nil
    }

    public var lowestActiveLevel: Int? {
        if let single = singleLevel { return single }
        switch (leftLevel, rightLevel) {
        case let (l?, r?): return min(l, r)
        case let (l?, nil): return l
        case let (nil, r?): return r
        case (nil, nil): return nil
        }
    }

    public var isAnyCharging: Bool {
        singleCharging || leftCharging || rightCharging
    }

    public var compactLabel: String? {
        if let single = singleLevel { return "\(single)%" }
        if let l = leftLevel, let r = rightLevel { return "\(min(l, r))%" }
        if let l = leftLevel { return "L \(l)%" }
        if let r = rightLevel { return "R \(r)%" }
        return nil
    }

    public var spokenSummary: String? {
        if let single = singleLevel { return "battery at \(single) percent" }
        var parts: [String] = []
        if let l = leftLevel { parts.append("left \(l) percent") }
        if let r = rightLevel { parts.append("right \(r) percent") }
        if let c = caseLevel { parts.append("case \(c) percent") }
        return parts.isEmpty ? nil : "battery " + parts.joined(separator: ", ")
    }
}

public enum NoiseControlMode: String, CaseIterable, Identifiable, Sendable {
    case noiseCanceling = "ANC"
    case ambientSound = "Ambient"
    case off = "Off"

    public var id: String { rawValue }

    public var sfSymbolName: String {
        switch self {
        case .noiseCanceling: return "waveform.circle.fill"
        case .ambientSound: return "ear.and.waveform"
        case .off: return "speaker.slash.circle"
        }
    }

    public func label(for family: SonyModelFamily) -> String {
        if family == .pixelBuds && self == .ambientSound { return "Transparency" }
        return rawValue
    }
}

public enum EQPreset: UInt8, CaseIterable, Identifiable, Sendable {
    case off = 0x00, bright = 0x01, excited = 0x02, mellow = 0x03, relaxed = 0x04
    case vocal = 0x05, trebleBoost = 0x06, bassBoost = 0x07, speech = 0x08
    case custom1 = 0xA1, custom2 = 0xA2

    public var id: UInt8 { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "Off"
        case .bright: return "Bright"
        case .excited: return "Excited"
        case .mellow: return "Mellow"
        case .relaxed: return "Relaxed"
        case .vocal: return "Vocal"
        case .trebleBoost: return "Treble Boost"
        case .bassBoost: return "Bass Boost"
        case .speech: return "Speech"
        case .custom1: return "Custom 1"
        case .custom2: return "Custom 2"
        }
    }
}

public struct SonyDevice: Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var formFactor: SonyDeviceFormFactor
    public var protocolVersion: MDRProtocolVersion
    public var modelFamily: SonyModelFamily
    public var isConnected: Bool
    public var isControlChannelReady: Bool
    public var battery: BatteryState
    public var noiseControlMode: NoiseControlMode
    public var ambientLevel: Int
    public var focusOnVoice: Bool
    public var volume: Int
    public var hasVolumeReading: Bool
    public var eqPreset: EQPreset
    public var speakToChatEnabled: Bool
    public var speakToChatSensitivity: UInt8
    public var speakToChatTimeout: UInt8
    public var dseeExtremeEnabled: Bool
    public var fastPairANCVersion: UInt8
    public var fastPairUIToggles: UInt8
    public var fastPairSettableToggles: UInt8
    public var leftBudActive: Bool?
    public var rightBudActive: Bool?
    public var remainingBatteryMinutes: Int?
    public var firmwareVersion: String?
    public var isRinging: Bool
    public var lastUpdated: Date
    public var batterySource: BatterySource
    public var controlChannelState: ControlChannelState
    public var lastControlError: String?
    public var lowBatteryNotified: Bool

    public var isPixelBuds: Bool { modelFamily == .pixelBuds }

    public var capabilities: DeviceCapabilities {
        Self.capabilities(for: name, protocolVersion: protocolVersion, modelFamily: modelFamily)
    }

    public static func capabilities(
        for name: String,
        protocolVersion: MDRProtocolVersion,
        modelFamily: SonyModelFamily
    ) -> DeviceCapabilities {
        if modelFamily == .pixelBuds || protocolVersion == .fastPair {
            return DeviceCapabilities(
                supportsNoiseControl: true,
                supportsFocusOnVoice: false,
                supportsHeadphoneVolume: false,
                supportsEQ: false,
                supportsSpeakToChat: false,
                supportsDSEE: false
            )
        }

        let upper = name.uppercased()
        let isNoANCModel = upper.contains("WH-CH520") || upper.contains("WF-C500")
        if isNoANCModel {
            return DeviceCapabilities(
                supportsNoiseControl: false,
                supportsFocusOnVoice: false,
                supportsHeadphoneVolume: protocolVersion == .v2,
                supportsEQ: true,
                supportsSpeakToChat: false,
                supportsDSEE: true
            )
        }

        if modelFamily == .v1Legacy || protocolVersion == .v1 {
            return DeviceCapabilities(
                supportsNoiseControl: true,
                supportsFocusOnVoice: true,
                supportsHeadphoneVolume: false,
                supportsEQ: true,
                supportsSpeakToChat: false,
                supportsDSEE: true
            )
        }

        if modelFamily == .wh1000xm6 {
            return DeviceCapabilities(
                supportsNoiseControl: true,
                supportsFocusOnVoice: true,
                supportsHeadphoneVolume: true,
                supportsEQ: false,
                supportsSpeakToChat: true,
                supportsDSEE: true
            )
        }

        let noSpeakToChatModels = [
            "WH-CH520", "WH-CH720N",
            "WF-C500", "WF-C510", "WF-C700N", "WF-C710N",
            "WF-SP800N", "INZONE BUDS"
        ]
        let supportsSpeakToChat = !noSpeakToChatModels.contains { upper.contains($0) }
        return DeviceCapabilities(
            supportsNoiseControl: true,
            supportsFocusOnVoice: true,
            supportsHeadphoneVolume: true,
            supportsEQ: true,
            supportsSpeakToChat: supportsSpeakToChat,
            supportsDSEE: true
        )
    }

    public init(
        id: String, name: String, formFactor: SonyDeviceFormFactor,
        protocolVersion: MDRProtocolVersion = .v2, modelFamily: SonyModelFamily = .wh1000xm6,
        isConnected: Bool = false, isControlChannelReady: Bool = false,
        battery: BatteryState = BatteryState(), noiseControlMode: NoiseControlMode = .noiseCanceling,
        ambientLevel: Int = 12, focusOnVoice: Bool = false, volume: Int = 15,
        hasVolumeReading: Bool = false, eqPreset: EQPreset = .off,
        speakToChatEnabled: Bool = false, speakToChatSensitivity: UInt8 = 0x01,
        speakToChatTimeout: UInt8 = 0x01, dseeExtremeEnabled: Bool = true,
        fastPairANCVersion: UInt8 = 0x02, fastPairUIToggles: UInt8 = 0xA8,
        fastPairSettableToggles: UInt8 = 0xA8, leftBudActive: Bool? = nil,
        rightBudActive: Bool? = nil, remainingBatteryMinutes: Int? = nil,
        firmwareVersion: String? = nil, isRinging: Bool = false, lastUpdated: Date = Date(),
        batterySource: BatterySource = .none,
        controlChannelState: ControlChannelState = .disconnected,
        lastControlError: String? = nil,
        lowBatteryNotified: Bool = false
    ) {
        self.id = id; self.name = name; self.formFactor = formFactor
        self.protocolVersion = protocolVersion; self.modelFamily = modelFamily
        self.isConnected = isConnected; self.isControlChannelReady = isControlChannelReady
        self.battery = battery; self.noiseControlMode = noiseControlMode
        self.ambientLevel = ambientLevel; self.focusOnVoice = focusOnVoice
        self.volume = volume; self.hasVolumeReading = hasVolumeReading
        self.eqPreset = eqPreset; self.speakToChatEnabled = speakToChatEnabled
        self.speakToChatSensitivity = speakToChatSensitivity; self.speakToChatTimeout = speakToChatTimeout
        self.dseeExtremeEnabled = dseeExtremeEnabled; self.fastPairANCVersion = fastPairANCVersion
        self.fastPairUIToggles = fastPairUIToggles; self.fastPairSettableToggles = fastPairSettableToggles
        self.leftBudActive = leftBudActive; self.rightBudActive = rightBudActive
        self.remainingBatteryMinutes = remainingBatteryMinutes; self.firmwareVersion = firmwareVersion
        self.isRinging = isRinging; self.lastUpdated = lastUpdated
        self.batterySource = batterySource
        self.controlChannelState = controlChannelState
        self.lastControlError = lastControlError
        self.lowBatteryNotified = lowBatteryNotified
    }

    public static func classify(deviceName: String) -> (
        supported: Bool, formFactor: SonyDeviceFormFactor,
        preferredProtocol: MDRProtocolVersion, modelFamily: SonyModelFamily
    ) {
        let upper = deviceName.uppercased()

        // Specific generations first before broader family prefixes.
        if upper.contains("WH-1000XM6") {
            return (true, .overEar, .v2, .wh1000xm6)
        }
        if upper.contains("WF-1000XM6") {
            return (true, .earbuds, .v2, .wh1000xm6)
        }

        // Over-ear V2
        if upper.contains("WH-1000XM5")
            || upper.contains("WH-CH720N")
            || upper.contains("WH-CH520")
            || upper.contains("ULT WEAR")
            || upper.contains("WH-ULT900N")
            || upper.contains("WH-XB910N") {
            return (true, .overEar, .v2, .v2Standard)
        }

        // Over-ear V1
        if upper.contains("WH-1000XM4")
            || upper.contains("WH-1000XM3")
            || upper.contains("WH-1000XM2")
            || upper.contains("MDR-1000X")
            || upper.contains("WH-XB900N") {
            return (true, .overEar, .v1, .v1Legacy)
        }

        // Earbuds V2
        if upper.contains("WF-1000XM5")
            || upper.contains("WF-1000XM4")
            || upper.contains("LINKBUDS S")
            || upper.contains("LINKBUDS FIT")
            || upper.contains("LINKBUDS OPEN")
            || upper.contains("LINKBUDS")
            || upper.contains("WF-C710N")
            || upper.contains("WF-C700N")
            || upper.contains("WF-C510")
            || upper.contains("WF-C500")
            || upper.contains("WF-SP800N")
            || upper.contains("INZONE BUDS") {
            return (true, .earbuds, .v2, .v2Standard)
        }

        // Remaining WF-1000 earbuds fall back to V1.
        if upper.contains("WF-1000") {
            return (true, .earbuds, .v1, .v1Legacy)
        }

        if upper.contains("PIXEL BUDS") {
            return (true, .earbuds, .fastPair, .pixelBuds)
        }

        return (false, .overEar, .v2, .v2Standard)
    }
}
