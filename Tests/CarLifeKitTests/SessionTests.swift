import Foundation
@testable import CarLifeKit

/// Records what the session asks its host to do.
final class RecordingHost: CarLifeSessionHost {
    var negotiated: (width: Int, height: Int, fps: Int, frameWidth: Int, frameHeight: Int)?
    var keyframeRequests = 0
    var touches: [CarLifeTouchEvent] = []
    var keys: [CarLifeKey] = []
    var features: [[CarLifeReceiverFeature]] = []
    var subscriptionRequests: [[CarLifeDataModule]] = []
    var subscriptionChanges: [(started: Bool, modules: [CarLifeDataModule])] = []

    func sessionDidNegotiateVideo(
        width: Int, height: Int, fps: Int, frameWidth: Int, frameHeight: Int
    ) {
        negotiated = (width, height, fps, frameWidth, frameHeight)
    }

    func sessionRequestsKeyframe() { keyframeRequests += 1 }
    func sessionDidTouch(_ event: CarLifeTouchEvent) { touches.append(event) }
    func sessionDidReceiveFeatures(_ report: [CarLifeReceiverFeature]) { features.append(report) }
    func sessionDidKey(_ key: CarLifeKey) { keys.append(key) }
    func sessionDidRequestDataSubscription(_ modules: [CarLifeDataModule]) {
        subscriptionRequests.append(modules)
    }
    func sessionDidChangeDataSubscription(started: Bool, modules: [CarLifeDataModule]) {
        subscriptionChanges.append((started, modules))
    }
}

/// Captures every message the session writes, in order.
final class RecordingChannel: CarLifeChannel {
    let channel: Int
    var isUsb: Bool
    var sent: [CarLifeMessage] = []
    var closed = false
    var acceptsWrites = true
    var refusedIDs: Set<Int> = []

    init(channel: Int, isUsb: Bool = false) {
        self.channel = channel
        self.isUsb = isUsb
    }

    func write(_ message: CarLifeMessage) -> Bool {
        guard acceptsWrites, !refusedIDs.contains(message.id) else { return false }
        sent.append(message); return true
    }
    func close() { closed = true }
}

/// The `CONNECT_TYPE` value inside message 65617, or nil when the message is absent.
private func connectType(in sent: [CarLifeMessage]) -> Int64? {
    guard let message = sent.first(where: { $0.id == 65617 }) else { return nil }
    guard let payload = try? CarLifeProto.parse(message.payload) else { return nil }
    for entry in payload.messages(2) where entry.text(1) == "CONNECT_TYPE" {
        return entry.number(2)
    }
    return nil
}

/// Collects status callbacks; a reference type so the test sees later mutations.
final class StatusCollector {
    var values: [CarLifeStatus] = []
}

/// Collects diagnostic lines, so a rate-limited refusal can be counted rather than assumed.
final class DiagnosticCollector {
    var lines: [String] = []
}

enum SessionTests {
    private static func makeSession(
        host: RecordingHost = RecordingHost(),
        config: CarLifeConfig = CarLifeConfig(),
        sourceFormat: @escaping () -> (width: Int, height: Int)? = { nil },
        clock: @escaping () -> Int64 = { 0 }
    ) -> (CarLifeSession, RecordingHost, StatusCollector, DiagnosticCollector) {
        let statuses = StatusCollector()
        let diagnostics = DiagnosticCollector()
        let session = CarLifeSession(
            peer: "192.168.1.9",
            config: config,
            info: CarLifeDeviceInfo(),
            host: host,
            status: { statuses.values.append($0) },
            diagnostic: { diagnostics.lines.append($0) },
            sourceFormat: sourceFormat,
            clock: clock
        )
        return (session, host, statuses, diagnostics)
    }

    private static func versionMessage(major: Int64) -> CarLifeMessage {
        CarLifeMessage(
            channel: 1, id: 98305,
            payload: CarLifeProtoWriter().number(1, major).number(2, 0).build()
        )
    }

    private static func negotiate(width: Int, height: Int, fps: Int = 0) -> CarLifeMessage {
        var writer = CarLifeProtoWriter().number(1, Int64(width)).number(2, Int64(height))
        if fps > 0 { writer = writer.number(3, Int64(fps)) }
        return CarLifeMessage(channel: 1, id: 98311, payload: writer.build())
    }

