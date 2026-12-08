import Foundation
@testable import CarLifeKit

enum NativeUSBV2Tests {
    private static func fixture(usb: Bool = true, clock: @escaping () -> Int64 = { 0 })
        -> (CarLifeSession, RecordingChannel, RecordingChannel, RecordingHost, DiagnosticCollector) {
        let host = RecordingHost(), diagnostics = DiagnosticCollector()
        let session = CarLifeSession(peer: "USB v2 fixture", config: CarLifeConfig(),
            info: CarLifeDeviceInfo(), host: host, status: { _ in },
            diagnostic: { diagnostics.lines.append($0) }, clock: clock)
        let control = RecordingChannel(channel: 1, isUsb: usb)
        let video = RecordingChannel(channel: 2, isUsb: usb)
        session.attach(control); session.attach(video)
        return (session, control, video, host, diagnostics)
    }
    private static func version(_ major: Int64 = 2, _ minor: Int64 = 0) -> CarLifeMessage {
        CarLifeMessage(channel: 1, id: 98305,
            payload: CarLifeProtoWriter().number(1, major).number(2, minor).build())
    }
    private static func command(_ id: Int, _ payload: Data = Data()) -> CarLifeMessage {
        CarLifeMessage(channel: 1, id: id, payload: payload)
    }
    private static var videoInit: CarLifeMessage {
        command(98311, CarLifeProtoWriter().number(1, 1280).number(2, 720).number(3, 30).build())
    }
    static func run() {
        Harness.test("USB v2 proactively sends MATCH FOREGROUND SCREEN_ON MD_INFO in order") {
            let (session, control, _, _, log) = fixture()
            session.receive(version())
            Harness.equal(control.sent.map(\.id), [65538, 65563, 65560, 65540])
            // field1 = matchStatus 1, field2 = the announced major 2 -> 08 01 10 02
            Harness.equal(control.sent[0].payload, Data([8, 1, 16, 2]))
            let device = try CarLifeProto.parse(control.sent[3].payload)
            Harness.equal(device.text(1), "iOS")
            Harness.equal(device.text(4), "OpenXPlay")
            Harness.equal(device.text(14), "XingGe")
            Harness.equal(device.text(20), "1")
            Harness.equal(device.text(13), "Apple", "manufacturer is sent")
            Harness.equal(device.number(21), 26, "sdk_int is sent as an int")
            Harness.equal(device.text(24), "native-interop-1", "carlifeversion is sent")
            Harness.equal(session.authenticated, false, "a local version reply is not HU acceptance")
            Harness.expect(log.lines.contains { $0.contains("path=native_usb_v2") }, "compatibility path visible")
            Harness.expect(log.lines.contains { $0.contains("delivery=queued") }, "USB tx means queued")
        }
        Harness.test("TCP v2 and USB v3 retain their standard handshake") {
            for usb in [false, true] {
                let (session, control, _, host, _) = fixture(usb: usb)
                session.receive(version(usb ? 3 : 2))
                Harness.equal(control.sent.map(\.id), [65538])
                session.receive(videoInit)
                Harness.equal(session.authenticated, false)
                Harness.expect(host.negotiated == nil, "no v2 USB shortcut on another transport/profile")
            }
        }
        Harness.test("legacy and TCP reconnect retain an omitted minor as zero") {
            for usb in [true, false] {
                let (session, control, _, _, _) = fixture(usb: usb)
                session.receive(command(98305, CarLifeProtoWriter().number(1, 1).build()))
                Harness.equal(control.sent.map(\.id), [65538])
                session.receive(version(1, 0))
                // An omitted minor means zero, so this is the same version and is suppressed.
                Harness.equal(control.sent.map(\.id), [65538], "explicit zero is the same version")
            }
        }
        Harness.test("USB v2 version retries preserve startup and reject an in-session version change") {
            let (session, control, _, _, log) = fixture()
            session.receive(version())
            Harness.equal(control.sent.map(\.id), [65538, 65563, 65560, 65540])
            session.receive(version()); session.receive(version())
            // A repeat is the head unit re-announcing an already negotiated version. The
            // Honda-verified native reference answers it with nothing and does not re-fire
            // startup (Carlife_on_box tools/boot_native MdMain.java:741-742). Answering it
            // restarted the head unit's state machine on every 3 s retry.
            Harness.equal(control.sent.map(\.id), [65538, 65563, 65560, 65540],
                          "a retry adds no frame at all")
            Harness.equal(control.sent[0].payload, Data([8, 1, 16, 2]),
                          "the one MATCH carries matchStatus and the echoed major")
            Harness.expect(log.lines.contains { $0.contains("version_repeat") },
                           "the suppression is visible")
            Harness.expect(log.lines.contains { $0.contains("reply=suppressed") },
                           "suppression is explicit")
            Harness.expect(!log.lines.contains { $0.contains("version_resend_replied") },
                           "no duplicate MATCH is ever emitted")
            session.receive(version(3))
            Harness.equal(control.sent.count, 4, "a changed version still refuses")
            Harness.expect(log.lines.contains { $0.contains("version_changed_requires_reconnect") }, "changed version reported")
        }
        Harness.test("USB v2 version retries never resend MD_INFO or restart a pending verification") {
            let (session, control, _, _, _) = fixture()
            session.receive(version())
            session.receive(command(98376, CarLifeProtoWriter().text(1, "2.0;abc").build()))
            let count = control.sent.count
            session.receive(version())
            Harness.equal(control.sent.count, count, "a retry answers nothing")
            Harness.equal(control.sent.last?.id, 65609, "the challenge answer stays last")
            Harness.equal(control.sent.filter { $0.id == 65540 }.count, 1,
                          "identity is not rebuilt while a challenge is pending")
        }
        Harness.test("missing negative zero and out-of-range versions never latch") {
            let malformed = [Data(), CarLifeProtoWriter().number(1, 2).build(),
                CarLifeProtoWriter().number(1, 2).number(2, -1).build()]
                + [-1, 0, Int64(Int32.max) + 1].map { CarLifeProtoWriter().number(1, $0).number(2, 0).build() }
            for payload in malformed {
                let (session, control, _, _, _) = fixture()
                session.receive(command(98305, payload))
                Harness.expect(control.sent.isEmpty, "invalid version is not matched")
                session.receive(version())
                Harness.equal(control.sent.map(\.id), [65538, 65563, 65560, 65540], "later valid version retries")
            }
        }
        Harness.test("refused MATCH and MD_INFO writes stay retryable") {
            let (session, control, _, _, log) = fixture()
            control.acceptsWrites = false
            session.receive(version()); session.receive(command(98307))
            Harness.expect(control.sent.isEmpty, "refused MATCH does not open the version gate")
            control.acceptsWrites = true; control.refusedIDs = [65540]
            session.receive(version())
            Harness.equal(control.sent.map(\.id), [65538, 65563, 65560])
            control.refusedIDs = []
            // A repeat answers nothing, so the refused MD_INFO is retried from the tick
            // instead. The presence pair is already latched and is not repeated.
            session.receive(version())
            Harness.equal(control.sent.map(\.id), [65538, 65563, 65560], "a repeat adds nothing")
            session.tick()
            Harness.equal(control.sent.map(\.id), [65538, 65563, 65560, 65540],
                          "the refused MD_INFO still retries from the tick")
            Harness.expect(log.lines.contains { $0.contains("tx_refused") }, "refusal is visible")
        }
        Harness.test("USB v2 STATISTIC accepts HU separately and replies once") {
            let (session, control, _, _, log) = fixture()
            session.receive(version()); session.receive(command(98343))
            Harness.equal(Array(control.sent.suffix(3)).map(\.id), [65611, 65617, 65585])
            let config = try CarLifeProto.parse(control.sent.first { $0.id == 65617 }!.payload)
            Harness.equal(config.number(1), 1)
            Harness.equal(config.messages(2).first?.text(1), "MULTI_TOUCH")
            Harness.equal(config.messages(2).first?.number(2), 1)
            Harness.equal(session.authenticated, false, "accepting HU is not a phone verification result")
            let count = control.sent.count
            session.receive(command(98343)); session.receive(command(98307))
            Harness.equal(control.sent.count, count)
            Harness.expect(log.lines.contains { $0.contains("phone_verification=separate") }, "direction explicit")
        }
        Harness.test("USB v2 no-challenge INIT START and media do not require 0x1804c") {
            let (session, control, video, host, _) = fixture()
            session.receive(version()); session.receive(command(98343)); session.receive(videoInit)
            Harness.equal(session.authenticated, true)
            Harness.equal(host.negotiated?.width, 1280); Harness.equal(host.negotiated?.height, 720)
            Harness.equal(control.sent.last?.id, 65544)
            Harness.equal(session.video(Data([0, 0, 0, 1, 0x65])), false, "wait for actual START")
            session.receive(command(98313))
            Harness.equal(session.streaming, true)
            Harness.equal(session.video(Data([0, 0, 0, 1, 0x65])), true)
            Harness.equal(video.sent.last?.id, 131073)
            Harness.equal(host.keyframeRequests, 1)
            let count = control.sent.count
            session.receive(version())
            Harness.equal(control.sent.count, count, "a retry answers nothing while streaming")
            Harness.equal(control.sent.last?.id, 65544, "the encoder reply stays last")
            Harness.equal(session.streaming, true)
        }
        Harness.test("USB v2 challenge must receive HU acceptance before video INIT") {
            let (session, control, _, host, _) = fixture()
            session.receive(version()); session.receive(command(98343))
            session.receive(command(98376, CarLifeProtoWriter().text(1, "2.0;abc;ignored").build()))
            let answer = try CarLifeProto.parse(control.sent.last!.payload)
            Harness.equal(control.sent.last?.id, 65609)
            Harness.equal(answer.text(1), "8e6f8699f77a26d37a4376a0abbf7b8b")
            session.receive(videoInit)
            Harness.equal(session.authenticated, false); Harness.expect(host.negotiated == nil, "challenge pending")
            session.receive(command(98378, CarLifeProtoWriter().number(1, 1).build()))
            Harness.equal(session.authenticated, false, "wait for video INIT, no newer ACK needed")
            session.receive(videoInit)
            Harness.equal(session.authenticated, true)
            Harness.equal(host.negotiated?.width, 1280)
        }
        Harness.test("USB v2 negative verification cannot be revived by timers or INIT") {
            var now: Int64 = 0
            let (session, control, _, host, log) = fixture(clock: { now })
            session.receive(version()); session.receive(command(98343))
            session.receive(command(98376, CarLifeProtoWriter().text(1, "2.0;abc").build()))
            session.receive(command(98378, CarLifeProtoWriter().number(1, 0).build()))
            now = 4_000_000_000; session.tick()
            session.receive(videoInit); session.receive(command(98313))
            Harness.equal(session.authenticated, false); Harness.equal(session.streaming, false)
            Harness.expect(host.negotiated == nil, "negative result stays negative")
            Harness.equal(session.video(Data([0x65])), false)
            Harness.equal(control.sent.filter { $0.id == 65611 }.count, 1, "no timer emits extra acceptance")
            Harness.expect(log.lines.contains { $0.contains("authRejected") }, "rejection logged")
        }
        Harness.test("USB v2 unsupported challenge never falls through to video") {
            for nonce in ["2.0;;tail", "1.0;rsa"] {
                let (session, control, _, host, _) = fixture()
                session.receive(version())
                session.receive(command(98376, CarLifeProtoWriter().text(1, nonce).build()))
                session.receive(videoInit)
                Harness.equal(session.authenticated, false)
                Harness.expect(host.negotiated == nil, "no invented verification")
                Harness.expect(!control.sent.contains { $0.id == 65609 }, "no checksum on unsupported branch")
            }
        }
        Harness.test("USB v2 initial modules are delayed idle once and preserve live navigation") {
            var now: Int64 = 0
            let (session, control, _, _, _) = fixture(clock: { now })
            session.receive(version()); session.tick()
            Harness.expect(!control.sent.contains { $0.id == 65574 }, "no module burst before delay")
            session.receive(videoInit)
            let list = CarLifeProtoWriter().number(1, 1)
                .data(2, CarLifeProtoWriter().number(1, 0).build()).build()
            session.receive(command(98371, list)); session.receive(command(98373, list))
            now = 500_000_000; session.tick()
            let initial = try CarLifeProto.parse(control.sent.last!.payload)
            Harness.equal(control.sent.last?.id, 65574)
            Harness.equal(initial.number(1), 7)
            Harness.equal(initial.messages(2).count, 7)
            Harness.equal(initial.messages(2).first { $0.number(1) == 2 }?.number(2), 1)
            Harness.equal(initial.messages(2).first { $0.number(1) == 3 }?.number(2), 0, "do not seize music/radio")
            let count = control.sent.count; session.tick()
            Harness.equal(control.sent.count, count)
        }
        Harness.test("USB v2 invalid geometry cannot establish a session") {
            let (session, control, _, host, _) = fixture()
            session.receive(version())
            session.receive(command(98311, CarLifeProtoWriter().number(1, 0).number(2, 720).build()))
            Harness.equal(session.authenticated, false)
            Harness.expect(host.negotiated == nil, "validate INIT before changing authentication state")
            Harness.expect(!control.sent.contains { $0.id == 65544 }, "invalid geometry has no encoder reply")
        }

        // MARK: - DEBUG forceNativeV2 (tools/hu_sim desk harness)

        Harness.test("forceNativeV2 defaults to false so production stays USB-only") {
            Harness.equal(CarLifeConfig().forceNativeV2, false, "the library default is off")
            Harness.equal(CarLifeConfig.forceNativeV2FromEnvironment([:]), false,
                          "an empty environment never forces anything")
            Harness.equal(CarLifeConfig.forceNativeV2FromEnvironment(["CARLIFE_FORCE_NATIVE_V2": "0"]),
                          false, "an explicit 0 is off")
            Harness.equal(CarLifeConfig.forceNativeV2FromEnvironment(["CARLIFE_FORCE_NATIVE_V2": "1"]),
                          true, "1 turns the harness on")
            Harness.equal(CarLifeConfig.forceNativeV2FromEnvironment(["CARLIFE_FORCE_NATIVE_V2": " true "]),
                          true, "whitespace and case are tolerated")
        }

        Harness.test("forceNativeV2 drives the whole v2 startup over a TCP channel") {
            var config = CarLifeConfig()
            config.forceNativeV2 = true
            let host = RecordingHost(), diagnostics = DiagnosticCollector()
            let session = CarLifeSession(peer: "desk hu_sim", config: config,
                info: CarLifeDeviceInfo(), host: host, status: { _ in },
                diagnostic: { diagnostics.lines.append($0) }, clock: { 0 })
            let control = RecordingChannel(channel: 1, isUsb: false)
            let video = RecordingChannel(channel: 2, isUsb: false)
            session.attach(control); session.attach(video)
            session.receive(version())
            Harness.equal(control.sent.map(\.id), [65538, 65563, 65560, 65540],
                          "a TCP v2 session now announces presence and MD_INFO")
            Harness.expect(diagnostics.lines.contains { $0.contains("path=native_usb_v2") },
                           "the v2 compatibility path is selected")
            // A forced TCP session is a debug harness, so it still reports Wi-Fi, not USB.
            session.receive(command(98343))
            Harness.expect(control.sent.contains { $0.id == 65611 }, "STATISTIC is answered")
            session.receive(videoInit)
            Harness.equal(session.authenticated, true)
            Harness.equal(host.negotiated?.width, 1280)
            session.receive(command(98313))
            Harness.equal(session.streaming, true)
            Harness.equal(session.video(Data([0, 0, 0, 1, 0x65])), true)
            Harness.equal(video.sent.last?.id, 131073, "video flows over the TCP video channel")
        }

        Harness.test("forceNativeV2 requires major 2 and an explicit minor") {
            var config = CarLifeConfig()
            config.forceNativeV2 = true
            let host = RecordingHost()
            let session = CarLifeSession(peer: "desk hu_sim", config: config,
                info: CarLifeDeviceInfo(), host: host, status: { _ in },
                diagnostic: { _ in }, clock: { 0 })
            let control = RecordingChannel(channel: 1, isUsb: false)
            session.attach(control)
            session.receive(version(3))
            Harness.equal(control.sent.map(\.id), [65538], "major 3 keeps the standard path")
            // Once a version is latched, a changed major needs a reconnect.
            session.receive(command(98305, CarLifeProtoWriter().number(1, 2).build()))
            Harness.equal(control.sent.map(\.id), [65538],
                          "a changed version is refused without a new session")
        }

        Harness.test("forceNativeV2 still requires both version fields") {
            var config = CarLifeConfig()
            config.forceNativeV2 = true
            let session = CarLifeSession(peer: "desk hu_sim", config: config,
                info: CarLifeDeviceInfo(), host: RecordingHost(), status: { _ in },
                diagnostic: { _ in }, clock: { 0 })
            let control = RecordingChannel(channel: 1, isUsb: false)
            session.attach(control)
            // The native v2 contract needs field 2; the legacy TCP tolerance does not apply.
            session.receive(command(98305, CarLifeProtoWriter().number(1, 2).build()))
            Harness.equal(control.sent.map(\.id), [],
                          "an omitted minor is refused before the version latches")
            session.receive(version())
            Harness.equal(control.sent.map(\.id), [65538, 65563, 65560, 65540],
                          "a complete version then negotiates")
        }

        Harness.test("forceNativeV2 off leaves a TCP v2 session byte-identical") {
            let host = RecordingHost()
            let session = CarLifeSession(peer: "desk hu_sim", config: CarLifeConfig(),
                info: CarLifeDeviceInfo(), host: host, status: { _ in },
                diagnostic: { _ in }, clock: { 0 })
            let control = RecordingChannel(channel: 1, isUsb: false)
            session.attach(control)
            session.receive(version())
            Harness.equal(control.sent.map(\.id), [65538], "only the MATCH, as before")
            session.receive(command(98343))
            // 98343 always answers with the device identity; only the native v2 extras
            // (65611 / 65617 / 65585) are gated, and those stay absent.
            Harness.equal(control.sent.map(\.id), [65538, 65540],
                          "device identity only, no native v2 statistics reply")
            Harness.expect(!control.sent.contains { $0.id == 65611 },
                           "no MD_AUTHEN_RESULT without the native path")
            Harness.expect(!control.sent.contains { $0.id == 65617 },
                           "no MULTI_TOUCH feature request without the native path")
            session.receive(videoInit)
            Harness.equal(session.authenticated, false, "the standard path still needs its own auth")
            Harness.expect(host.negotiated == nil, "no v2 shortcut without the flag")
        }
    }
}
