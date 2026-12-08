import Foundation
@testable import CarLifeKit

/// Timing/byte fixtures derive from build142's tick/append assembly. No phone or car is mocked
/// into reporting success: these checks cover the protocol engine, not an actual HU display.
enum EAContinuityTests {
    private final class Clock { var now: Int64 = 0 }
    private final class Host: CarLifeSessionHost {
        var requests = 0
        func sessionDidNegotiateVideo(width: Int, height: Int, fps: Int, frameWidth: Int, frameHeight: Int) {}
        func sessionRequestsKeyframe() { requests += 1 }
        func sessionDidTouch(_ event: CarLifeTouchEvent) {}
        func sessionDidKey(_ key: CarLifeKey) {}
    }
    private final class Channel: CarLifeChannel {
        let channel: Int
        let isUsb: Bool
        var accepts = true
        var sent: [CarLifeMessage] = []
        init(_ n: Int, usb: Bool) { channel = n; isUsb = usb }
        func write(_ m: CarLifeMessage) -> Bool {
            guard accepts else { return false }; sent.append(m); return true
        }
        func close() {}
    }
    private final class Peer {
        let clock = Clock(), host = Host()
        let control: Channel, media: Channel
        let session: CarLifeSession
        init(ea: Bool = true) {
            control = Channel(1, usb: ea); media = Channel(2, usb: ea)
            var config = CarLifeConfig(); config.externalAccessoryProtocol = ea
            let clock = self.clock
            session = CarLifeSession(peer: "build142 fixture", config: config, info: CarLifeDeviceInfo(),
                host: host, status: { _ in }, diagnostic: { _ in }, clock: { clock.now })
            session.attach(control); session.attach(media)
            receive(98305, CarLifeProtoWriter().number(1, ea ? 2 : 1).number(2, 0).build())
        }
        func receive(_ id: Int, _ body: Data = Data()) {
            session.receive(CarLifeMessage(channel: 1, id: id, payload: body))
        }
        func start() {
            receive(98311, CarLifeProtoWriter().number(1, 1280).number(2, 720).number(3, 30).build())
            receive(98313)
        }
        func tick(_ now: Int64) { clock.now = now; session.tick() }
        var mediaTicks: Int { media.sent.filter { $0.id == 131074 }.count }
        var counters: [Int64] {
            control.sent.filter { $0.id == 0x10036 }.compactMap { try? CarLifeProto.parse($0.payload).number(1) }
        }
    }
    private static func hex(_ s: String) -> Data {
        let chars = Array(s)
        return Data(stride(from: 0, to: chars.count, by: 2).map { UInt8(String(chars[$0...$0+1]), radix: 16)! })
    }
    private static let idr = hex("0000000165abcd")
    private static let predicted = hex("0000000141abcd")
    private static let parameters = hex("00000167abcd00000168abcd")

