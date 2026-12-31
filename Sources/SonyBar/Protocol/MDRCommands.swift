import Foundation

/// Sony MDR V2 / V1 Command Builders & Response Parsers.
public enum MDRCommands {
    public enum CommandID: UInt8 {
        case connectGetProtocolInfo = 0x00, connectRetProtocolInfo = 0x01, connectGetSupportFunction = 0x06
        case batteryV1Get = 0x10, batteryV1Ret = 0x11, batteryV1Ntfy = 0x12
        case batteryV2Get = 0x22, batteryV2Ret = 0x23, batteryV2Ntfy = 0x24
        case eqGet = 0x56, eqRet = 0x57, eqSet = 0x58, eqNtfy = 0x59
        case ncasmGet = 0x66, ncasmRet = 0x67, ncasmSet = 0x68, ncasmNtfy = 0x69
        case volumeGet = 0xA6, volumeRet = 0xA7, volumeSet = 0xA8, volumeNtfy = 0xA9
        case dseeGet = 0xE6, dseeRet = 0xE7, dseeSet = 0xE8, dseeNtfy = 0xE9
        case speakToChatGet = 0xF6, speakToChatRet = 0xF7, speakToChatSet = 0xF8, speakToChatNtfy = 0xF9
    }

    public enum BatteryInquiredType: UInt8 { case single = 0x00, leftRight = 0x01, cradle = 0x02 }

    public enum ParsedEvent: Equatable, Sendable {
        case protocolInfo(major: UInt8, minor: UInt8)
        case singleBattery(level: Int, charging: Bool)
        case dualBattery(left: Int, leftCharging: Bool, right: Int, rightCharging: Bool)
        case cradleBattery(level: Int, charging: Bool)
        case ncasm(mode: NoiseControlMode, ambientLevel: Int, focusOnVoice: Bool)
        case volume(Int)
        case eqPreset(EQPreset)
        case dseeExtreme(enabled: Bool)
        case speakToChat(enabled: Bool, sensitivity: UInt8?, timeout: UInt8?)
    }

    public static func ackFrame(forReceivedSequence seq: UInt8) -> MDRFrame {
        MDRFrame(dataType: .ack, sequenceNumber: 1 - (seq & 1), payload: [])
    }
    public static func initProtocolInfo() -> [UInt8] { [CommandID.connectGetProtocolInfo.rawValue, 0x00] }
    public static func initSupportFunction() -> [UInt8] { [CommandID.connectGetSupportFunction.rawValue, 0x00] }

    public static func getBattery(type: BatteryInquiredType, protocolVersion: MDRProtocolVersion) -> [UInt8] {
        switch protocolVersion {
        case .v2, .fastPair: return [CommandID.batteryV2Get.rawValue, type.rawValue]
        case .v1: return [CommandID.batteryV1Get.rawValue, type.rawValue]
        }
    }

    public static func getNCASM(modelFamily: SonyModelFamily) -> [UInt8] {
        switch modelFamily {
        case .wh1000xm6: return [CommandID.ncasmGet.rawValue, 0x19]
        case .v2Standard, .pixelBuds: return [CommandID.ncasmGet.rawValue, 0x17]
        case .v1Legacy: return [CommandID.ncasmGet.rawValue, 0x02]
        }
    }

