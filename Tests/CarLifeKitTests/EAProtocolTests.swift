import Foundation
@testable import CarLifeKit

/// Golden bytes derive from build-142 constructor + encode assembly, not our round-trip.
enum EAProtocolTests {
    private static func hex(_ s: String) -> Data {
        let a = Array(s); var d = Data()
        for i in stride(from: 0, to: a.count, by: 2) { d.append(UInt8(String(a[i...i+1]), radix: 16)!) }
        return d
    }
    private static func command(_ id: Int, _ body: Data = Data()) -> CarLifeMessage {
        CarLifeMessage(channel: 1, id: id, payload: body)
    }
    private static func fixture() -> (CarLifeSession, RecordingChannel, RecordingChannel, RecordingHost) {
        var config = CarLifeConfig(); config.externalAccessoryProtocol = true
        var info = CarLifeDeviceInfo(); info.model = "iPhone15,4"; info.systemVersion = "26.6.2"
        let host = RecordingHost()
        let session = CarLifeSession(peer: "EA fixture", config: config, info: info, host: host,
            status: { _ in }, diagnostic: { _ in }, clock: { 0 })
        let control = RecordingChannel(channel: 1, isUsb: true)
        let video = RecordingChannel(channel: 2, isUsb: true)
        session.attach(control); session.attach(video)
        return (session, control, video, host)
    }
    static func run() {
        Harness.test("EA MATCH matches independent build142 header and payload bytes") {
            let packet = try CarLifeEAFraming.encode(command(65538, hex("0801")))
            Harness.equal(packet, hex("000000010000000a00020002000100020801"))
            let foreground = try CarLifeEAFraming.encode(command(65563))
            Harness.equal(foreground, hex("0000000100000008000000030001001b"))
            let accepted = try CarLifeEAFraming.encode(command(65611, hex("0801")))
            Harness.equal(accepted, hex("000000010000000a000200020001004b0801"))
        }
        Harness.test("EA feature request uses type1 but subscriptions type3") {
            Harness.equal(try CarLifeEAFraming.encode(command(65617)), hex("00000001000000080000000100010051"))
            Harness.equal(try CarLifeEAFraming.encode(command(65604, hex("0800"))),
                          hex("000000010000000a00020003000100440800"))
        }
        Harness.test("EA reads HU_VERSION without equating inner metadata to outer lane") {
            let packet = hex("000000010000000c000400000001800108021000")
            for split in 0...packet.count {
                let decoder = CarLifeUSBDecoder(format: .externalAccessory)
                let frames = try decoder.append(Data(packet.prefix(split))) + decoder.append(Data(packet.dropFirst(split)))
                Harness.equal(frames.count, 1)
                Harness.equal(frames.first?.id, 98305)
                Harness.equal(frames.first?.payload, hex("08021000"))
            }
        }
        Harness.test("EA parses every startup response independent of metadata type") {
            let messages = [command(65538, hex("0801")), command(65540, hex("0a03694f53")), command(65563)]
            let packets = try messages.map(CarLifeEAFraming.encode)
            let decoder = CarLifeUSBDecoder(format: .externalAccessory)
            let decoded = try decoder.append(packets.reduce(Data(), +))
            Harness.equal(decoded.map(\.id), messages.map(\.id))
            Harness.equal(decoded.map(\.payload), messages.map(\.payload))
        }
        Harness.test("EA video keeps the 12 byte header and admits large IDR") {
            let payload = Data(repeating: 0x65, count: 70_000)
            let packet = try CarLifeEAFraming.encode(CarLifeMessage(channel: 2, id: 131073, payload: payload))
            Harness.equal(packet.count, 70_020)
            Harness.equal(Data(packet.prefix(20)), hex("000000020001117c000111700000000000020001"))
            let frames = try CarLifeUSBDecoder(format: .externalAccessory).append(packet)
            Harness.equal(frames.first?.payload, payload)
            Harness.equal(frames.first?.id, 131073)
            let heartbeat = try CarLifeEAFraming.encode(CarLifeMessage(channel: 2, id: 131074, payload: Data()))
            Harness.equal(heartbeat, hex("000000020000000c000000000000000000020002"))
        }
        Harness.test("EA rejects inconsistent lengths and oversized control bodies") {
            Harness.throwsError({ _ = try CarLifeUSBDecoder(format: .externalAccessory)
                .append(hex("000000010000000c000300000001800108021000")) }, "declared body must fit outer frame")
            Harness.throwsError({ _ = try CarLifeEAFraming.encode(command(65540, Data(repeating: 0, count: 65536))) },
                "u16 length cannot represent an oversized command")
        }
        Harness.test("EA codec does not change the TCP or Android encoder globally") {
            _ = try CarLifeEAFraming.encode(command(65538, hex("0801")))
            Harness.equal(try CarLifeFraming.encode(command(65538, hex("0801"))), hex("00020000000100020801"))
            let decoded = try CarLifeUSBDecoder().append(hex("000000010000000c000400000001800108021000"))
            Harness.equal(decoded.first?.id, 98305)
        }
        Harness.test("EA startup follows MATCH MD_INFO FOREGROUND and not Android screen-on") {
            let (session, control, _, _) = fixture()
            session.receive(command(98305, hex("08021000")))
            Harness.equal(control.sent.map(\.id), [65538, 65540, 65563])
            Harness.equal(control.sent[0].payload, hex("0801"), "iOS reference does not echo major in MATCH")
            let info = try CarLifeProto.parse(control.sent[1].payload)
            Harness.equal(info.text(1), "iOS"); Harness.equal(info.text(7), "iPhone")
            Harness.equal(info.text(14), "iPhone15,4"); Harness.equal(info.text(36), "26.6.2")
            Harness.equal(info.text(38), "TempMDToken123")
            session.receive(command(98305, hex("08021000")))
            Harness.equal(control.sent.map(\.id), [65538, 65540, 65563, 65538, 65540, 65563])
            Harness.equal(control.sent[1].payload, control.sent[4].payload, "retries reuse the same identity")
        }
        Harness.test("EA control sequence reaches real video with no Android auth ack") {
            let (session, control, video, host) = fixture()
            session.receive(command(98305, hex("08021000")))
            session.receive(command(98307))
            Harness.equal(Array(control.sent.dropFirst(3).map(\.id)), [65604, 65611, 65617, 65574, 65585])
            session.receive(command(98307))
            Harness.equal(control.sent.count, 8, "capability sequence is idempotent")
            session.receive(command(98311, CarLifeProtoWriter().number(1, 1280).number(2, 720).number(3, 30).build()))
            Harness.expect(session.authenticated, "EA's video init establishes the iOS session")
            Harness.equal(control.sent.last?.id, 65544)
            session.receive(command(98313))
            Harness.expect(session.streaming, "video start opens media gate")
            Harness.expect(session.video(hex("0000000165abcd")), "a real H264 AU can be forwarded")
            Harness.equal(video.sent.last?.id, 131073)
            Harness.equal(host.negotiated?.width, 1280)
            let count = control.sent.count
            session.receive(command(98305, hex("08021000")))
            Harness.equal(control.sent.count, count, "late version must not reset live video")
        }
        Harness.test("EA navigation subscription before VIDEO_INIT survives into streaming") {
            let (session, control, _, host) = fixture()
            session.receive(command(98305, hex("08021000")))
            let modules = CarLifeProtoWriter().number(1, 1).data(2, CarLifeProtoWriter().number(1, 0).build()).build()
            session.receive(command(98371, modules))
            Harness.equal(host.subscriptionRequests, [[.turnByTurn]])
            Harness.equal(control.sent.filter { $0.id == 65604 }.count, 1)
            session.receive(command(98373, modules))
            Harness.expect(session.streamsTurnByTurn, "early start subscription retained")
            Harness.equal(host.subscriptionChanges.count, 1)
            session.receive(command(98311, CarLifeProtoWriter().number(1, 1280).number(2, 720).build()))
            Harness.expect(session.authenticated, "video negotiated after metadata subscription")
            Harness.expect(session.streamsTurnByTurn, "navigation subscription is not reset by video init")
            let next = try CarLifeNextTurnInfo(action: .show, turn: .right, roadName: "测试路",
                totalDistance: 850, remainDistance: 200, time: 62)
            Harness.expect(session.sendNextTurn(next), "navigation mapping still writes to the EA link")
            let sent = control.sent.last!
            Harness.equal(sent.id, 65584)
            let parsed = try CarLifeProto.parse(sent.payload)
            Harness.equal(parsed.text(3), "测试路")
            Harness.equal(parsed.number(2), 3)
            let wire = try CarLifeEAFraming.encode(sent)
            Harness.equal(Array(wire[10..<16]), [0, 3, 0, 1, 0, 0x30])
        }
        Harness.test("EA feature reports do not start the wireless RSA encryption sequence") {
            let (session, control, _, _) = fixture()
            session.receive(command(98305, hex("08021000")))
            let features = CarLifeProtoWriter().number(1, 1).data(2,
                CarLifeProtoWriter().text(1, "CONTENT_ENCRYPTION").number(2, 1).build()).build()
            session.receive(command(98386, features))
            Harness.expect(!control.sent.contains { $0.id == 65642 }, "iPhone EA and wireless encryption stay separate")
        }
        Harness.test("EA path does not export static music info or USB audio packets") {
            let (session, control, video, _) = fixture()
            session.receive(command(98305, hex("08021000"))); session.receive(command(98307))
            session.tick()
            Harness.expect(!control.sent.contains { $0.id == 65589 }, "no fake music title overwrites Bluetooth lyrics")
            Harness.expect(!video.sent.contains { $0.channel == 3 }, "no USB music route is opened")
        }
    }
}
