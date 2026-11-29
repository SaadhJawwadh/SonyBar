import Foundation
import Testing
@testable import SonyBar

@Suite("Sony MDR & Fast Pair Codec Tests")
struct MDRFrameCodecTests {
    @Test("Encode and decode round-trip for simple battery query")
    func encodeDecodeRoundTripSimplePayload() throws {
        let frame = MDRFrame(dataType: .dataMDR, sequenceNumber: 0, payload: [0x22, 0x00])
        let encoded = MDRFrameCodec.encode(frame)
        #expect(encoded.first == MDRFrameCodec.startMarker)
        #expect(encoded.last == MDRFrameCodec.endMarker)
        let decoded = try MDRFrameCodec.decode(encoded)
        #expect(decoded == frame)
    }

    @Test("Byte-stuffing escapes 0x3C, 0x3D, and 0x3E cleanly")
    func encodeDecodeEscapesSpecialControlBytes() throws {
        let frame = MDRFrame(dataType: .dataMDR, sequenceNumber: 1, payload: [0x68, 0x3C, 0x3D, 0x3E, 0x19])
        let encoded = MDRFrameCodec.encode(frame)
        let inner = Array(encoded.dropFirst().dropLast())
        #expect(!inner.contains(0x3C))
        #expect(!inner.contains(0x3E))
        let decoded = try MDRFrameCodec.decode(encoded)
        #expect(decoded == frame)
    }

    @Test("Speak-to-Chat preserves mobile-app sensitivity and timeout with inverted boolean")
    func speakToChatPreservation() {
        let parsed = MDRCommands.parse(payload: [0xF7, 0x02, 0x00, 0x02, 0x03])
        #expect(parsed == .speakToChat(enabled: true, sensitivity: 0x02, timeout: 0x03))
        let offCmd = MDRCommands.setSpeakToChat(enabled: false, modelFamily: .wh1000xm6, sensitivity: 0x02, timeout: 0x03)
        #expect(offCmd == [0xF8, 0x02, 0x01, 0x02, 0x03])
    }

    @Test("Classifies WH-1000XM6, WF-1000XM6, and Pixel Buds accurately")
    func deviceClassification() {
        let wh6 = SonyDevice.classify(deviceName: "WH-1000XM6")
        #expect(wh6.supported && wh6.formFactor == .overEar && wh6.modelFamily == .wh1000xm6)
        let wf6 = SonyDevice.classify(deviceName: "WF-1000XM6")
        #expect(wf6.supported && wf6.formFactor == .earbuds && wf6.modelFamily == .wh1000xm6)
        let pb = SonyDevice.classify(deviceName: "Pixel Buds Pro")
        #expect(pb.supported && pb.formFactor == .earbuds && pb.modelFamily == .pixelBuds)
    }
}