    public static func setNCASM(mode: NoiseControlMode, ambientLevel: Int, focusOnVoice: Bool, modelFamily: SonyModelFamily) -> [UInt8] {
        let clampedLevel = UInt8(max(1, min(20, ambientLevel)))
        let voiceFlag: UInt8 = focusOnVoice ? 0x01 : 0x00
        switch modelFamily {
        case .wh1000xm6:
            switch mode {
            case .noiseCanceling: return [CommandID.ncasmSet.rawValue, 0x19, 0x01, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00]
            case .ambientSound: return [CommandID.ncasmSet.rawValue, 0x19, 0x01, 0x01, 0x01, 0x00, clampedLevel, voiceFlag, 0x00]
            case .off: return [CommandID.ncasmSet.rawValue, 0x19, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
            }
        case .v2Standard, .pixelBuds:
            switch mode {
            case .noiseCanceling: return [CommandID.ncasmSet.rawValue, 0x17, 0x01, 0x01, 0x00, voiceFlag, clampedLevel]
            case .ambientSound: return [CommandID.ncasmSet.rawValue, 0x17, 0x01, 0x01, 0x01, voiceFlag, clampedLevel]
            case .off: return [CommandID.ncasmSet.rawValue, 0x17, 0x01, 0x00, 0x00, voiceFlag, clampedLevel]
            }
        case .v1Legacy:
            switch mode {
            case .noiseCanceling: return [CommandID.ncasmSet.rawValue, 0x02, 0x01, 0x01, 0x01, 0x01, 0x00, 0x00]
            case .ambientSound: return [CommandID.ncasmSet.rawValue, 0x02, 0x01, 0x01, 0x01, 0x01, voiceFlag, clampedLevel]
            case .off: return [CommandID.ncasmSet.rawValue, 0x02, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00]
            }
        }
    }

    public static func getVolume() -> [UInt8] { [CommandID.volumeGet.rawValue, 0x20] }
    public static func setVolume(_ level: Int) -> [UInt8] { [CommandID.volumeSet.rawValue, 0x20, UInt8(max(0, min(30, level)))] }
    public static func getEQ() -> [UInt8] { [CommandID.eqGet.rawValue, 0x00] }
    public static func setEQ(preset: EQPreset) -> [UInt8] { [CommandID.eqSet.rawValue, 0x00, preset.rawValue, 0x00] }
    public static func getDSEE() -> [UInt8] { [CommandID.dseeGet.rawValue, 0x01] }
    public static func setDSEE(enabled: Bool) -> [UInt8] { [CommandID.dseeSet.rawValue, 0x01, enabled ? 0x01 : 0x00] }

    public static func getSpeakToChat(modelFamily: SonyModelFamily) -> [UInt8] {
        [CommandID.speakToChatGet.rawValue, (modelFamily == .wh1000xm6) ? 0x02 : 0x0C]
    }

    public static func setSpeakToChat(enabled: Bool, modelFamily: SonyModelFamily, sensitivity: UInt8 = 0x01, timeout: UInt8 = 0x01) -> [UInt8] {
        // Sony MDR V2 Speak-to-Chat uses INVERTED boolean bytes: 0x00 = ON, 0x01 = OFF.
        // Byte 3 is previewMode (0x00 = Preview ON -> forces Ambient 20/20, 0x01 = Preview OFF).
        let sonyFlag: UInt8 = enabled ? 0x00 : 0x01
        if modelFamily == .wh1000xm6 {
            let safePreviewOff: UInt8 = (sensitivity == 0x00) ? 0x01 : sensitivity
            return [CommandID.speakToChatSet.rawValue, 0x02, sonyFlag, safePreviewOff, timeout]
        }
        return [CommandID.speakToChatSet.rawValue, 0x0C, sonyFlag]
    }

    public static func coalescingKey(for payload: [UInt8]) -> UInt16? {
        guard payload.count >= 2, let cmd = CommandID(rawValue: payload[0]) else { return nil }
        switch cmd {
        case .ncasmSet, .volumeSet, .eqSet, .dseeSet, .speakToChatSet:
            return (UInt16(cmd.rawValue) << 8) | UInt16(payload[1])
        default:
            return nil
        }
    }

    public static func parse(payload: [UInt8]) -> ParsedEvent? {
        guard let first = payload.first, let cmd = CommandID(rawValue: first) else { return nil }
        switch cmd {
        case .connectRetProtocolInfo:
            guard payload.count >= 4 else { return nil }
            return .protocolInfo(major: payload[2], minor: payload[3])
        case .batteryV1Ret, .batteryV1Ntfy, .batteryV2Ret, .batteryV2Ntfy:
            guard payload.count >= 4 else { return nil }
            switch payload[1] {
            case BatteryInquiredType.single.rawValue:
                return .singleBattery(level: min(100, Int(payload[2])), charging: payload[3] != 0)
            case BatteryInquiredType.leftRight.rawValue:
                guard payload.count >= 6 else { return nil }
                return .dualBattery(left: min(100, Int(payload[2])), leftCharging: payload[3] != 0, right: min(100, Int(payload[4])), rightCharging: payload[5] != 0)
            case BatteryInquiredType.cradle.rawValue:
                return .cradleBattery(level: min(100, Int(payload[2])), charging: payload[3] != 0)
            default: return nil
            }
        case .ncasmRet, .ncasmNtfy:
            guard payload.count >= 7 else { return nil }
            let subtype = payload[1]
            if subtype == 0x19 && payload.count >= 8 {
                let enabled = payload[3] != 0, asmOn = payload[4] != 0
                let level = max(1, min(20, Int(payload[6]))), focusVoice = payload[7] != 0
                return .ncasm(mode: !enabled ? .off : (asmOn ? .ambientSound : .noiseCanceling), ambientLevel: level, focusOnVoice: focusVoice)
            } else if subtype == 0x17 && payload.count >= 7 {
                let enabled = payload[3] != 0, isAmbient = payload[4] == 0x01
                let focusVoice = payload[5] != 0, level = max(1, min(20, Int(payload[6])))
                return .ncasm(mode: !enabled ? .off : (isAmbient ? .ambientSound : .noiseCanceling), ambientLevel: level, focusOnVoice: focusVoice)
            } else if payload.count >= 8 {
                let effectOn = payload[2] != 0, asmLevel = Int(payload[7]), focusVoice = payload[6] == 0x01
                if !effectOn { return .ncasm(mode: .off, ambientLevel: max(1, min(20, asmLevel)), focusOnVoice: focusVoice) }
                return .ncasm(mode: asmLevel > 0 ? .ambientSound : .noiseCanceling, ambientLevel: max(1, min(20, asmLevel)), focusOnVoice: focusVoice)
            }
            return nil
        case .volumeRet, .volumeNtfy:
            guard payload.count >= 3, payload[1] == 0x20 else { return nil }
            return .volume(max(0, min(30, Int(payload[2]))))
        case .eqRet, .eqNtfy:
            guard payload.count >= 3, let preset = EQPreset(rawValue: payload[2]) else { return nil }
            return .eqPreset(preset)
        case .dseeRet, .dseeNtfy:
            guard payload.count >= 3 else { return nil }
            return .dseeExtreme(enabled: payload[2] != 0)
        case .speakToChatRet, .speakToChatNtfy:
            guard payload.count >= 3 else { return nil }
            return .speakToChat(enabled: payload[2] == 0x00, sensitivity: payload.count >= 4 ? payload[3] : nil, timeout: payload.count >= 5 ? payload[4] : nil)
        default: return nil
        }
    }
}

/// Bounded FIFO transmit queue that coalesces rapid setter updates sharing the same command ID and subtype.
public struct MDRTXQueue: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let dataType: MDRDataType
        public let payload: [UInt8]

