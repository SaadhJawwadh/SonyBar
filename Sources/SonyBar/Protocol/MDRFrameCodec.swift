import Foundation

/// Sony MDR Binary Framing Codec (Protocol V1 & V2 over Bluetooth RFCOMM).
/// Wire format:
/// `[0x3E START] [escaped(DataType 1B | SeqNum 1B | PayloadLen 4B BE | Payload NB | Checksum 1B)] [0x3C END]`
public enum MDRDataType: UInt8, Sendable {
    case ack = 0x01
    case dataMDR = 0x0C
    case dataCommon = 0x0D
    case dataMDRNo2 = 0x0E
}

public struct MDRFrame: Equatable, Sendable {
    public let dataType: MDRDataType
    public let sequenceNumber: UInt8
    public let payload: [UInt8]

    public init(dataType: MDRDataType, sequenceNumber: UInt8, payload: [UInt8]) {
        self.dataType = dataType
        self.sequenceNumber = sequenceNumber
        self.payload = payload
    }
}

public enum MDRCodecError: Error, Equatable, Sendable {
    case frameTooShort, missingDelimiters, invalidEscapeSequence
    case invalidDataType(UInt8)
    case frameTooLarge(Int)
    case lengthMismatch(expected: Int, actual: Int)
    case checksumMismatch(expected: UInt8, actual: UInt8)
}

public enum MDRFrameCodec {
    public static let startMarker: UInt8 = 0x3E
    public static let endMarker: UInt8 = 0x3C
    public static let escapeMarker: UInt8 = 0x3D
    public static let escapeMask: UInt8 = 0x10
    public static let maxPayloadLength = 65_536
    private static let escapedByteRange: ClosedRange<UInt8> = 0x2C...0x2E

    public static let serviceUUIDv2 = "956C7B26-D49A-4BA8-B03F-B17D393CB6E2"
    public static let serviceUUIDv1 = "96CC203E-5068-46AD-B32D-E316F5E069BA"

    public static func encode(_ frame: MDRFrame) -> Data {
        let len = UInt32(frame.payload.count)
        var inner: [UInt8] = [
            frame.dataType.rawValue, frame.sequenceNumber,
            UInt8((len >> 24) & 0xFF), UInt8((len >> 16) & 0xFF),
            UInt8((len >> 8) & 0xFF), UInt8(len & 0xFF)
        ]
        inner.append(contentsOf: frame.payload)
        inner.append(computeChecksum(inner))

        var wire: [UInt8] = [startMarker]
        wire.reserveCapacity(inner.count + 8)
        for byte in inner {
            if byte == endMarker || byte == escapeMarker || byte == startMarker {
                wire.append(escapeMarker)
                wire.append(byte - escapeMask)
            } else {
                wire.append(byte)
            }
        }
        wire.append(endMarker)
        return Data(wire)
    }

    public static func decode(_ rawFrame: Data) throws -> MDRFrame {
        let bytes = [UInt8](rawFrame)
        guard bytes.count >= 9 else { throw MDRCodecError.frameTooShort }
        let maxWireLength = (maxPayloadLength + 7) * 2 + 2
        guard bytes.count <= maxWireLength else { throw MDRCodecError.frameTooLarge(bytes.count) }
        guard bytes.first == startMarker, bytes.last == endMarker else { throw MDRCodecError.missingDelimiters }

        var inner: [UInt8] = []
        inner.reserveCapacity(bytes.count - 2)
        var idx = 1
        let limit = bytes.count - 1
        while idx < limit {
            let b = bytes[idx]
            if b == escapeMarker {
                idx += 1
                guard idx < limit, escapedByteRange.contains(bytes[idx]) else {
                    throw MDRCodecError.invalidEscapeSequence
                }
                inner.append(bytes[idx] + escapeMask)
            } else {
                inner.append(b)
            }
            idx += 1
        }

        guard inner.count >= 7 else { throw MDRCodecError.frameTooShort }
        let receivedChecksum = inner[inner.count - 1]
        let body = Array(inner[0..<(inner.count - 1)])
        let expectedChecksum = computeChecksum(body)
        guard receivedChecksum == expectedChecksum else {
            throw MDRCodecError.checksumMismatch(expected: expectedChecksum, actual: receivedChecksum)
        }
        guard let dataType = MDRDataType(rawValue: body[0]) else { throw MDRCodecError.invalidDataType(body[0]) }
        let seq = body[1]
        let payloadLength = Int((UInt32(body[2]) << 24) | (UInt32(body[3]) << 16) | (UInt32(body[4]) << 8) | UInt32(body[5]))
        guard payloadLength <= maxPayloadLength else {
            throw MDRCodecError.frameTooLarge(payloadLength)
        }
        let payload = Array(body[6...])
        guard payload.count == payloadLength else {
            throw MDRCodecError.lengthMismatch(expected: payloadLength, actual: payload.count)
        }
        return MDRFrame(dataType: dataType, sequenceNumber: seq, payload: payload)
    }

    public static func computeChecksum(_ bytes: [UInt8]) -> UInt8 {
        var sum: UInt16 = 0
        for b in bytes { sum = (sum + UInt16(b)) & 0xFF }
        return UInt8(sum)
    }

    public static func extractFrames(from buffer: inout Data) -> [Data] {
        var frames: [Data] = []
        while let startIdx = buffer.firstIndex(of: startMarker) {
            if startIdx > buffer.startIndex { buffer.removeSubrange(buffer.startIndex..<startIdx) }
            let afterStart = buffer.index(after: buffer.startIndex)
            guard let endIdx = buffer[afterStart...].firstIndex(of: endMarker) else {
                if let nestedStart = buffer[afterStart...].lastIndex(of: startMarker) {
                    buffer.removeSubrange(buffer.startIndex..<nestedStart)
                }
                break
            }
            if let nestedStart = buffer[afterStart..<endIdx].lastIndex(of: startMarker) {
                buffer.removeSubrange(buffer.startIndex..<nestedStart)
                continue
            }
            frames.append(Data(buffer[buffer.startIndex...endIdx]))
            buffer.removeSubrange(buffer.startIndex...endIdx)
        }
        return frames
    }
}