    static func run() {
        Harness.test("build142 does not send media or progress keepalives before handshake completion") {
            let p = Peer(); p.tick(2_000_000_000)
            Harness.equal(p.mediaTicks, 0)
            Harness.equal(p.counters, [])
        }
        Harness.test("build142 dual one-second clocks are independent of continuous H264 writes") {
            let p = Peer(); p.start(); _ = p.session.video(idr)
            for n in 1...20 {
                p.clock.now = Int64(n) * 100_000_000
                _ = p.session.video(predicted); p.session.tick()
            }
            Harness.equal(p.mediaTicks, 2)
            Harness.equal(p.counters, [200, 400])
            p.session.tick()
            Harness.equal(p.mediaTicks, 2, "repeated tick at same time is not another heartbeat")
            Harness.equal(p.counters, [200, 400])
        }
        Harness.test("build142 progress heartbeat has exact type2 scope1 command36 bytes") {
            let m = CarLifeMessage(channel: 1, id: 0x10036, payload: hex("08c801"))
            Harness.equal(try CarLifeEAFraming.encode(m), hex("000000010000000b000300020001003608c801"))
        }
        Harness.test("build142 requests a fresh keyframe after two seconds even without a first frame") {
            let p = Peer(); p.start()
            let first = p.host.requests
            p.tick(1_999_999_999); Harness.equal(p.host.requests, first)
            p.tick(2_000_000_000); Harness.equal(p.host.requests, first + 1)
            p.tick(3_999_999_999); Harness.equal(p.host.requests, first + 1)
            p.tick(4_000_000_000); Harness.equal(p.host.requests, first + 2)
        }
        Harness.test("standard TCP retains its five-second refresh and no EA progress heartbeat") {
            let p = Peer(ea: false); p.start(); _ = p.session.video(idr)
            Harness.expect(p.session.streaming, "TCP fixture completed its legacy handshake")
            let first = p.host.requests
            p.tick(2_000_000_000); Harness.equal(p.host.requests, first)
            p.tick(5_000_000_000); Harness.equal(p.host.requests, first + 1)
            Harness.equal(p.counters, [])
        }
        Harness.test("EA initial dependent frames wait for IDR while SPS PPS can pass") {
            let p = Peer(); p.start()
            Harness.expect(!p.session.video(predicted), "P frame cannot establish a decoder")
            Harness.expect(p.session.video(parameters), "parameter sets can pass the startup gate")
            Harness.expect(!p.session.video(predicted), "SPS PPS alone do not clear IDR requirement")
            Harness.expect(p.session.video(idr), "IDR opens the prediction chain")
            Harness.expect(p.session.video(predicted), "normal P frames resume after IDR")
        }
        Harness.test("EA NAL scan accepts three-byte start codes and nonzero Data slice indices") {
            let p = Peer(); p.start()
            Harness.expect(!p.session.video(hex("000001")), "truncated start code does not open the gate")
            let data = hex("ffff00000165abcd").dropFirst(2)
            Harness.expect(p.session.video(data), "three-byte Annex B IDR in a sliced Data is detected")
        }
        Harness.test("EA video backpressure keeps the session alive and gates recovery until IDR") {
            let p = Peer(); p.start(); _ = p.session.video(idr)
            p.media.accepts = false
            Harness.expect(!p.session.video(predicted), "blocked transport rejects this AU")
            p.media.accepts = true
            p.clock.now = 499_999_999
            Harness.expect(!p.session.video(idr), "parameterless IDR observes 500ms drain pause")
            p.clock.now = 500_000_000
            Harness.expect(!p.session.video(predicted), "a lost dependency needs a recovery IDR")
            Harness.expect(p.session.video(idr), "IDR at pause boundary repairs the stream")
            Harness.expect(p.session.video(predicted), "prediction resumes after successful recovery")
            Harness.expect(p.session.isActive, "one blocked video write is not a disconnect")
        }
        Harness.test("EA parameter-set recovery bypasses drain pause like build142") {
            let p = Peer(); p.start(); _ = p.session.video(idr)
            p.media.accepts = false; _ = p.session.video(predicted)
            p.media.accepts = true
            Harness.expect(p.session.video(parameters + idr), "self-contained reset frame takes priority")
            p.clock.now = 500_000_000
            Harness.expect(p.session.video(predicted), "successful reset reopens the chain")
        }
        Harness.test("EA third consecutive rejected AU requests keyframe without a session reset") {
            let p = Peer(); p.start(); _ = p.session.video(idr)
            let first = p.host.requests; p.media.accepts = false
            for n in 0..<3 {
                p.clock.now = Int64(n) * 500_000_000
                _ = p.session.video(idr)
            }
            Harness.equal(p.host.requests, first + 1)
            Harness.expect(p.session.isActive && p.session.streaming, "backpressure preserves negotiated state")
        }
        Harness.test("EA queue leaves room for nondroppable control while video is saturated") {
            let q = CarLifeOutputQueue(limitBytes: 4096, format: .externalAccessory)
            let first = CarLifeMessage(channel: 2, id: 131073, payload: Data(repeating: 0x65, count: 3500))
            let next = CarLifeMessage(channel: 2, id: 131073, payload: Data(repeating: 0x41, count: 500))
            Harness.expect(try q.enqueue(first), "first AU fits")
            Harness.expect(try !q.enqueue(next), "video cannot consume control reserve")
            Harness.expect(try q.enqueue(CarLifeMessage(channel: 1, id: 0x10036, payload: hex("08c801"))),
                           "control heartbeat can still queue")
            Harness.expect(q.pendingBytes < q.limitBytes, "queue remains bounded")
            let tcp = CarLifeOutputQueue(limitBytes: 4096)
            Harness.expect(try tcp.enqueue(first) && tcp.enqueue(next), "standard queue policy unchanged")
        }
        Harness.test("EA keepalives continue when HU pauses video but not after close") {
            let p = Peer(); p.start(); _ = p.session.video(idr)
            p.receive(98314)
            Harness.expect(!p.session.video(predicted), "HU video stop is respected")
            p.tick(1_000_000_000)
            Harness.equal(p.mediaTicks, 1); Harness.equal(p.counters, [200])
            p.session.close()
            let count = p.control.sent.count + p.media.sent.count
            p.tick(4_000_000_000)
            Harness.equal(p.control.sent.count + p.media.sent.count, count)
        }
        Harness.test("EA new VIDEO_START waits for a new IDR rather than the old prediction chain") {
            let p = Peer(); p.start(); _ = p.session.video(idr)
            p.receive(98314); p.receive(98313)
            Harness.expect(!p.session.video(predicted), "new START resets the decode gate")
            Harness.expect(p.session.video(idr), "new IDR restarts video")
        }
        Harness.test("EA progress compatibility does not add static track titles or USB PCM route") {
            let p = Peer(); p.start(); _ = p.session.video(idr); p.tick(2_000_000_000)
            Harness.expect(!p.control.sent.contains { $0.id == 0x10035 }, "no fabricated track metadata")
            Harness.expect(!p.control.sent.contains { $0.channel == 3 || $0.channel == 4 }, "no USB audio payloads")
        }
    }
}