    /// Drives the real handshake order so the session reaches `authenticated`.
    private static func establish(_ session: CarLifeSession) {
        session.receive(versionMessage(major: 3))
        session.receive(CarLifeMessage(channel: 1, id: 98343, payload: Data()))
        session.receive(CarLifeMessage(
            channel: 1, id: 98376,
            payload: CarLifeProtoWriter().text(1, "2.0;abc").build()
        ))
        session.receive(CarLifeMessage(
            channel: 1, id: 98378,
            payload: CarLifeProtoWriter().number(1, 1).build()
        ))
        session.receive(CarLifeMessage(channel: 1, id: 98380, payload: Data()))
    }

    /// A subscribe/start/stop payload requesting the given modules.
    private static func moduleList(_ modules: [CarLifeDataModule]) -> Data {
        var writer = CarLifeProtoWriter().number(1, Int64(modules.count))
        for module in modules {
            writer = writer.data(2, CarLifeProtoWriter().number(1, Int64(module.rawValue)).build())
        }
        return writer.build()
    }

    static func run() {
        Harness.test("a USB session announces CONNECT_TYPE 2") {
            let (session, _, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1, isUsb: true)
            session.attach(channel)
            session.receive(versionMessage(major: 3))
            session.receive(CarLifeMessage(channel: 1, id: 98343, payload: Data()))
            session.receive(CarLifeMessage(
                channel: 1, id: 98376,
                payload: CarLifeProtoWriter().text(1, "2.0;abc").build()
            ))
            session.receive(CarLifeMessage(
                channel: 1, id: 98378,
                payload: CarLifeProtoWriter().number(1, 1).build()
            ))
            session.receive(CarLifeMessage(channel: 1, id: 98380, payload: Data()))
            Harness.equal(connectType(in: channel.sent), 2, "USB must not claim Wi-Fi")
        }

        Harness.test("a TCP session announces CONNECT_TYPE 5") {
            let (session, _, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1, isUsb: false)
            session.attach(channel)
            session.receive(versionMessage(major: 3))
            session.receive(CarLifeMessage(channel: 1, id: 98343, payload: Data()))
            session.receive(CarLifeMessage(
                channel: 1, id: 98376,
                payload: CarLifeProtoWriter().text(1, "2.0;abc").build()
            ))
            session.receive(CarLifeMessage(
                channel: 1, id: 98378,
                payload: CarLifeProtoWriter().number(1, 1).build()
            ))
            session.receive(CarLifeMessage(channel: 1, id: 98380, payload: Data()))
            Harness.equal(connectType(in: channel.sent), 5, "Wi-Fi keeps the original value")
        }

        Harness.test("encoder info echoes the channel the receiver negotiated on") {
            let (session, _, _, _) = makeSession()
            let control = RecordingChannel(channel: 1, isUsb: true)
            let video = RecordingChannel(channel: 2, isUsb: true)
            session.attach(control)
            session.attach(video)
            session.receive(versionMessage(major: 3))
            session.receive(CarLifeMessage(channel: 1, id: 98343, payload: Data()))
            session.receive(CarLifeMessage(
                channel: 1, id: 98376,
                payload: CarLifeProtoWriter().text(1, "2.0;abc").build()
            ))
            session.receive(CarLifeMessage(
                channel: 1, id: 98378,
                payload: CarLifeProtoWriter().number(1, 1).build()
            ))
            session.receive(CarLifeMessage(channel: 1, id: 98380, payload: Data()))
            session.receive(CarLifeMessage(
                channel: 2, id: 98311,
                payload: CarLifeProtoWriter().number(1, 1280).number(2, 720).build()
            ))
            let encoder = video.sent.first { $0.id == 65544 } ?? control.sent.first { $0.id == 65544 }
            Harness.equal(encoder?.channel, 2, "the outer header echoes the negotiated channel")
        }

        Harness.test("a USB session counts every attached channel as the accessory stream") {
            let (session, _, _, _) = makeSession()
            for channel in 1...7 {
                session.attach(RecordingChannel(channel: channel, isUsb: true))
            }
            session.receive(versionMessage(major: 3))
            session.receive(CarLifeMessage(channel: 1, id: 98343, payload: Data()))
            session.receive(CarLifeMessage(
                channel: 1, id: 98376,
                payload: CarLifeProtoWriter().text(1, "2.0;abc").build()
            ))
            session.receive(CarLifeMessage(
                channel: 1, id: 98378,
                payload: CarLifeProtoWriter().number(1, 1).build()
            ))
            session.receive(CarLifeMessage(channel: 1, id: 98380, payload: Data()))
            let established = session.channelsWithUsb
            Harness.equal(established, 7, "all seven channels ride the one stream")
        }

        Harness.test("version reply contains only matchStatus") {
            let (session, _, statuses, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            session.receive(versionMessage(major: 3))
            Harness.equal(statuses.values.last?.state, .connected)
            Harness.equal(channel.sent.count, 1)
            Harness.equal(channel.sent[0].id, 65538)
            let payload = try CarLifeProto.parse(channel.sent[0].payload)
            Harness.equal(payload.number(1), 1, "matchStatus must be PROTOCOL_VERSION_MATCH")
            // Field 2 echoes the announced major. The Honda-native reader validates both
            // fields (NativeSessionProtocol.java:14 `requireInts(f,1,2)`), and the phone-side
            // reference sends the same pair (CarlifeSession.kt:177).
            Harness.equal(payload.number(2), 3, "the announced major is echoed back")
            Harness.equal(channel.sent[0].payload.count, 4, "two varint fields encode as four bytes")
        }

        Harness.test("an unlisted major is answered instead of refused") {
            // A 2024 Integra's Honda China Display Audio 3 announces major 2. Refusing it made the
            // head unit resend 98305 every three seconds until the 30 s handshake timeout.
            for major in [Int64(2), 9] {
                let (session, _, statuses, _) = makeSession()
                let channel = RecordingChannel(channel: 1)
                session.attach(channel)
                session.receive(versionMessage(major: major))
                Harness.equal(statuses.values.last?.state, .connected, "major \(major) accepted")
                Harness.equal(channel.sent.count, 1, "major \(major) answered once")
                Harness.equal(channel.sent[0].id, 65538)
                let payload = try CarLifeProto.parse(channel.sent[0].payload)
                Harness.equal(payload.number(1), 1, "matchStatus is always PROTOCOL_VERSION_MATCH")
                Harness.equal(payload.number(2), major, "major \(major) is echoed back")
            }
        }

        Harness.test("a refused version is still reported when the major is absent") {
            let (session, _, _, _) = makeSession()
            session.attach(RecordingChannel(channel: 1))
            session.receive(CarLifeMessage(channel: 1, id: 98305, payload: Data()))
            Harness.equal(session.authenticated, false)
        }

        Harness.test("major 1 keeps the legacy profile that never challenges") {
            let (session, _, _, _) = makeSession()
            session.attach(RecordingChannel(channel: 1))
            session.receive(versionMessage(major: 1))
            Harness.equal(CarLifeReceiverProfile.of(major: 1), .legacy)
            Harness.equal(CarLifeReceiverProfile.of(major: 2), .current)
            Harness.equal(CarLifeReceiverProfile.of(major: 3), .current)
            Harness.expect(CarLifeReceiverProfile.of(major: 2)?.challenges == true, "major 2 may challenge")
        }

        Harness.test("a resent version after a match is suppressed, not an error") {
            let (session, _, statuses, diagnostics) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            session.receive(versionMessage(major: 2))
            Harness.equal(channel.sent.count, 1, "first version answered once")
            session.receive(versionMessage(major: 2))
            session.receive(versionMessage(major: 2))
            // A repeated HU_VERSION is the head unit re-announcing a version it already
            // negotiated. The Honda-verified native reference logs `version_repeat` and sends
            // no second MATCH (Carlife_on_box tools/boot_native MdMain.java:741-742).
            Harness.equal(channel.sent.count, 1, "a resend is never answered again")
            Harness.equal(channel.sent.last?.id, 65538)
            Harness.equal(channel.sent.last?.payload, Data([8, 1, 16, 2]),
                          "the one MATCH carries matchStatus and the echoed major")
            Harness.equal(statuses.values.last?.state, .connected, "state stays connected")
            Harness.expect(diagnostics.lines.contains { $0.contains("version_repeat") },
                           "the resend is recorded as suppressed")
            Harness.expect(diagnostics.lines.contains { $0.contains("reply=suppressed") },
                           "suppression is explicit")
            Harness.expect(!diagnostics.lines.contains { $0.contains("version_resend_replied") },
                           "no duplicate MATCH is ever emitted")
            Harness.expect(!diagnostics.lines.contains { $0.contains("unexpected_phase") },
                           "a resend is not a protocol error")
        }

        Harness.test("messages before the version are ignored") {
            let (session, host, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            session.receive(CarLifeMessage(channel: 1, id: 98343, payload: Data()))
            Harness.equal(channel.sent.isEmpty, true)
            Harness.expect(host.negotiated == nil, "no negotiation before the version")
        }

        Harness.test("device info is sent on request") {
            let (session, _, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            session.receive(versionMessage(major: 3))
            session.receive(CarLifeMessage(channel: 1, id: 98343, payload: Data()))
            guard let device = channel.sent.first(where: { $0.id == 65540 }) else {
                Harness.expect(false, "device info must be sent")
                return
            }
            let payload = try CarLifeProto.parse(device.payload)
            Harness.equal(payload.text(1), "iOS")
            Harness.equal(payload.text(4), "OpenXPlay")
            Harness.equal(payload.text(13), "Apple", "manufacturer reaches the head unit")
            Harness.equal(payload.number(21), 26, "sdk_int is an int, not a string")
            Harness.equal(payload.text(24), "native-interop-1",
                          "carlifeversion is mandatory; omitting it gets the channel closed")
        }

        Harness.test("auth challenge is answered with the digest") {
            let (session, _, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            session.receive(versionMessage(major: 3))
            session.receive(CarLifeMessage(channel: 1, id: 98343, payload: Data()))
            session.receive(CarLifeMessage(
                channel: 1, id: 98376,
                payload: CarLifeProtoWriter().text(1, "2.0;abcdef").build()
            ))
            guard let answer = channel.sent.first(where: { $0.id == 65609 }) else {
                Harness.expect(false, "the auth answer must be sent")
                return
            }
            let payload = try CarLifeProto.parse(answer.payload)
            let expected = try CarLifeCrypto.authenticate(
                info: CarLifeDeviceInfo(), challenge: "2.0;abcdef"
            )
            Harness.equal(payload.text(1), expected)
        }

        Harness.test("legacy profile establishes at video negotiation") {
            let (session, host, statuses, _) = makeSession()
            session.attach(RecordingChannel(channel: 1))
            session.receive(versionMessage(major: 1))
            session.receive(negotiate(width: 1280, height: 720, fps: 30))
            Harness.equal(session.authenticated, true)
            Harness.equal(statuses.values.last?.state, .authenticated)
            Harness.equal(host.negotiated?.width, 1280)
            Harness.equal(host.negotiated?.height, 720)
            Harness.equal(host.negotiated?.fps, 30)
        }

        Harness.test("video size is scaled to the configured maximum") {
            var config = CarLifeConfig()
            config.maxWidth = 1280
            config.maxHeight = 720
            let (session, host, _, _) = makeSession(config: config)
            session.attach(RecordingChannel(channel: 1))
            session.receive(versionMessage(major: 1))
            session.receive(negotiate(width: 1920, height: 1080))
            Harness.equal(host.negotiated?.width, 1280)
            Harness.equal(host.negotiated?.height, 720)
            Harness.equal(host.negotiated?.frameWidth, 1280)
        }

        Harness.test("CarLife's 1920x1140 standard tier is accepted unscaled") {
            // CarLife documents 1920x1140 as a standard-screen tier. A 1080 ceiling would
            // silently squash it to 1920x1080 and distort the picture.
            let (session, host, _, _) = makeSession()
            session.attach(RecordingChannel(channel: 1))
            session.receive(versionMessage(major: 1))
            session.receive(negotiate(width: 1920, height: 1140))
            Harness.equal(host.negotiated?.width, 1920)
            Harness.equal(host.negotiated?.height, 1140)
            Harness.equal(host.negotiated?.frameWidth, 1920)
            Harness.equal(host.negotiated?.frameHeight, 1140)
        }

        Harness.test("every documented CarLife tier survives negotiation") {
            // Standard screens: 832x480, 1024x608, 1280x768, 1920x1140.
            // Widescreens: 1024x384, 1280x480, 1920x720.
            let tiers = [(832, 480), (1024, 608), (1280, 768), (1920, 1140),
                         (1024, 384), (1280, 480), (1920, 720)]
            for (width, height) in tiers {
                let (session, host, _, _) = makeSession()
                session.attach(RecordingChannel(channel: 1))
                session.receive(versionMessage(major: 1))
                session.receive(negotiate(width: width, height: height))
                Harness.equal(host.negotiated?.width, width, "tier \(width)x\(height)")
                Harness.equal(host.negotiated?.height, height, "tier \(width)x\(height)")
            }
        }

        Harness.test("the default ceiling admits 1140 but rejects anything taller") {
            var config = CarLifeConfig()
            Harness.equal(config.maxHeight, 1140)
            config.maxHeight = 1141
            Harness.throwsError({ try config.validate() }, "1141 is above the CarLife ceiling")
        }

        Harness.test("an existing source size is reused") {
            let (session, host, _, _) = makeSession(sourceFormat: { (800, 480) })
            session.attach(RecordingChannel(channel: 1))
            session.receive(versionMessage(major: 1))
            session.receive(negotiate(width: 1920, height: 1080))
            Harness.equal(host.negotiated?.width, 800)
            Harness.equal(host.negotiated?.height, 480)
            Harness.equal(host.negotiated?.frameWidth, 1920)
        }

        Harness.test("encoder info follows negotiation") {
            let (session, _, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            session.receive(versionMessage(major: 1))
            session.receive(negotiate(width: 960, height: 540, fps: 25))
            guard let info = channel.sent.first(where: { $0.id == 65544 }) else {
                Harness.expect(false, "encoder info must be sent")
                return
            }
            let payload = try CarLifeProto.parse(info.payload)
            Harness.equal(payload.number(1), 960)
            Harness.equal(payload.number(2), 540)
            Harness.equal(payload.number(3), 25)
        }

        Harness.test("video is refused before streaming starts") {
            let (session, _, _, _) = makeSession()
            session.attach(RecordingChannel(channel: 1))
            session.receive(versionMessage(major: 1))
            session.receive(negotiate(width: 960, height: 540))
            Harness.equal(session.video(Data([0, 0, 0, 1, 0x65])), false)
        }

        Harness.test("video request enables streaming and asks for a keyframe") {
            let (session, host, statuses, _) = makeSession()
            let video = RecordingChannel(channel: 2)
            session.attach(RecordingChannel(channel: 1))
            session.attach(video)
            session.receive(versionMessage(major: 1))
            session.receive(negotiate(width: 960, height: 540))
            session.receive(CarLifeMessage(channel: 1, id: 98313, payload: Data()))
            Harness.equal(session.streaming, true)
            Harness.equal(host.keyframeRequests, 1)
            Harness.equal(session.video(Data([0, 0, 0, 1, 0x65])), true)
            Harness.equal(statuses.values.last?.state, .streaming)
            Harness.equal(video.sent.last?.id, 131073)
        }

        Harness.test("video stop releases touches") {
            let (session, host, _, _) = makeSession()
            session.attach(RecordingChannel(channel: 1))
            session.receive(versionMessage(major: 1))
            session.receive(negotiate(width: 400, height: 400))
            var raw: [UInt8] = [0, 0, 0, 0, 0]
            raw += [0, 100, 0, 100]
            session.receive(CarLifeMessage(channel: 1, id: 425998, payload: Data(raw)))
            Harness.equal(host.touches.count, 1)
            session.receive(CarLifeMessage(channel: 1, id: 98314, payload: Data()))
            Harness.equal(session.streaming, false)
            Harness.equal(host.touches.last?.contacts.count, 0)
        }

        Harness.test("touch is forwarded normalised") {
            let (session, host, _, _) = makeSession()
            session.attach(RecordingChannel(channel: 1))
            session.receive(versionMessage(major: 1))
            session.receive(negotiate(width: 800, height: 400))
            let payload = CarLifeProtoWriter().number(1, 0).number(2, 400).number(3, 100).build()
            session.receive(CarLifeMessage(channel: 1, id: 425985, payload: payload))
            Harness.equal(host.touches.count, 1)
            Harness.close(host.touches[0].contacts[0].x, 0.5)
            Harness.close(host.touches[0].contacts[0].y, 0.25)
        }

        Harness.test("key is forwarded") {
            let (session, host, _, _) = makeSession()
            session.attach(RecordingChannel(channel: 1))
            session.receive(versionMessage(major: 1))
            session.receive(negotiate(width: 800, height: 400))
            session.receive(CarLifeMessage(
                channel: 1, id: 425992, payload: CarLifeProtoWriter().number(1, 3).build()
            ))
            Harness.equal(host.keys, [.home])
        }

        Harness.test("head-unit feature table is forwarded without claiming instrument compatibility") {
            let (session, host, _, _) = makeSession()
            session.attach(RecordingChannel(channel: 1))
            session.receive(versionMessage(major: 1))
            session.receive(negotiate(width: 800, height: 400))
            let payload = CarLifeProtoWriter().number(1, 1).data(2,
                CarLifeProtoWriter().text(1, "CONTENT_ENCRYPTION").number(2, 0).build()).build()
            session.receive(CarLifeMessage(channel: 1, id: 98386, payload: payload))
            Harness.equal(host.features, [[CarLifeReceiverFeature(key: "CONTENT_ENCRYPTION", value: 0)]])
            session.receive(CarLifeMessage(channel: 1, id: 425992, payload: CarLifeProtoWriter().number(1, 99999).build()))
            Harness.equal(host.keys, [])
        }

        Harness.test("tick sends a keepalive on channel two") {
            var now: Int64 = 0
            let (session, _, _, _) = makeSession(clock: { now })
            let control = RecordingChannel(channel: 1)
            let video = RecordingChannel(channel: 2)
            session.attach(control)
            session.attach(video)
            session.receive(versionMessage(major: 1))
            now = 2_000_000_000
            session.tick()
            Harness.equal(video.sent.last?.id, 131074)
        }

        Harness.test("tick sends the unasked auth result when no challenge arrives") {
            var now: Int64 = 0
            let (session, _, _, _) = makeSession(clock: { now })
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            session.receive(versionMessage(major: 3))
            session.receive(CarLifeMessage(channel: 1, id: 98343, payload: Data()))
            now = 4_000_000_000
            session.tick()
            Harness.expect(
                channel.sent.contains { $0.id == 65611 },
                "the unasked auth result must be sent"
            )
        }

        Harness.test("close closes every channel") {
            let (session, _, _, _) = makeSession()
            let control = RecordingChannel(channel: 1)
            session.attach(control)
            session.close()
            Harness.equal(control.closed, true)
            Harness.equal(session.isActive, false)
        }

        Harness.test("attach after close closes the channel") {
            let (session, _, _, _) = makeSession()
            session.close()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            Harness.equal(channel.closed, true)
        }

        Harness.test("config validation rejects bad values") {
            var config = CarLifeConfig()
            config.fps = 0
            Harness.throwsError({ try config.validate() }, "fps 0 is invalid")
            config = CarLifeConfig()
            config.ports = [1, 2, 3]
            Harness.throwsError({ try config.validate() }, "three ports are invalid")
            config = CarLifeConfig()
            config.ports = [7240, 7240, 9240, 9241, 9242, 9340, 9440]
            Harness.throwsError({ try config.validate() }, "duplicate ports are invalid")
        }

        // MARK: - Navigation data subscription

        Harness.test("guidance is refused until the head unit starts the stream") {
            let (session, host, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            establish(session)
            Harness.expect(session.authenticated, "the session must be established first")
            let info = try CarLifeNextTurnInfo(
                action: .show, turn: .left, roadName: "中山路",
                totalDistance: 300, remainDistance: 300, time: 20
            )
            Harness.equal(session.sendNextTurn(info), false,
                          "no guidance before CARLIFE_DATA_SUBSCRIBE_START")
            Harness.expect(!channel.sent.contains { $0.id == 65584 },
                           "NAVI_NEXT_TURN_INFO must not be written before the stream starts")
            Harness.equal(host.subscriptionChanges.count, 0)
        }

        Harness.test("a subscribe request is answered with supportFlag for its modules") {
            let (session, host, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            establish(session)
            session.receive(CarLifeMessage(
                channel: 1, id: 98371,
                payload: moduleList([.turnByTurn, .assistantGuide])
            ))
            let answer = channel.sent.first { $0.id == 65604 }
            Harness.expect(answer != nil, "CARLIFE_DATA_SUBSCRIBE_DONE must be sent")
            if let answer, let parsed = try? CarLifeProto.parse(answer.payload) {
                Harness.equal(parsed.number(1), 2)
                let entries = parsed.messages(2)
                Harness.equal(entries.count, 2)
                Harness.equal(entries[0].number(1), 0)
                Harness.equal(entries[0].number(2), 1, "supportFlag must be true")
                Harness.equal(entries[1].number(1), 1)
                Harness.equal(entries[1].number(2), 1)
            }
            Harness.equal(host.subscriptionRequests, [[.turnByTurn, .assistantGuide]])
            // Answering the request must not start streaming on its own.
            Harness.equal(session.streamsTurnByTurn, false)
            Harness.expect(!channel.sent.contains { $0.id == 65584 },
                           "the answer alone must not stream guidance")
        }

        Harness.test("a start request announces the module and enables guidance") {
            let (session, host, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            establish(session)
            session.receive(CarLifeMessage(
                channel: 1, id: 98373,
                payload: moduleList([.turnByTurn])
            ))
            Harness.equal(session.streamsTurnByTurn, true)
            Harness.equal(session.streamsAssistantGuide, false,
                          "only the requested module may stream")
            let status = channel.sent.first { $0.id == 65574 }
            Harness.expect(status != nil, "MODULE_STATUS must announce the navigation module")
            if let status, let parsed = try? CarLifeProto.parse(status.payload) {
                Harness.equal(parsed.messages(2)[0].number(1), 2)
                Harness.equal(parsed.messages(2)[0].number(2), 1, "NAVI_STATUS_START")
            }
            Harness.equal(host.subscriptionChanges.count, 1)
            Harness.equal(host.subscriptionChanges.first?.started, true)

            let info = try CarLifeNextTurnInfo(
                action: .show, turn: .right, roadName: "中山路",
                totalDistance: 850, remainDistance: 850, time: 62
            )
            Harness.equal(session.sendNextTurn(info), true)
            let sent = channel.sent.first { $0.id == 65584 }
            Harness.expect(sent != nil, "NAVI_NEXT_TURN_INFO must be written")
            if let sent, let parsed = try? CarLifeProto.parse(sent.payload) {
                Harness.equal(parsed.number(1), 1)
                Harness.equal(parsed.number(2), 0x03)
                Harness.equal(parsed.text(3), "中山路")
                Harness.equal(parsed.number(6), 62)
            }
            // The assistant module was not requested, so it stays refused.
            let camera = try CarLifeAssistantGuideInfo(
                action: .show, type: .speedCamera, totalDistance: 100, remainDistance: 100, cameraSpeed: 20
            )
            Harness.equal(session.sendAssistantGuide(camera), false)
        }

        Harness.test("the first turn nudges the navigation module status once per route") {
            let (session, _, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            establish(session)
            session.receive(CarLifeMessage(
                channel: 1, id: 98373,
                payload: moduleList([.turnByTurn])
            ))
            let before = channel.sent.filter { $0.id == 65574 }.count
            Harness.equal(session.nudgeNavigationFocus(), true)
            Harness.equal(channel.sent.filter { $0.id == 65574 }.count, before + 1,
                          "the first turn must repeat NAVI_STATUS_START")
            Harness.equal(session.nudgeNavigationFocus(), false,
                          "a second turn must not repeat the nudge")
            session.setNavigationActive(false)
            session.receive(CarLifeMessage(
                channel: 1, id: 98373,
                payload: moduleList([.turnByTurn])
            ))
            Harness.equal(session.nudgeNavigationFocus(), true,
                          "a new route may nudge again after the stop reset")
        }

        Harness.test("a stop request ends guidance and announces the module stop") {
            let (session, host, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            establish(session)
            let start = moduleList([.turnByTurn])
            session.receive(CarLifeMessage(channel: 1, id: 98373, payload: start))
            Harness.equal(session.streamsTurnByTurn, true)
            session.receive(CarLifeMessage(channel: 1, id: 98374, payload: start))
            Harness.equal(session.streamsTurnByTurn, false)
            let info = try CarLifeNextTurnInfo(
                action: .hide, turn: .front, roadName: "", totalDistance: 0, remainDistance: 0, time: 0
            )
            Harness.equal(session.sendNextTurn(info), false, "no guidance after a stop")
            let statuses = channel.sent.filter { $0.id == 65574 }
            Harness.equal(statuses.count, 2, "start then stop")
            if statuses.count == 2, let parsed = try? CarLifeProto.parse(statuses[1].payload) {
                Harness.equal(parsed.messages(2)[0].number(2), 2, "NAVI_STATUS_STOP")
            }
            Harness.equal(host.subscriptionChanges.last?.started, false)
        }

        Harness.test("route-end hide is written before MODULE_STATUS stop") {
            let (session, _, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            establish(session)
            session.receive(CarLifeMessage(
                channel: 1, id: 98373,
                payload: moduleList([.turnByTurn])
            ))
            let show = try CarLifeNextTurnInfo(
                action: .show, turn: .right, roadName: "中山路",
                totalDistance: 10, remainDistance: 10, time: 0
            )
            Harness.equal(session.sendNextTurn(show), true)

            session.setNavigationActive(false)

            let navigation = channel.sent.filter { $0.id == 65584 || $0.id == 65574 }
            Harness.equal(Array(navigation.suffix(2)).map(\.id), [65584, 65574],
                          "the hide must precede MODULE_STATUS stop")
            let hide = navigation[navigation.count - 2]
            Harness.equal(
                hide.payload.map { String(format: "%02x", $0) }.joined(),
                "080310181a00200028003000",
                "the hide must use Action_Hide and Turn_Kind_Dest"
            )
        }

        Harness.test("an empty subscribe payload is ignored rather than guessed") {
            let (session, host, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            establish(session)
            session.receive(CarLifeMessage(channel: 1, id: 98371, payload: Data()))
            session.receive(CarLifeMessage(channel: 1, id: 98373, payload: Data()))
            Harness.expect(!channel.sent.contains { $0.id == 65604 },
                           "an empty request must not be answered with invented modules")
            Harness.expect(!channel.sent.contains { $0.id == 65574 },
                           "an empty start must not announce the navigation module")
            Harness.equal(session.streamsTurnByTurn, false)
            Harness.equal(host.subscriptionRequests.count, 0)
            Harness.equal(host.subscriptionChanges.count, 0)
        }

        Harness.test("an unauthenticated session ignores subscribe traffic") {
            let (session, host, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            session.receive(versionMessage(major: 3))
            session.receive(CarLifeMessage(
                channel: 1, id: 98373,
                payload: CarLifeProtoWriter().number(1, 1)
                    .data(2, CarLifeProtoWriter().number(1, 0).build()).build()
            ))
            Harness.equal(session.streamsTurnByTurn, false)
            Harness.expect(!channel.sent.contains { $0.id == 65574 },
                           "an unauthenticated session must not announce the navigation module")
            Harness.equal(host.subscriptionChanges.count, 0)
        }

        Harness.test("closing the session clears the navigation stream state") {
            let (session, _, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            establish(session)
            session.receive(CarLifeMessage(
                channel: 1, id: 98373,
                payload: CarLifeProtoWriter().number(1, 1)
                    .data(2, CarLifeProtoWriter().number(1, 0).build()).build()
            ))
            Harness.equal(session.streamsTurnByTurn, true)
            session.close()
            Harness.equal(session.streamsTurnByTurn, false,
                          "a closed session must not keep streaming guidance")
        }

        Harness.test("an unauthenticated stop does not announce an end that never began") {
            let (session, host, _, _) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            session.receive(versionMessage(major: 3))
            session.receive(CarLifeMessage(
                channel: 1, id: 98374,
                payload: CarLifeProtoWriter().number(1, 1)
                    .data(2, CarLifeProtoWriter().number(1, 0).build()).build()
            ))
            Harness.equal(host.subscriptionChanges.count, 0,
                          "a stop before authentication must not reach the UI")
            Harness.expect(!channel.sent.contains { $0.id == 65574 },
                           "no MODULE_STATUS for a subscription that never started")
        }

        Harness.test("guidance is refused and reported once when nothing subscribed") {
            let (session, _, _, diagnostics) = makeSession()
            let channel = RecordingChannel(channel: 1)
            session.attach(channel)
            establish(session)
            let info = try! CarLifeNextTurnInfo(
                action: .update, turn: .left, roadName: "中山路",
                totalDistance: 500, remainDistance: 300, time: 0
            )
            // The forwarder retries every second, so the reason is reported once.
            Harness.equal(session.sendNextTurn(info), false)
            Harness.equal(session.sendNextTurn(info), false)
            Harness.equal(session.sendNextTurn(info), false)
            let refusals = diagnostics.lines.filter { $0.contains("navi_refused") }
            Harness.equal(refusals.count, 1, "one refusal line, not one per attempt")
            Harness.expect(refusals.first?.contains("not_subscribed") == true,
                           "the reason must say the head unit did not subscribe")
        }
    }
}
