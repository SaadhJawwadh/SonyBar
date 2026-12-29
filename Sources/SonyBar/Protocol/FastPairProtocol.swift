import Foundation

/// Google Fast Pair Message Stream RFCOMM Codec & Command Builders
public enum FastPairProtocol {
    public static let serviceUUID = "DF21FE2C-2515-4FDB-8886-F12C4D67927C"
    public static let maestroServiceUUID = "25E97FF7-24CE-4C4C-8951-F764A708F7B5"

    public enum MessageGroup: UInt8 {
        case bluetoothEvent = 0x01, companionAppEvent = 0x02, deviceInformation = 0x03
        case deviceAction = 0x04, hearableControl = 0x08, acknowledgement = 0xFF
    }
    public enum DeviceInfoCode: UInt8 {
        case modelID = 0x01, bleAddress = 0x02, batteryUpdated = 0x03, remainingBatteryTime = 0x04
        case activeComponentsRequest = 0x05, activeComponentsResponse = 0x06, firmwareVersion = 0x09
    }
    public enum DeviceActionCode: UInt8 { case ring = 0x01 }
    public enum HearableControlCode: UInt8 { case getANCState = 0x11, setANCState = 0x12, notifyANCState = 0x13 }
    public enum ANCFlag: UInt8 { case transparent = 0x80, adaptive = 0x40, off = 0x20, anc = 0x08 }

    public struct Packet: Equatable, Sendable {
        public let group: UInt8, code: UInt8, data: [UInt8]
        public init(group: UInt8, code: UInt8, data: [UInt8]) { self.group = group; self.code = code; self.data = data }
    }

    public enum ParsedEvent: Equatable, Sendable {
        case battery(left: Int?, leftCharging: Bool, right: Int?, rightCharging: Bool, cradle: Int?, cradleCharging: Bool)
        case remainingBatteryMinutes(Int)
        case activeComponents(leftActive: Bool, rightActive: Bool)
        case ancState(version: UInt8, uiToggles: UInt8, settableToggles: UInt8, mode: NoiseControlMode)
        case firmwareVersion(String)
    }

    public static func encode(group: UInt8, code: UInt8, data: [UInt8] = []) -> Data {
        let len = UInt16(data.count)
        var bytes: [UInt8] = [group, code, UInt8((len >> 8) & 0xFF), UInt8(len & 0xFF)]
        bytes.append(contentsOf: data)
        return Data(bytes)
    }

    public static func extractPackets(from buffer: inout Data) -> [Packet] {
        var packets: [Packet] = []
        while buffer.count >= 4 {
            let start = buffer.startIndex
            let group = buffer[start], code = buffer[start + 1]
            let isValidGroup = (0x01...0x0A).contains(group) || group == 0xFF
            let len = Int((UInt16(buffer[start + 2]) << 8) | UInt16(buffer[start + 3]))
            let total = 4 + len
            guard isValidGroup, len <= 2048 else {
                buffer.removeFirst()
                continue
            }
            guard buffer.count >= total else { break }
            let payload = len > 0 ? Array(buffer[(start + 4)..<(start + total)]) : []
            packets.append(Packet(group: group, code: code, data: payload))
            buffer.removeSubrange(start..<(start + total))
        }
        return packets
    }

    public static func requestActiveComponents() -> Data {
        encode(group: MessageGroup.deviceInformation.rawValue, code: DeviceInfoCode.activeComponentsRequest.rawValue)
    }
    public static func getANCState() -> Data {
        encode(group: MessageGroup.hearableControl.rawValue, code: HearableControlCode.getANCState.rawValue)
    }
    public static func setANCState(mode: NoiseControlMode, version: UInt8 = 0x02, uiToggles: UInt8 = 0xA8, settableToggles: UInt8 = 0xA8) -> Data {
        let stateByte: UInt8 = (mode == .noiseCanceling) ? ANCFlag.anc.rawValue : (mode == .ambientSound ? ANCFlag.transparent.rawValue : ANCFlag.off.rawValue)
        let toggles = uiToggles != 0 ? uiToggles : 0xA8
        let settable = settableToggles != 0 ? settableToggles : toggles
        return encode(group: MessageGroup.hearableControl.rawValue, code: HearableControlCode.setANCState.rawValue, data: [version, toggles, settable, stateByte])
    }
    public static func ringDevice(mask: UInt8, timeoutSeconds: UInt8 = 30) -> Data {
        let payload: [UInt8] = (mask == 0x00) ? [0x00] : [mask, timeoutSeconds]
        return encode(group: MessageGroup.deviceAction.rawValue, code: DeviceActionCode.ring.rawValue, data: payload)
    }

    public static func parse(_ packet: Packet) -> ParsedEvent? {
        if packet.group == MessageGroup.deviceInformation.rawValue {
            if packet.code == DeviceInfoCode.batteryUpdated.rawValue, packet.data.count >= 3 {
                let (l, lc) = decodeBatteryByte(packet.data[0])
                let (r, rc) = decodeBatteryByte(packet.data[1])
                let (c, cc) = decodeBatteryByte(packet.data[2])
                return .battery(left: l, leftCharging: lc, right: r, rightCharging: rc, cradle: c, cradleCharging: cc)
            }
            if packet.code == DeviceInfoCode.remainingBatteryTime.rawValue, !packet.data.isEmpty {
                let mins = packet.data.count >= 2 ? Int((UInt16(packet.data[0]) << 8) | UInt16(packet.data[1])) : Int(packet.data[0])
                return .remainingBatteryMinutes(mins)
            }
            if packet.code == DeviceInfoCode.activeComponentsResponse.rawValue, let bits = packet.data.first {
                return .activeComponents(leftActive: (bits & 0x02) != 0, rightActive: (bits & 0x01) != 0)
            }
            if packet.code == DeviceInfoCode.firmwareVersion.rawValue, let text = String(bytes: packet.data, encoding: .utf8), !text.isEmpty {
                return .firmwareVersion(text)
            }
        }
        if packet.group == MessageGroup.hearableControl.rawValue, packet.code == HearableControlCode.notifyANCState.rawValue, packet.data.count >= 4 {
            let current = packet.data[3]
            let mode: NoiseControlMode = (current & ANCFlag.anc.rawValue) != 0 ? .noiseCanceling : (((current & ANCFlag.transparent.rawValue) != 0 || (current & ANCFlag.adaptive.rawValue) != 0) ? .ambientSound : .off)
            return .ancState(version: packet.data[0], uiToggles: packet.data[1], settableToggles: packet.data[2], mode: mode)
        }
        return nil
    }

    private static func decodeBatteryByte(_ raw: UInt8) -> (level: Int?, charging: Bool) {
        let value = Int(raw & 0x7F)
        return (value <= 100 ? value : nil, (raw & 0x80) != 0)
    }
}