        public init(dataType: MDRDataType, payload: [UInt8]) {
            self.dataType = dataType
            self.payload = payload
        }
    }

    public let maxCount: Int
    private var items: [Item] = []

    public init(maxCount: Int = 32) {
        self.maxCount = max(1, maxCount)
    }

    public var isEmpty: Bool { items.isEmpty }
    public var count: Int { items.count }

    /// Enqueues an outbound payload, returning the number of oldest items evicted due to `maxCount`.
    @discardableResult
    public mutating func enqueue(dataType: MDRDataType, payload: [UInt8]) -> Int {
        let newItem = Item(dataType: dataType, payload: payload)
        if let key = MDRCommands.coalescingKey(for: payload),
           let existingIndex = items.firstIndex(where: { MDRCommands.coalescingKey(for: $0.payload) == key }) {
            items[existingIndex] = newItem
        } else {
            items.append(newItem)
        }

        guard items.count > maxCount else { return 0 }
        let overflow = items.count - maxCount
        items.removeFirst(overflow)
        return overflow
    }

    public mutating func dequeue() -> (MDRDataType, [UInt8])? {
        guard !items.isEmpty else { return nil }
        let next = items.removeFirst()
        return (next.dataType, next.payload)
    }

    public mutating func removeAll() {
        items.removeAll()
    }
}
