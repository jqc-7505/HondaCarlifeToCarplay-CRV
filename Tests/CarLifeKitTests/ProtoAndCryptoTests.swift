import Foundation
@testable import CarLifeKit

enum ProtoAndCryptoTests {
    static func run() {
        Harness.test("writer and parser round trip") {
            let payload = CarLifeProtoWriter()
                .number(1, 1).number(2, 4)
                .text(4, "OpenXPlay").text(14, "XingGe")
                .number(20, 1).text(24, "4.0.0")
                .build()
            let parsed = try CarLifeProto.parse(payload)
            Harness.equal(parsed.number(1), 1)
            Harness.equal(parsed.number(2), 4)
            Harness.equal(parsed.text(4), "OpenXPlay")
            Harness.equal(parsed.text(14), "XingGe")
            Harness.equal(parsed.number(20), 1)
            Harness.equal(parsed.text(24), "4.0.0")
        }

        Harness.test("nested messages are reachable") {
            let inner = CarLifeProtoWriter().text(1, "CONTENT_ENCRYPTION").number(2, 1).build()
            let outer = CarLifeProtoWriter().number(1, 1).data(2, inner).build()
            let parsed = try CarLifeProto.parse(outer)
            Harness.equal(parsed.number(1), 1)
            let messages = parsed.messages(2)
            Harness.equal(messages.count, 1)
            Harness.equal(messages[0].text(1), "CONTENT_ENCRYPTION")
            Harness.equal(messages[0].number(2), 1)
        }

        Harness.test("unknown fields are skipped") {
            // field 3 varint, field 4 fixed64 (8 bytes), field 5 bytes,
            // field 6 fixed32 (4 bytes), field 1 varint.
            let bytes = Data([0x18, 0x2a, 0x21, 0, 0, 0, 0, 0, 0, 0, 0,
                              0x2a, 0x02, 0xaa, 0xbb, 0x35, 1, 2, 3, 4,
                              0x08, 0x07])
            let parsed = try CarLifeProto.parse(bytes)
            Harness.equal(parsed.number(1), 7)
            Harness.equal(parsed.number(3), 42)
            Harness.equal(parsed.number(4), nil)
        }

        Harness.test("truncated length-delimited field throws") {
            Harness.throwsError({ _ = try CarLifeProto.parse(Data([0x2a, 0x05, 0x01, 0x02])) },
                               "expected a malformed protobuf error")
        }

        Harness.test("authenticate matches an independent digest") {
            let info = CarLifeDeviceInfo(brand: "OpenXPlay", model: "Relay", sdk: "1")
            let answer = try CarLifeCrypto.authenticate(info: info, challenge: "2.0;abcdef")
            // Independently computed: MD5("CARLIFE" + "OpenXPlay" + "Relay" + "1" + "abcdef").
            Harness.equal(answer, "2d101ef9431fe980f9dd20993b954376")
            Harness.equal(answer.count, 32)
            Harness.expect(answer.allSatisfy { $0.isHexDigit }, "digest must be lowercase hex")
            // The digest must depend on every input component.
            let other = try CarLifeCrypto.authenticate(
                info: CarLifeDeviceInfo(brand: "OpenXPlay", model: "Other", sdk: "1"),
                challenge: "2.0;abcdef"
            )
            Harness.expect(answer != other, "model must change the digest")
        }

        Harness.test("authenticate rejects a wrong prefix") {
            let info = CarLifeDeviceInfo()
            Harness.throwsError({ _ = try CarLifeCrypto.authenticate(info: info, challenge: "3.0;x") },
                               "3.0 prefix must be rejected")
            Harness.throwsError({ _ = try CarLifeCrypto.authenticate(info: info, challenge: "2.0;") },
                               "empty tail must be rejected")
            Harness.throwsError({ _ = try CarLifeCrypto.authenticate(info: info, challenge: "2.0;;later") },
                               "empty second component is not a nonce")
        }

        Harness.test("v2 authentication ignores later semicolon components") {
            let info = CarLifeDeviceInfo(brand: "OpenXPlay", model: "Relay", sdk: "1")
            Harness.equal(try CarLifeCrypto.authenticate(info: info, challenge: "2.0;abcdef;ignored;more"),
                          "2d101ef9431fe980f9dd20993b954376")
        }

        Harness.test("v2 authentication matches independent modified UTF8 vector") {
            let info = CarLifeDeviceInfo(brand: "厂商\u{0}🚗", model: "型格", sdk: "1")
            Harness.equal(try CarLifeCrypto.authenticate(info: info, challenge: "2.0;随机🚗;ignored"),
                          "0048cbfc6c25b8d66a5fa0c5ba9a131d")
        }

        Harness.test("aes ecb round trip with pkcs7 padding") {
            let key = [UInt8](repeating: 0x2b, count: 16)
            let plain = Data("CarLife content encryption".utf8)
            let encrypted = try CarLifeAES.ecb(plain, key: key, encrypt: true)
            Harness.equal(encrypted.count % 16, 0)
            Harness.expect(encrypted.count > plain.count, "padding must grow the payload")
            Harness.expect(encrypted != plain, "ciphertext must differ from plaintext")
            let decrypted = try CarLifeAES.ecb(encrypted, key: key, encrypt: false)
            Harness.equal(decrypted, plain)
        }

        Harness.test("aes ecb is deterministic and pads a full block") {
            let key = [UInt8](repeating: 0x07, count: 16)
            let block = Data(repeating: 0x11, count: 16)
            let first = try CarLifeAES.ecb(block, key: key, encrypt: true)
            let second = try CarLifeAES.ecb(block, key: key, encrypt: true)
            Harness.equal(first, second)
            Harness.equal(first.count, 32)
        }

        Harness.test("aes ecb rejects a non-block-aligned ciphertext") {
            let key = [UInt8](repeating: 0x01, count: 16)
            Harness.throwsError({ _ = try CarLifeAES.ecb(Data(repeating: 0, count: 20), key: key, encrypt: false) },
                               "unaligned ciphertext must be rejected")
        }
    }
}
