import Foundation
@testable import CarLifeKit

enum USBAudioTests {
    final class Host: CarLifeSessionHost {
        func sessionDidNegotiateVideo(width: Int, height: Int, fps: Int, frameWidth: Int, frameHeight: Int) {}
        func sessionRequestsKeyframe() {}
        func sessionDidTouch(_ event: CarLifeTouchEvent) {}
        func sessionDidKey(_ key: CarLifeKey) {}
    }
    final class Channel: CarLifeChannel {
        let channel: Int; let isUsb = true; var sent: [CarLifeMessage] = []; var accepts = true
        init(_ channel: Int) { self.channel = channel }
        func write(_ m: CarLifeMessage) -> Bool { if accepts { sent.append(m) }; return accepts }
        func close() {}
    }
    private static func hex(_ s: String) -> Data {
        let a = Array(s); var d = Data()
        for i in stride(from: 0, to: a.count, by: 2) {
            d.append(UInt8(String(a[i...i+1]), radix: 16)!)
        }
        return d
    }
    static func session(enabled: Bool) -> (CarLifeSession, [Channel], Host) {
        let host = Host(); var config = CarLifeConfig()
        config.externalAccessoryProtocol = true; config.usbAudioEnabled = enabled
        let s = CarLifeSession(peer: "USB audio fixture", config: config,
            info: CarLifeDeviceInfo(), host: host, status: { _ in }, diagnostic: { _ in })
        let lanes = (1...6).map(Channel.init); lanes.forEach(s.attach)
        for (id, body) in [
            (98305, CarLifeProtoWriter().number(1, 2).number(2, 0).build()),
            (98311, CarLifeProtoWriter().number(1, 1280).number(2, 720).number(3, 30).build()),
            (98313, Data())
        ] { s.receive(CarLifeMessage(channel: 1, id: id, payload: body)) }
        return (s, lanes, host)
    }
    static func run() {
        Harness.test("default Bluetooth never sends USB audio or fake song metadata") {
            let (s, lanes, _) = session(enabled: false)
            Harness.expect(s.streaming, "fixture negotiated video")
            Harness.expect(!s.sendPCM(.music, data: Data(count: 4096)), "BT suppresses the USB lane")
            Harness.expect(!s.sendMediaMetadata(CarLifeMediaMetadata(title: "real title")),
                "BT metadata remains original")
            Harness.expect(lanes[2].sent.isEmpty, "no USB audio declarations on channel 3")
            Harness.expect(!lanes[0].sent.contains { $0.id == 0x1B || $0.id == 0x26 || $0.id == 0x35 },
                "no audio startup sequence on the control channel")
        }
        Harness.test("USB PCM handshake emits build142's six-frame startup sequence") {
            let (s, lanes, _) = session(enabled: true)
            let control = lanes[0].sent.filter { [0x1B, 0x26, 0x35].contains($0.id) }
            Harness.equal(control.count, 5)
            Harness.equal(control.map(\.id), [0x1B, 0x35, 0x1B, 0x1B, 0x26])
            Harness.equal(control[0].controlChannel, 3)
            Harness.equal(control[0].controlSubtype, 0)
            Harness.equal(control[1].controlChannel, 0)
            Harness.equal(control[1].controlSubtype, 0)
            Harness.equal(control[4].controlChannel, 3)
            Harness.equal(control[4].payload, hex("0801120408031001"))
            let initFrame = lanes[2].sent.first { $0.id == 0x30001 }!
            Harness.equal(initFrame.payload, hex("0880f70210021810"))
            Harness.equal(try CarLifeEAFraming.encode(control[0]),
                hex("0000000100000008000000000003001b"))
            Harness.equal(try CarLifeEAFraming.encode(initFrame),
                hex("00000003000000140000000800000000000300010880f70210021810"))
            Harness.expect(s.streaming, "startup sequence does not disturb video")
        }
        Harness.test("USB PCM sends one 4096-byte lane with timestamps and reinitializes") {
            let (s, lanes, _) = session(enabled: true)
            let channel = lanes[2]
            let before = channel.sent.count
            Harness.expect(s.sendPCM(.music, data: Data(repeating: 0x12, count: 4096), timestamp: 21),
                "first PCM packet")
            Harness.expect(s.sendPCM(.music, data: Data(count: 4096), timestamp: 42), "second PCM packet")
            Harness.equal(channel.sent.count, before + 3)
            let audio = Array(channel.sent.suffix(3))
            Harness.equal(audio.map(\.id), [0x30001, 0x30006, 0x30006])
            Harness.equal(audio[0].payload, hex("0880f70210021810"))
            Harness.equal(audio[1].timestamp, 21)
            Harness.expect(!s.sendPCM(.music, data: Data([1])), "reject incomplete sample block")
            s.stopPCM(.music); s.stopPCM(.music)
            Harness.equal(channel.sent.last?.id, 0x30002)
            let wire = try CarLifeEAFraming.encode(audio[1])
            Harness.equal(Data(wire.prefix(20)),
                hex("000000030000100c000010000000001500030006"))
            let decoded = try CarLifeUSBDecoder(format: .externalAccessory).append(wire)
            Harness.equal(decoded.first?.payload, audio[1].payload)
            Harness.equal(decoded.first?.timestamp, 21)
            Harness.expect(s.sendPCM(.music, data: Data(count: 4096), timestamp: 63), "resume reinitializes")
            Harness.equal(channel.sent.suffix(2).map(\.id), [0x30001, 0x30006])
        }
        Harness.test("USB metadata uses seconds and control channel zero") {
            let (s, lanes, _) = session(enabled: true)
            let value = CarLifeMediaMetadata(source: "fixture", title: "actual title",
                artist: "actual artist", identifier: "id-1", durationMS: 245_000)
            Harness.expect(s.sendMediaMetadata(value), "real metadata forwarded")
            let sent = lanes[0].sent.last!
            Harness.equal(sent.id, 0x35)
            Harness.equal(sent.controlChannel, 0)
            let parsed = try CarLifeProto.parse(sent.payload)
            Harness.equal(parsed.text(1), "fixture")
            Harness.equal(parsed.text(2), "actual title")
            Harness.equal(parsed.text(3), "actual artist")
            Harness.equal(parsed.number(6), 245)
        }
        Harness.test("USB lyric marquee slides the current title without changing artist") {
            var marquee = CarLifeLyricMarquee("一二三四五六", width: 3)
            Harness.equal(marquee.current, "一二三")
            marquee.advance(); Harness.equal(marquee.current, "二三四")
            marquee.advance(); Harness.equal(marquee.current, "三四五")
            marquee.advance(); Harness.equal(marquee.current, "四五六")
            marquee.advance(); Harness.equal(marquee.current, "一二三")
            Harness.equal(marquee.maxStart, 3)
            let short = CarLifeLyricMarquee("短歌词", width: 10)
            Harness.equal(short.current, "短歌词")
            Harness.equal(short.maxStart, 0)
            Harness.equal(CarLifeLyricMarquee("a\nb", width: 3).current, "a b")
            Harness.equal(CarLifeLyricMarquee("", width: 10).current, "")
        }
        Harness.test("PCM mixer boosts media, mixes prompts and saturates") {
            var mixer = CarLifePCMAccumulator()
            var media = Data()
            for _ in 0..<1024 {
                media.append(UInt8(0x10)); media.append(UInt8(0x27)) // 10000
                media.append(UInt8(0x10)); media.append(UInt8(0x27))
            }
            mixer.add(media, atFrame: 0, boost: true)
            var prompt = Data()
            for _ in 0..<1024 {
                prompt.append(UInt8(0xE8)); prompt.append(UInt8(0x03)) // 1000
                prompt.append(UInt8(0xE8)); prompt.append(UInt8(0x03))
            }
            mixer.add(prompt, atFrame: 0, boost: false)
            let packets = mixer.drain()
            Harness.equal(packets.count, 1)
            Harness.equal(packets[0].0.count, 4096)
            let first = Int16(bitPattern: UInt16(packets[0].0[0]) | UInt16(packets[0].0[1]) << 8)
            Harness.equal(first, 21000)
            Harness.equal(packets[0].1, 0)
            var loud = Data()
            for _ in 0..<1024 {
                loud.append(UInt8(0x00)); loud.append(UInt8(0x80)) // -32768
                loud.append(UInt8(0x00)); loud.append(UInt8(0x80))
            }
            mixer.add(loud, atFrame: 1024, boost: false)
            Harness.equal(mixer.drain().first?.0.count, 4096)
            let clipped = mixer.drain()
            Harness.expect(clipped.isEmpty, "no second packet until another full block")
        }
        Harness.test("PCM mixer pads a short final packet to 4096 bytes") {
            var mixer = CarLifePCMAccumulator()
            var short = Data()
            for _ in 0..<10 {
                short.append(UInt8(0x34)); short.append(UInt8(0x12))
                short.append(UInt8(0x34)); short.append(UInt8(0x12))
            }
            mixer.add(short, atFrame: 0)
            let finished = mixer.finish()
            Harness.equal(finished?.0.count, 4096)
            Harness.equal(finished?.1, 0)
            Harness.expect(mixer.finish() == nil, "finish clears the accumulator")
        }
    }
}
