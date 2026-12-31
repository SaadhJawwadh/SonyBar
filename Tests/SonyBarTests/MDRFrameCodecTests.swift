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

    @Test("Rejects out-of-range escaped bytes to avoid UInt8 overflow traps")
    func decodeRejectsInvalidEscapeOverflow() {
        let overflowFrame = Data([0x3E, 0x0C, 0x00, 0x3D, 0xF5, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x3C])
        #expect(throws: MDRCodecError.invalidEscapeSequence) {
            _ = try MDRFrameCodec.decode(overflowFrame)
        }

        let belowRange = Data([0x3E, 0x0C, 0x00, 0x3D, 0x2B, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x3C])
        #expect(throws: MDRCodecError.invalidEscapeSequence) {
            _ = try MDRFrameCodec.decode(belowRange)
        }

        let aboveRange = Data([0x3E, 0x0C, 0x00, 0x3D, 0x2F, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x3C])
        #expect(throws: MDRCodecError.invalidEscapeSequence) {
            _ = try MDRFrameCodec.decode(aboveRange)
        }
    }

    @Test("Rejects truncated escape marker right before end delimiter")
    func decodeRejectsTruncatedEscape() {
        let raw = Data([0x3E, 0x0C, 0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x3D, 0x3C])
        #expect(throws: MDRCodecError.invalidEscapeSequence) {
            _ = try MDRFrameCodec.decode(raw)
        }
    }

    @Test("Recovers valid frame after double start markers while preserving escaped 0x3E")
    func extractFramesRecoversFromTruncatedPrefixes() throws {
        let valid = MDRFrame(dataType: .dataMDR, sequenceNumber: 1, payload: [0x68, 0x3E, 0x3D, 0x3C, 0x19])
        let encoded = MDRFrameCodec.encode(valid)

        var buffer = Data([0x99, 0x3E, 0x0C, 0x01, 0x3E, 0x3D])
        buffer.append(encoded)
        let trailingPartial = Data([0x3E, 0x0C, 0x00])
        buffer.append(trailingPartial)

        let extracted = MDRFrameCodec.extractFrames(from: &buffer)
        #expect(extracted.count == 1)
        #expect(extracted[0] == encoded)
        #expect(try MDRFrameCodec.decode(extracted[0]) == valid)
        #expect(buffer == trailingPartial)
    }

    @Test("Keeps incomplete trailing frame buffered")
    func extractFramesBuffersIncompleteFrame() {
        let valid = MDRFrame(dataType: .dataMDR, sequenceNumber: 0, payload: [0x22, 0x00])
        let partial = Data(MDRFrameCodec.encode(valid).dropLast())
        var buffer = partial

        let extracted = MDRFrameCodec.extractFrames(from: &buffer)
        #expect(extracted.isEmpty)
        #expect(buffer == partial)
    }

    @Test("Detects checksum mismatch")
    func decodeChecksumMismatch() {
        let body: [UInt8] = [0x0C, 0x00, 0x00, 0x00, 0x00, 0x02, 0x22, 0x00]
        // Expected checksum is 0x30; send 0x31 (neither byte needs escaping).
        let raw = Data([0x3E] + body + [0x31, 0x3C])
        #expect(throws: MDRCodecError.checksumMismatch(expected: 0x30, actual: 0x31)) {
            _ = try MDRFrameCodec.decode(raw)
        }
    }

    @Test("Detects length mismatch")
    func decodeLengthMismatch() {
        let body: [UInt8] = [0x0C, 0x00, 0x00, 0x00, 0x00, 0x05, 0x22, 0x00]
        let checksum = MDRFrameCodec.computeChecksum(body)
        let raw = Data([0x3E] + body + [checksum, 0x3C])
        #expect(throws: MDRCodecError.lengthMismatch(expected: 5, actual: 2)) {
            _ = try MDRFrameCodec.decode(raw)
        }
    }

    @Test("Rejects oversized payload length and oversized wire frames")
    func decodeRejectsOversizedFrames() {
        let body: [UInt8] = [0x0C, 0x00, 0x00, 0x01, 0x00, 0x01] // payloadLength = 65_537
        let checksum = MDRFrameCodec.computeChecksum(body)
        let forgedHeader = Data([0x3E] + body + [checksum, 0x3C])
        #expect(throws: MDRCodecError.frameTooLarge(65_537)) {
            _ = try MDRFrameCodec.decode(forgedHeader)
        }

        let maxWireLength = (MDRFrameCodec.maxPayloadLength + 7) * 2 + 2
        let hugeWire = Data([0x3E] + Array(repeating: UInt8(0x00), count: maxWireLength - 1) + [0x3C])
        #expect(throws: MDRCodecError.frameTooLarge(hugeWire.count)) {
            _ = try MDRFrameCodec.decode(hugeWire)
        }
    }

    @Test("Coalescing keys deduplicate setter commands per subtype and skip GET/init")
    func coalescingKeys() {
        let xm6Low = MDRCommands.setNCASM(mode: .ambientSound, ambientLevel: 5, focusOnVoice: false, modelFamily: .wh1000xm6)
        let xm6High = MDRCommands.setNCASM(mode: .ambientSound, ambientLevel: 15, focusOnVoice: true, modelFamily: .wh1000xm6)
        let v2Cmd = MDRCommands.setNCASM(mode: .ambientSound, ambientLevel: 15, focusOnVoice: false, modelFamily: .v2Standard)
        #expect(MDRCommands.coalescingKey(for: xm6Low) == 0x6819)
        #expect(MDRCommands.coalescingKey(for: xm6Low) == MDRCommands.coalescingKey(for: xm6High))
        #expect(MDRCommands.coalescingKey(for: v2Cmd) == 0x6817)
        #expect(MDRCommands.coalescingKey(for: xm6Low) != MDRCommands.coalescingKey(for: v2Cmd))

        #expect(MDRCommands.coalescingKey(for: MDRCommands.setVolume(5)) == MDRCommands.coalescingKey(for: MDRCommands.setVolume(20)))
        #expect(MDRCommands.coalescingKey(for: MDRCommands.setVolume(5)) == 0xA820)
        #expect(MDRCommands.coalescingKey(for: MDRCommands.setEQ(preset: .bright)) == MDRCommands.coalescingKey(for: MDRCommands.setEQ(preset: .bassBoost)))
        #expect(MDRCommands.coalescingKey(for: MDRCommands.setDSEE(enabled: true)) == MDRCommands.coalescingKey(for: MDRCommands.setDSEE(enabled: false)))

        let stcXM6 = MDRCommands.setSpeakToChat(enabled: true, modelFamily: .wh1000xm6)
        let stcV2 = MDRCommands.setSpeakToChat(enabled: false, modelFamily: .v2Standard)
        #expect(MDRCommands.coalescingKey(for: stcXM6) == 0xF802)
        #expect(MDRCommands.coalescingKey(for: stcV2) == 0xF80C)

        #expect(MDRCommands.coalescingKey(for: MDRCommands.initProtocolInfo()) == nil)
        #expect(MDRCommands.coalescingKey(for: MDRCommands.initSupportFunction()) == nil)
        #expect(MDRCommands.coalescingKey(for: MDRCommands.getBattery(type: .single, protocolVersion: .v2)) == nil)
        #expect(MDRCommands.coalescingKey(for: MDRCommands.getNCASM(modelFamily: .wh1000xm6)) == nil)
        #expect(MDRCommands.coalescingKey(for: MDRCommands.getVolume()) == nil)
        #expect(MDRCommands.coalescingKey(for: MDRCommands.getEQ()) == nil)
        #expect(MDRCommands.coalescingKey(for: MDRCommands.getDSEE()) == nil)
        #expect(MDRCommands.coalescingKey(for: MDRCommands.getSpeakToChat(modelFamily: .wh1000xm6)) == nil)
        #expect(MDRCommands.coalescingKey(for: []) == nil)
        #expect(MDRCommands.coalescingKey(for: [0x68]) == nil)
    }

    @Test("XM6, V2, and V1 NCASM build/parse round-trips plus V1 battery safety and Speak-to-Chat guard")
    func ncasmRoundTripsAndProtocolSafety() {
        func asRet(_ setPayload: [UInt8]) -> [UInt8] {
            var copy = setPayload
            copy[0] = MDRCommands.CommandID.ncasmRet.rawValue
            return copy
        }

        // XM6 (0x19)
        let xm6Amb = MDRCommands.setNCASM(mode: .ambientSound, ambientLevel: 14, focusOnVoice: true, modelFamily: .wh1000xm6)
        #expect(xm6Amb[1] == 0x19)
        #expect(MDRCommands.parse(payload: asRet(xm6Amb)) == .ncasm(mode: .ambientSound, ambientLevel: 14, focusOnVoice: true))
        let xm6ANC = MDRCommands.setNCASM(mode: .noiseCanceling, ambientLevel: 12, focusOnVoice: false, modelFamily: .wh1000xm6)
        #expect(MDRCommands.parse(payload: asRet(xm6ANC)) == .ncasm(mode: .noiseCanceling, ambientLevel: 1, focusOnVoice: false))
        let xm6Off = MDRCommands.setNCASM(mode: .off, ambientLevel: 12, focusOnVoice: false, modelFamily: .wh1000xm6)
        #expect(MDRCommands.parse(payload: asRet(xm6Off)) == .ncasm(mode: .off, ambientLevel: 1, focusOnVoice: false))

        // V2 (0x17)
        let v2Amb = MDRCommands.setNCASM(mode: .ambientSound, ambientLevel: 12, focusOnVoice: true, modelFamily: .v2Standard)
        #expect(v2Amb[1] == 0x17)
        #expect(MDRCommands.parse(payload: asRet(v2Amb)) == .ncasm(mode: .ambientSound, ambientLevel: 12, focusOnVoice: true))
        let v2ANC = MDRCommands.setNCASM(mode: .noiseCanceling, ambientLevel: 10, focusOnVoice: false, modelFamily: .v2Standard)
        #expect(MDRCommands.parse(payload: asRet(v2ANC)) == .ncasm(mode: .noiseCanceling, ambientLevel: 10, focusOnVoice: false))
        let v2Off = MDRCommands.setNCASM(mode: .off, ambientLevel: 10, focusOnVoice: false, modelFamily: .v2Standard)
        #expect(MDRCommands.parse(payload: asRet(v2Off)) == .ncasm(mode: .off, ambientLevel: 10, focusOnVoice: false))

        // V1 (0x02)
        let v1Amb = MDRCommands.setNCASM(mode: .ambientSound, ambientLevel: 8, focusOnVoice: true, modelFamily: .v1Legacy)
        #expect(v1Amb[1] == 0x02)
        #expect(MDRCommands.parse(payload: asRet(v1Amb)) == .ncasm(mode: .ambientSound, ambientLevel: 8, focusOnVoice: true))
        let v1ANC = MDRCommands.setNCASM(mode: .noiseCanceling, ambientLevel: 8, focusOnVoice: false, modelFamily: .v1Legacy)
        #expect(MDRCommands.parse(payload: asRet(v1ANC)) == .ncasm(mode: .noiseCanceling, ambientLevel: 1, focusOnVoice: false))
        let v1Off = MDRCommands.setNCASM(mode: .off, ambientLevel: 8, focusOnVoice: false, modelFamily: .v1Legacy)
        #expect(MDRCommands.parse(payload: asRet(v1Off)) == .ncasm(mode: .off, ambientLevel: 1, focusOnVoice: false))
        // Off-mode V1 ambient level clamps high byte safely to 20.
        #expect(MDRCommands.parse(payload: [0x67, 0x02, 0x00, 0x01, 0x00, 0x01, 0x00, 0xFF]) == .ncasm(mode: .off, ambientLevel: 20, focusOnVoice: false))

        // V1 battery safety: uses 0x10/0x11, never V2 0x22.
        #expect(MDRCommands.getBattery(type: .single, protocolVersion: .v1) == [0x10, 0x00])
        #expect(MDRCommands.getBattery(type: .leftRight, protocolVersion: .v1) == [0x10, 0x01])
        #expect(MDRCommands.getBattery(type: .cradle, protocolVersion: .v1) == [0x10, 0x02])
        #expect(MDRCommands.getBattery(type: .single, protocolVersion: .v2) == [0x22, 0x00])
        #expect(MDRCommands.parse(payload: [0x11, 0x00, 85, 0x01]) == .singleBattery(level: 85, charging: true))

        // Speak-to-Chat previewMode guard promotes sensitivity 0x00 to 0x01 on XM6.
        let guardedOn = MDRCommands.setSpeakToChat(enabled: true, modelFamily: .wh1000xm6, sensitivity: 0x00, timeout: 0x02)
        #expect(guardedOn == [0xF8, 0x02, 0x00, 0x01, 0x02])
        let v2OffStc = MDRCommands.setSpeakToChat(enabled: false, modelFamily: .v2Standard, sensitivity: 0x00, timeout: 0x02)
        #expect(v2OffStc == [0xF8, 0x0C, 0x01])
    }

    @Test("Parses connectRetProtocolInfo (0x01) safely")
    func parseProtocolInfo() {
        #expect(MDRCommands.parse(payload: [0x01, 0x00, 0x02, 0x01]) == .protocolInfo(major: 2, minor: 1))
        #expect(MDRCommands.parse(payload: [0x01, 0x00, 0x01]) == nil)
    }

    @Test("MDRTXQueue preserves FIFO, coalesces setters per subtype, skips GET/init, and evicts overflow")
    func mdrTXQueueBehavior() {
        var queue = MDRTXQueue(maxCount: 32)
        #expect(queue.isEmpty)

        #expect(queue.enqueue(dataType: .dataMDR, payload: MDRCommands.initProtocolInfo()) == 0)
        #expect(queue.enqueue(dataType: .dataMDR, payload: MDRCommands.setVolume(5)) == 0)
        #expect(queue.enqueue(dataType: .dataMDR, payload: MDRCommands.setNCASM(mode: .ambientSound, ambientLevel: 4, focusOnVoice: false, modelFamily: .wh1000xm6)) == 0)
        #expect(queue.enqueue(dataType: .dataMDR, payload: MDRCommands.setVolume(22)) == 0)
        #expect(queue.enqueue(dataType: .dataMDR, payload: MDRCommands.setNCASM(mode: .ambientSound, ambientLevel: 18, focusOnVoice: true, modelFamily: .wh1000xm6)) == 0)
        #expect(queue.enqueue(dataType: .dataMDR, payload: MDRCommands.getVolume()) == 0)
        #expect(queue.enqueue(dataType: .dataMDR, payload: MDRCommands.getVolume()) == 0)

        // Coalesced setVolume and setNCASM remain in original slots; both GET volume calls kept.
        #expect(queue.count == 5)
        #expect(queue.dequeue()?.1 == MDRCommands.initProtocolInfo())
        #expect(queue.dequeue()?.1 == MDRCommands.setVolume(22))
        #expect(queue.dequeue()?.1 == MDRCommands.setNCASM(mode: .ambientSound, ambientLevel: 18, focusOnVoice: true, modelFamily: .wh1000xm6))
        #expect(queue.dequeue()?.1 == MDRCommands.getVolume())
        #expect(queue.dequeue()?.1 == MDRCommands.getVolume())
        #expect(queue.dequeue() == nil)

        var smallQueue = MDRTXQueue(maxCount: 3)
        #expect(smallQueue.enqueue(dataType: .dataMDR, payload: [0x00, 0x01]) == 0)
        #expect(smallQueue.enqueue(dataType: .dataMDR, payload: [0x00, 0x02]) == 0)
        #expect(smallQueue.enqueue(dataType: .dataMDR, payload: [0x00, 0x03]) == 0)
        #expect(smallQueue.enqueue(dataType: .dataMDR, payload: [0x00, 0x04]) == 1)
        #expect(smallQueue.count == 3)
        #expect(smallQueue.dequeue()?.1 == [0x00, 0x02])
        #expect(smallQueue.dequeue()?.1 == [0x00, 0x03])
        #expect(smallQueue.dequeue()?.1 == [0x00, 0x04])
        smallQueue.removeAll()
        #expect(smallQueue.isEmpty)
    }
}
