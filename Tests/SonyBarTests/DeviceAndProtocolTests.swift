import Foundation
import Testing
@testable import SonyBar

@Suite("Device Classification, BatteryState & Fast Pair Tests")
struct DeviceAndProtocolTests {
    @Test("Classifies full Sony WH/WF/LinkBuds/ULT/INZONE and Pixel Buds matrix")
    func expandedClassificationMatrix() {
        let cases: [(String, Bool, SonyDeviceFormFactor, MDRProtocolVersion, SonyModelFamily)] = [
            ("WH-1000XM6", true, .overEar, .v2, .wh1000xm6),
            ("WF-1000XM6", true, .earbuds, .v2, .wh1000xm6),
            ("WH-1000XM5", true, .overEar, .v2, .v2Standard),
            ("WH-CH720N", true, .overEar, .v2, .v2Standard),
            ("WH-CH520", true, .overEar, .v2, .v2Standard),
            ("ULT WEAR", true, .overEar, .v2, .v2Standard),
            ("WH-ULT900N", true, .overEar, .v2, .v2Standard),
            ("WH-XB910N", true, .overEar, .v2, .v2Standard),
            ("WH-1000XM4", true, .overEar, .v1, .v1Legacy),
            ("WH-1000XM3", true, .overEar, .v1, .v1Legacy),
            ("WH-1000XM2", true, .overEar, .v1, .v1Legacy),
            ("MDR-1000X", true, .overEar, .v1, .v1Legacy),
            ("WH-XB900N", true, .overEar, .v1, .v1Legacy),
            ("WF-1000XM5", true, .earbuds, .v2, .v2Standard),
            ("WF-1000XM4", true, .earbuds, .v2, .v2Standard),
            ("LinkBuds S", true, .earbuds, .v2, .v2Standard),
            ("LinkBuds Fit", true, .earbuds, .v2, .v2Standard),
            ("LinkBuds Open", true, .earbuds, .v2, .v2Standard),
            ("LinkBuds", true, .earbuds, .v2, .v2Standard),
            ("WF-C710N", true, .earbuds, .v2, .v2Standard),
            ("WF-C700N", true, .earbuds, .v2, .v2Standard),
            ("WF-C510", true, .earbuds, .v2, .v2Standard),
            ("WF-C500", true, .earbuds, .v2, .v2Standard),
            ("WF-SP800N", true, .earbuds, .v2, .v2Standard),
            ("INZONE Buds", true, .earbuds, .v2, .v2Standard),
            ("WF-1000XM3", true, .earbuds, .v1, .v1Legacy),
            ("Pixel Buds Pro 2", true, .earbuds, .fastPair, .pixelBuds),
            ("AirPods Pro", false, .overEar, .v2, .v2Standard)
        ]

        for (name, supported, formFactor, proto, family) in cases {
            let result = SonyDevice.classify(deviceName: name)
            #expect(result.supported == supported)
            #expect(result.formFactor == formFactor)
            #expect(result.preferredProtocol == proto)
            #expect(result.modelFamily == family)
        }
    }

    @Test("BatteryState helpers handle single, dual, partial, empty, and charging states")
    func batteryStateHelpers() {
        var empty = BatteryState()
        #expect(empty.isEmpty)
        #expect(empty.lowestActiveLevel == nil)
        #expect(empty.isAnyCharging == false)
        #expect(empty.compactLabel == nil)
        #expect(empty.spokenSummary == nil)

        empty.caseCharging = true
        #expect(empty.isAnyCharging == false)

        var single = BatteryState()
        single.singleLevel = 82
        single.singleCharging = true
        #expect(single.lowestActiveLevel == 82)
        #expect(single.isAnyCharging == true)
        #expect(single.compactLabel == "82%")
        #expect(single.spokenSummary == "battery at 82 percent")

        var dual = BatteryState()
        dual.leftLevel = 70
        dual.rightLevel = 55
        dual.rightCharging = true
        dual.caseLevel = 90
        #expect(dual.lowestActiveLevel == 55)
        #expect(dual.isAnyCharging == true)
        #expect(dual.compactLabel == "55%")
        #expect(dual.spokenSummary == "battery left 70 percent, right 55 percent, case 90 percent")

        var leftOnly = BatteryState()
        leftOnly.leftLevel = 61
        leftOnly.leftCharging = true
        #expect(leftOnly.lowestActiveLevel == 61)
        #expect(leftOnly.isAnyCharging == true)
        #expect(leftOnly.compactLabel == "L 61%")

        var rightOnly = BatteryState()
        rightOnly.rightLevel = 44
        #expect(rightOnly.lowestActiveLevel == 44)
        #expect(rightOnly.isAnyCharging == false)
        #expect(rightOnly.compactLabel == "R 44%")
    }

