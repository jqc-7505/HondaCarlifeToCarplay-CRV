import Foundation
@testable import CarLifeKit

/// Feeds a fixed byte sequence to the framing reader.
final class ArrayReader: CarLifeInputStream {
    let bytes: [UInt8]
    private var offset = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    func read(_ buffer: inout [UInt8], offset: Int, count: Int) throws -> Int {
        let available = min(count, bytes.count - self.offset)
        guard available > 0 else { return 0 }
        for index in 0..<available { buffer[offset + index] = bytes[self.offset + index] }
        self.offset += available
        return available
    }
}

enum FramingTests {
    static func run() {
        Harness.test("header size follows channel") {
            Harness.equal(try CarLifeFraming.headerSize(channel: 1), 8)
            Harness.equal(try CarLifeFraming.headerSize(channel: 6), 8)
            Harness.equal(try CarLifeFraming.headerSize(channel: 2), 12)
            Harness.equal(try CarLifeFraming.headerSize(channel: 7), 12)
            Harness.throwsError({ _ = try CarLifeFraming.headerSize(channel: 0) }, "channel 0 is invalid")
            Harness.throwsError({ _ = try CarLifeFraming.headerSize(channel: 8) }, "channel 8 is invalid")
        }

        Harness.test("control channel uses a short header") {
            let message = CarLifeMessage(channel: 1, id: 65538, payload: Data([0x08, 0x01]))
            let encoded = try CarLifeFraming.encode(message)
            Harness.equal(encoded.count, 10)
            Harness.equal(Array(encoded.prefix(4)), [0x00, 0x02, 0x00, 0x00])
            // 65538 == 0x00010002.
            Harness.equal(Array(encoded[4..<8]), [0x00, 0x01, 0x00, 0x02])
        }

        Harness.test("media channel uses a long header") {
            let payload = Data(repeating: 0xab, count: 300)
            let encoded = try CarLifeFraming.encode(CarLifeMessage(channel: 2, id: 131073, payload: payload))
            Harness.equal(encoded.count, 312)
            Harness.equal(Array(encoded.prefix(4)), [0x00, 0x00, 0x01, 0x2c])
        }

        Harness.test("round trip through the reader") {
            let original = CarLifeMessage(
                channel: 2, id: 131073, payload: Data(repeating: 0x5a, count: 70000)
            )
            let encoded = try CarLifeFraming.encode(original)
            let reader = ArrayReader([UInt8](encoded))
            let decoded = try CarLifeFraming.read(reader, channel: 2)
            Harness.equal(decoded?.id, original.id)
            Harness.equal(decoded?.channel, 2)
            Harness.equal(decoded?.payload, original.payload)
        }

        Harness.test("clean EOF before the header returns nil") {
            let reader = ArrayReader([])
            Harness.equal(try CarLifeFraming.read(reader, channel: 1) == nil, true)
        }

        Harness.test("truncated payload throws") {
            let encoded = try CarLifeFraming.encode(
                CarLifeMessage(channel: 1, id: 65540, payload: Data(repeating: 1, count: 32))
            )
            let reader = ArrayReader([UInt8](encoded.prefix(24)))
            Harness.throwsError({ _ = try CarLifeFraming.read(reader, channel: 1) },
                               "a short payload must be rejected")
        }

        Harness.test("usb outer header is validated") {
            let inner = try CarLifeFraming.encode(
                CarLifeMessage(channel: 1, id: 65540, payload: Data([0x0a, 0x01, 0x41]))
            )
            var bytes: [UInt8] = [0, 0, 0, 1]
            let total = UInt32(inner.count)
            bytes += [UInt8(total >> 24), UInt8(total >> 16 & 0xff),
                      UInt8(total >> 8 & 0xff), UInt8(total & 0xff)]
            bytes += [UInt8](inner)
            let reader = ArrayReader(bytes)
            let decoded = try CarLifeFraming.readUsb(reader)
            Harness.equal(decoded?.channel, 1)
            Harness.equal(decoded?.id, 65540)
            Harness.equal(decoded?.payload, Data([0x0a, 0x01, 0x41]))
        }

        Harness.test("usb length mismatch throws") {
            let inner = try CarLifeFraming.encode(
                CarLifeMessage(channel: 1, id: 65540, payload: Data([0x0a, 0x01, 0x41]))
            )
            var bytes: [UInt8] = [0, 0, 0, 1]
            let wrong = UInt32(inner.count + 4)
            bytes += [UInt8(wrong >> 24), UInt8(wrong >> 16 & 0xff),
                      UInt8(wrong >> 8 & 0xff), UInt8(wrong & 0xff)]
            bytes += [UInt8](inner)
            let reader = ArrayReader(bytes)
            Harness.throwsError({ _ = try CarLifeFraming.readUsb(reader) },
                               "an inconsistent outer length must be rejected")
        }

        Harness.test("oversized control payload is rejected") {
            let message = CarLifeMessage(channel: 1, id: 1, payload: Data(repeating: 0, count: 65536))
            Harness.throwsError({ _ = try CarLifeFraming.encode(message) },
                               "a control payload above 65535 bytes must be rejected")
        }
    }
}
