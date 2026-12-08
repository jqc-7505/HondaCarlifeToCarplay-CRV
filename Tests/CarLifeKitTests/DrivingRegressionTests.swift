import Foundation
@testable import CarLifeKit

#if ORIGINAL_V092
// The baseline has no activity/migration APIs. These shims express their absence:
// the old model never published NAV_START or migrated background=false.
extension CarLifeSession { func setNavigationActive(_ active: Bool) {} }
enum CarLifeDrivingPolicy {
    static let backgroundMigrationKey = "background.driving.v093"
    static func backgroundEnabled(in defaults: UserDefaults) -> Bool { defaults.bool(forKey: "backgroundEnabled") }
}
#endif

enum DrivingRegressionTests {
    private final class Delegate: CarLifeServerDelegate {
        var requests = 0, changes = 0
        func serverDidUpdate(status: CarLifeStatus) {}
        func serverDidLog(_ line: String) {}
        func serverDidNegotiate(width: Int, height: Int, fps: Int, frameWidth: Int, frameHeight: Int) {}
        func serverDidTouch(_ event: CarLifeTouchEvent) {}
        func serverDidKey(_ key: CarLifeKey) {}
        func serverRequestsKeyframe() {}
        func serverDidUpdateDiscovery(_ progress: CarLifeDiscoveryProgress) {}
        func serverDidRequestDataSubscription(_ modules: [CarLifeDataModule]) { requests += 1 }
        func serverDidChangeDataSubscription(started: Bool, modules: [CarLifeDataModule]) { changes += 1 }
    }
    private final class Host: CarLifeSessionHost {
        func sessionDidNegotiateVideo(width: Int, height: Int, fps: Int, frameWidth: Int, frameHeight: Int) {}
        func sessionRequestsKeyframe() {}
        func sessionDidTouch(_ event: CarLifeTouchEvent) {}
        func sessionDidKey(_ key: CarLifeKey) {}
    }
    private final class Channel: CarLifeChannel {
        let channel: Int; let isUsb = true
        var sent: [CarLifeMessage] = []
        init(_ n: Int) { channel = n }
        func write(_ m: CarLifeMessage) -> Bool { sent.append(m); return true }
        func close() {}
    }
    private final class Peer {
        let host = Host(), control = Channel(1), video = Channel(2)
        let session: CarLifeSession
        init() {
            var config = CarLifeConfig(); config.externalAccessoryProtocol = true
            session = CarLifeSession(peer: "Honda replay", config: config, info: CarLifeDeviceInfo(),
                host: host, status: { _ in }, diagnostic: { _ in }, clock: { 0 })
            session.attach(control); session.attach(video)
        }
        func receive(_ id: Int, _ data: Data = Data()) {
            session.receive(CarLifeMessage(channel: 1, id: id, payload: data))
        }
        func version() { receive(98305, CarLifeProtoWriter().number(1, 2).number(2, 0).build()) }
        func start() {
            receive(98311, CarLifeProtoWriter().number(1, 1024).number(2, 768).number(3, 30).build())
            receive(98313)
        }
        var moduleStatuses: [Int64] {
            control.sent.filter { $0.id == 65574 }.flatMap { message -> [Int64] in
                guard let p = try? CarLifeProto.parse(message.payload) else { return [] }
                return p.messages(2).filter { $0.number(1) == 2 }.compactMap { $0.number(2) }
            }
        }
        let subscription = CarLifeProtoWriter().number(1, 1).data(2,
            CarLifeProtoWriter().number(1, 0).build()).build()
    }
    private final class Output: CarLifeByteOutput {
        var hasSpaceAvailable = true
        var bytes = Data(), writes: [Int] = []
        func write(_ buffer: UnsafePointer<UInt8>, maxLength: Int) -> Int {
            writes.append(maxLength); bytes.append(buffer, count: maxLength); return maxLength
        }
    }
    static func run() {
        Harness.test("navigation delegate callbacks dynamically dispatch through the protocol type") {
            let object = Delegate(), delegate: CarLifeServerDelegate = object
            delegate.serverDidRequestDataSubscription([.turnByTurn])
            delegate.serverDidChangeDataSubscription(started: true, modules: [.turnByTurn])
            Harness.equal(object.requests, 1, "extension-only method used to silently call the no-op")
            Harness.equal(object.changes, 1, "START must reach the real forwarding observer")
        }
        Harness.test("Honda 1024x768 announcement receives fixed 1280x720 iOS stream dimensions") {
            let p = Peer(); p.version(); p.start()
            Harness.equal(p.session.width, 1280); Harness.equal(p.session.height, 720)
            let reply = try CarLifeProto.parse(p.control.sent.first { $0.id == 65544 }!.payload)
            Harness.equal(reply.number(1), 1280); Harness.equal(reply.number(2), 720)
        }
        Harness.test("real route announces NAV_START before HU starts the HUD subscription") {
            let p = Peer(); p.version(); p.receive(98371, p.subscription)
            p.session.setNavigationActive(true)
            Harness.equal(p.moduleStatuses.last, 1)
            Harness.expect(!p.session.streamsTurnByTurn, "module announcement does not invent HU START")
            let next = try CarLifeNextTurnInfo(action: .show, turn: .right, roadName: "测试路", totalDistance: 850, remainDistance: 200, time: 0)
            p.start()
            Harness.expect(!p.session.sendNextTurn(next), "never send before HU START")
            p.receive(98373, p.subscription)
            Harness.expect(p.session.sendNextTurn(next), "HU START opens the forwarder")
            p.receive(98374, p.subscription)
            Harness.expect(!p.session.sendNextTurn(next), "HU STOP is still respected")
            Harness.equal(p.moduleStatuses.last, 1, "HU data stop must not pretend the phone route ended")
            p.session.setNavigationActive(false)
            Harness.equal(p.moduleStatuses.last, 2, "actual route end publishes NAV_STOP")
        }
        Harness.test("a route active before USB reconnect is not overwritten by idle capabilities") {
            let p = Peer(); p.session.setNavigationActive(true); p.version(); p.receive(98307)
            Harness.expect(!p.moduleStatuses.isEmpty, "route state survives until version negotiation")
            Harness.expect(p.moduleStatuses.allSatisfy { $0 == 1 }, "capabilities cannot reset real navigation to idle")
        }
        Harness.test("EA large access unit yields after at most one 8192-byte write") {
            let q = CarLifeOutputQueue(format: .externalAccessory), out = Output()
            let packet = CarLifeMessage(channel: 2, id: 131073, payload: Data(repeating: 0x65, count: 70_000))
            var completed = 0
            Harness.expect(try q.enqueue(packet, completion: { completed += 1 }), "large IDR accepted")
            let first = try q.drain(to: out, maxChunks: 1)
            Harness.expect(first <= 8192, "one drain cannot monopolise the run loop")
            Harness.equal(completed, 0, "completion waits for every byte")
            var turns = 1
            while !q.isEmpty, turns < 30 { _ = try q.drain(to: out, maxChunks: 1); turns += 1 }
            Harness.expect(q.isEmpty, "short turns eventually drain the packet")
            Harness.equal(completed, 1)
            Harness.equal(out.bytes, try CarLifeEAFraming.encode(packet), "no byte lost or interleaved")
            Harness.expect(out.writes.allSatisfy { $0 <= 8192 }, "every EA write is bounded")
        }
        Harness.test("background migration repairs saved false once and preserves later choices") {
            let name = "xingge.tests.background." + UUID().uuidString
            let defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            defaults.set(false, forKey: "backgroundEnabled")
            Harness.expect(CarLifeDrivingPolicy.backgroundEnabled(in: defaults), "old default false is migrated")
            Harness.expect(defaults.bool(forKey: CarLifeDrivingPolicy.backgroundMigrationKey), "migration is persisted")
            defaults.set(false, forKey: "backgroundEnabled")
            Harness.expect(!CarLifeDrivingPolicy.backgroundEnabled(in: defaults), "explicit later choice is preserved")
        }
    }
}