    @Test("SonyDevice initializes with safe v1.5 defaults")
    func sonyDeviceSafeDefaults() {
        let device = SonyDevice(id: "AA:BB:CC:DD:EE:FF", name: "WH-1000XM6", formFactor: .overEar)
        #expect(device.speakToChatSensitivity == 0x01)
        #expect(device.batterySource == .none)
        #expect(device.controlChannelState == .disconnected)
        #expect(device.lastControlError == nil)
        #expect(device.lowBatteryNotified == false)
    }

    @Test("FastPairProtocol round-trips packets and resyncs past invalid groups and oversized lengths")
    func fastPairExtractAndResync() {
        let valid1 = FastPairProtocol.encode(
            group: FastPairProtocol.MessageGroup.deviceInformation.rawValue,
            code: FastPairProtocol.DeviceInfoCode.batteryUpdated.rawValue,
            data: [UInt8(0x80 | 75), 60, 90]
        )
        let valid2 = FastPairProtocol.encode(
            group: FastPairProtocol.MessageGroup.acknowledgement.rawValue,
            code: 0x01,
            data: []
        )

        var stream = Data([0x00, 0x42])
        stream.append(valid1)
        // Oversized header (length 0xF0F1 > 2048) followed by invalid group byte 0xF0 so resync lands on valid2.
        stream.append(contentsOf: [0x01, 0xF0, 0xF0, 0xF1])
        stream.append(valid2)
        let incomplete = Data([0x03, 0x03, 0x00, 0x03, 50])
        stream.append(incomplete)

        let packets = FastPairProtocol.extractPackets(from: &stream)
        #expect(packets.count == 2)
        #expect(packets[0] == FastPairProtocol.Packet(group: 0x03, code: 0x03, data: [UInt8(0x80 | 75), 60, 90]))
        #expect(packets[1] == FastPairProtocol.Packet(group: 0xFF, code: 0x01, data: []))
        #expect(stream == incomplete)
    }

    @Test("FastPairProtocol parses battery, minutes, active buds, ANC flags, firmware, and ring payloads")
    func fastPairParsersAndBuilders() {
        let batteryPacket = FastPairProtocol.Packet(
            group: FastPairProtocol.MessageGroup.deviceInformation.rawValue,
            code: FastPairProtocol.DeviceInfoCode.batteryUpdated.rawValue,
            data: [UInt8(0x80 | 75), 60, 0x7F]
        )
        #expect(
            FastPairProtocol.parse(batteryPacket)
                == .battery(left: 75, leftCharging: true, right: 60, rightCharging: false, cradle: nil, cradleCharging: false)
        )

        let chargingInvalid = FastPairProtocol.Packet(group: 0x03, code: 0x03, data: [0xFF, 0x7F, UInt8(0x80 | 50)])
        #expect(
            FastPairProtocol.parse(chargingInvalid)
                == .battery(left: nil, leftCharging: true, right: nil, rightCharging: false, cradle: 50, cradleCharging: true)
        )

        let minutes2Byte = FastPairProtocol.Packet(group: 0x03, code: 0x04, data: [0x01, 0x2C])
        #expect(FastPairProtocol.parse(minutes2Byte) == .remainingBatteryMinutes(300))
        let minutes1Byte = FastPairProtocol.Packet(group: 0x03, code: 0x04, data: [45])
        #expect(FastPairProtocol.parse(minutes1Byte) == .remainingBatteryMinutes(45))

        #expect(FastPairProtocol.parse(.init(group: 0x03, code: 0x06, data: [0x03])) == .activeComponents(leftActive: true, rightActive: true))
        #expect(FastPairProtocol.parse(.init(group: 0x03, code: 0x06, data: [0x02])) == .activeComponents(leftActive: true, rightActive: false))
        #expect(FastPairProtocol.parse(.init(group: 0x03, code: 0x06, data: [0x01])) == .activeComponents(leftActive: false, rightActive: true))
        #expect(FastPairProtocol.parse(.init(group: 0x03, code: 0x06, data: [0x00])) == .activeComponents(leftActive: false, rightActive: false))

        #expect(FastPairProtocol.parse(.init(group: 0x08, code: 0x13, data: [0x02, 0xA8, 0xA8, 0x08])) == .ancState(version: 0x02, uiToggles: 0xA8, settableToggles: 0xA8, mode: .noiseCanceling))
        #expect(FastPairProtocol.parse(.init(group: 0x08, code: 0x13, data: [0x02, 0xA8, 0xA8, 0x80])) == .ancState(version: 0x02, uiToggles: 0xA8, settableToggles: 0xA8, mode: .ambientSound))
        #expect(FastPairProtocol.parse(.init(group: 0x08, code: 0x13, data: [0x02, 0xA8, 0xA8, 0x40])) == .ancState(version: 0x02, uiToggles: 0xA8, settableToggles: 0xA8, mode: .ambientSound))
        #expect(FastPairProtocol.parse(.init(group: 0x08, code: 0x13, data: [0x02, 0xA8, 0xA8, 0x20])) == .ancState(version: 0x02, uiToggles: 0xA8, settableToggles: 0xA8, mode: .off))

        let fwPacket = FastPairProtocol.Packet(group: 0x03, code: 0x09, data: Array("2.1.4".utf8))
        #expect(FastPairProtocol.parse(fwPacket) == .firmwareVersion("2.1.4"))

        var stopBuf = FastPairProtocol.ringDevice(mask: 0x00)
        let stopPackets = FastPairProtocol.extractPackets(from: &stopBuf)
        #expect(stopPackets == [.init(group: 0x04, code: 0x01, data: [0x00])])

        var ringBuf = FastPairProtocol.ringDevice(mask: 0x03, timeoutSeconds: 45)
        let ringPackets = FastPairProtocol.extractPackets(from: &ringBuf)
        #expect(ringPackets == [.init(group: 0x04, code: 0x01, data: [0x03, 45])])
    }

    @Test("Derives accurate DeviceCapabilities across Sony families and Pixel Buds")
    func deviceCapabilitiesMatrix() {
        let xm6 = SonyDevice.capabilities(for: "WH-1000XM6", protocolVersion: .v2, modelFamily: .wh1000xm6)
        #expect(xm6 == DeviceCapabilities(
            supportsNoiseControl: true,
            supportsFocusOnVoice: true,
            supportsHeadphoneVolume: true,
            supportsEQ: false,
            supportsSpeakToChat: true,
            supportsDSEE: true
        ))

        let xm5 = SonyDevice.capabilities(for: "WH-1000XM5", protocolVersion: .v2, modelFamily: .v2Standard)
        #expect(xm5 == DeviceCapabilities(
            supportsNoiseControl: true,
            supportsFocusOnVoice: true,
            supportsHeadphoneVolume: true,
            supportsEQ: true,
            supportsSpeakToChat: true,
            supportsDSEE: true
        ))

        let ch520 = SonyDevice.capabilities(for: "WH-CH520", protocolVersion: .v2, modelFamily: .v2Standard)
        #expect(ch520.supportsNoiseControl == false)
        #expect(ch520.supportsFocusOnVoice == false)
        #expect(ch520.supportsSpeakToChat == false)
        #expect(ch520.supportsHeadphoneVolume == true)
        #expect(ch520.supportsEQ == true)
        #expect(ch520.supportsDSEE == true)

        let c500 = SonyDevice.capabilities(for: "WF-C500", protocolVersion: .v2, modelFamily: .v2Standard)
        #expect(c500.supportsNoiseControl == false)
        #expect(c500.supportsSpeakToChat == false)

        let ch720n = SonyDevice.capabilities(for: "WH-CH720N", protocolVersion: .v2, modelFamily: .v2Standard)
        #expect(ch720n.supportsNoiseControl == true)
        #expect(ch720n.supportsSpeakToChat == false)

        let xm4 = SonyDevice.capabilities(for: "WH-1000XM4", protocolVersion: .v1, modelFamily: .v1Legacy)
        #expect(xm4 == DeviceCapabilities(
            supportsNoiseControl: true,
            supportsFocusOnVoice: true,
            supportsHeadphoneVolume: false,
            supportsEQ: true,
            supportsSpeakToChat: false,
            supportsDSEE: true
        ))

        let pixel = SonyDevice.capabilities(for: "Pixel Buds Pro 2", protocolVersion: .fastPair, modelFamily: .pixelBuds)
        #expect(pixel == DeviceCapabilities(
            supportsNoiseControl: true,
            supportsFocusOnVoice: false,
            supportsHeadphoneVolume: false,
            supportsEQ: false,
            supportsSpeakToChat: false,
            supportsDSEE: false
        ))
    }

    @Test("LowBatteryEvaluator handles threshold, dedup, charging suppression, +5% hysteresis, and disabled state")
    func lowBatteryEvaluator() {
        // Trigger at threshold when not notified.
        let trigger = LowBatteryEvaluator.evaluate(level: 20, isAnyCharging: false, threshold: 20, alreadyNotified: false, enabled: true)
        #expect(trigger.shouldNotify == true && trigger.nextNotified == true)

        // Dedup while still below recovery band.
        let dedup = LowBatteryEvaluator.evaluate(level: 23, isAnyCharging: false, threshold: 20, alreadyNotified: true, enabled: true)
        #expect(dedup.shouldNotify == false && dedup.nextNotified == true)

        // Re-arm once battery reaches threshold + 5%.
        let rearmed = LowBatteryEvaluator.evaluate(level: 25, isAnyCharging: false, threshold: 20, alreadyNotified: true, enabled: true)
        #expect(rearmed.shouldNotify == false && rearmed.nextNotified == false)

        // Charging suppresses alert and resets notified flag.
        let charging = LowBatteryEvaluator.evaluate(level: 10, isAnyCharging: true, threshold: 20, alreadyNotified: true, enabled: true)
        #expect(charging.shouldNotify == false && charging.nextNotified == false)

        // Disabled never fires.
        let disabled = LowBatteryEvaluator.evaluate(level: 5, isAnyCharging: false, threshold: 20, alreadyNotified: false, enabled: false)
        #expect(disabled.shouldNotify == false && disabled.nextNotified == false)
    }

    @Test("AudioDeviceMatcher prioritizes Bluetooth MAC UID over name and avoids substring collisions")
    func audioDeviceMatcher() {
        // Renamed headset still matches by Bluetooth MAC in CoreAudio UID (priority 0).
        let uidMatch = AudioDeviceMatcher.matches(
            targetName: "Desk Headphones",
            targetBluetoothAddress: "AC:80:0A:12:34:56",
            candidateName: "Renamed Sony",
            candidateUID: "AC-80-0A-12-34-56:output"
        )
        #expect(uidMatch == 0)

        // Exact normalized name match (priority 1).
        let exactName = AudioDeviceMatcher.matches(
            targetName: "WH-1000XM6",
            targetBluetoothAddress: nil,
            candidateName: "  wh-1000xm6  ",
            candidateUID: "built-in-speaker"
        )
        #expect(exactName == 1)

        // Whole-phrase containment match (priority 2) for non-generic names.
        let phrase = AudioDeviceMatcher.matches(
            targetName: "Pixel Buds Pro 2",
            targetBluetoothAddress: nil,
            candidateName: "Saadh's Pixel Buds Pro 2",
            candidateUID: nil
        )
        #expect(phrase == 2)

        // Generic names must not trigger containment match.
        let generic = AudioDeviceMatcher.matches(
            targetName: "Pixel Buds",
            targetBluetoothAddress: nil,
            candidateName: "Pixel Buds Pro 2",
            candidateUID: "AA-BB-CC-DD-EE-FF:output"
        )
        #expect(generic == nil)
    }
}
