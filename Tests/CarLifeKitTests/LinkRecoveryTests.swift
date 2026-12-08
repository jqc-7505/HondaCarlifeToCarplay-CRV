import Foundation
@testable import CarLifeKit

/// The 0.6.0 drive log shows one pattern: a defunct listener, a full `carplay_source_failed`,
/// and the CarLife link torn down with it. These tests pin the replacement policy.
enum LinkRecoveryTests {
    static func run() {
        Harness.test("a defunct listener restarts the source instead of ending the drive") {
            var policy = CarLifeSourceRecoveryPolicy()
            let action = policy.decide(.listenerFailed("Network.NWError错误-65569 - DefunctConnection"))
            Harness.equal(action, .restart(attempt: 1, delay: 1.5))
            Harness.equal(policy.attempts, 1)
            Harness.equal(policy.lastReason, .listenerFailed("Network.NWError错误-65569 - DefunctConnection"))
        }

        Harness.test("every transient stop is recoverable") {
            let transient: [CarLifeSourceStopReason] = [
                .listenerFailed("d"), .listenerPortMissing, .startFailed("d"), .controlClosed,
                .videoEnded, .wifiAddressChanged, .accessoryTimeout("d"), .accessoryFailed("d"),
                .noVideoTimeout, .unknown("d"),
            ]
            for reason in transient {
                Harness.expect(CarLifeSourceRecoveryPolicy.isRecoverable(reason),
                               "\(reason) must be retried")
            }
            // A retry cannot change these, so looping would be a restart storm.
            for reason in [CarLifeSourceStopReason.accessoryRejected("0xAA04"),
                           .identityMissing("no key"), .wifiUnavailable] {
                Harness.expect(!CarLifeSourceRecoveryPolicy.isRecoverable(reason),
                               "\(reason) must not be retried")
            }
        }

        Harness.test("the restart budget is bounded and the delay backs off") {
            Harness.equal(CarLifeSourceRecoveryPolicy.delay(forAttempt: 0), 0)
            Harness.equal(CarLifeSourceRecoveryPolicy.delay(forAttempt: 1), 1.5)
            Harness.equal(CarLifeSourceRecoveryPolicy.delay(forAttempt: 2), 3)
            Harness.equal(CarLifeSourceRecoveryPolicy.delay(forAttempt: 3), 6)
            Harness.equal(CarLifeSourceRecoveryPolicy.delay(forAttempt: 4), 12)
            Harness.equal(CarLifeSourceRecoveryPolicy.delay(forAttempt: 5), 20)
            Harness.equal(CarLifeSourceRecoveryPolicy.delay(forAttempt: 6), 20, "capped")
            Harness.equal(CarLifeSourceRecoveryPolicy.delay(forAttempt: 99), 20, "capped")

            var policy = CarLifeSourceRecoveryPolicy()
            for attempt in 1...CarLifeSourceRecoveryPolicy.maxAttempts {
                Harness.equal(policy.decide(.listenerFailed("d")), .restart(attempt: attempt, delay: CarLifeSourceRecoveryPolicy.delay(forAttempt: attempt)))
            }
            Harness.expect(policy.exhausted, "the budget must be spent")
            guard case .giveUp(let message) = policy.decide(.listenerFailed("d")) else {
                Harness.expect(false, "an exhausted budget must give up"); return
            }
            Harness.expect(message.contains("6"), "the message must name the attempt count: \(message)")
        }

        Harness.test("a real picture clears the restart budget") {
            var policy = CarLifeSourceRecoveryPolicy()
            _ = policy.decide(.listenerFailed("d"))
            _ = policy.decide(.videoEnded)
            Harness.equal(policy.attempts, 2)
            policy.reset()
            Harness.equal(policy.attempts, 0)
            Harness.equal(policy.exhausted, false)
            Harness.equal(policy.lastReason, nil)
            Harness.equal(policy.decide(.listenerFailed("d")), .restart(attempt: 1, delay: 1.5))
        }

        Harness.test("an unrecoverable stop never consumes the budget") {
            var policy = CarLifeSourceRecoveryPolicy()
            guard case .giveUp = policy.decide(.wifiUnavailable) else {
                Harness.expect(false, "no Wi-Fi must give up immediately"); return
            }
            Harness.equal(policy.attempts, 0)
            Harness.equal(policy.exhausted, false)
        }

        Harness.test("every stop reason has a user-facing description") {
            let reasons: [CarLifeSourceStopReason] = [
                .listenerFailed("x"), .listenerPortMissing, .startFailed("x"), .controlClosed,
                .videoEnded, .wifiAddressChanged, .accessoryTimeout("x"), .accessoryFailed("x"),
                .accessoryRejected("x"), .noVideoTimeout, .identityMissing("x"), .wifiUnavailable,
                .unknown("x"),
            ]
            for reason in reasons {
                let text = CarLifeSourceRecoveryPolicy.describe(reason)
                Harness.expect(!text.isEmpty, "\(reason) needs a description")
            }
            Harness.expect(CarLifeSourceRecoveryPolicy.describe(.listenerFailed("d")).contains("监听"), "listener failure wording")
            Harness.expect(CarLifeSourceRecoveryPolicy.describe(.videoEnded).contains("视频"), "video end wording")
        }

        Harness.test("three refused keepalives in a row declare the link dead") {
            var watchdog = CarLifeKeepaliveWatchdog()
            Harness.equal(watchdog.record(sent: false), false)
            Harness.equal(watchdog.record(sent: false), false)
            Harness.equal(watchdog.failures, 2)
            Harness.equal(watchdog.record(sent: true), false, "one delivered keepalive resets")
            Harness.equal(watchdog.failures, 0)
            Harness.equal(watchdog.record(sent: false), false)
            Harness.equal(watchdog.record(sent: false), false)
            Harness.equal(watchdog.record(sent: false), true, "the third refusal ends the link")
            watchdog.reset()
            Harness.equal(watchdog.failures, 0)
        }

        Harness.test("the live TCP channel writes a whole frame and refuses after it is closed") {
            // Real sockets are exercised by Tests/TransportIntegration. This sandbox refuses
            // bind(2), so a loopback pair may not be available here.
            guard let (client, server) = Self.loopbackPair() else {
                Harness.expect(true, "loopback bind unavailable in this sandbox")
                return
            }
            defer { Darwin.close(client); Darwin.close(server) }
            let channel = CarLifeTCPChannel(channel: 2, handle: client)
            Harness.equal(channel.isOpen, true)
            Harness.expect((try? CarLifeFraming.encode(CarLifeMessage(channel: 2, id: 131073, payload: Data(repeating: 7, count: 64)))) != nil,
                           "a small frame must encode")
            Harness.equal(channel.write(CarLifeMessage(channel: 2, id: 131073, payload: Data(repeating: 7, count: 64))), true)
            // Closing the peer does not make the first send fail: the kernel still buffers it,
            // which is why a dead head unit is detected by the keepalive watchdog and the
            // TCP_KEEP* options rather than by one refused write.
            Darwin.close(server)
            // Once this side is closed, a write must be refused rather than silently dropped:
            // a partially written frame cannot be resynchronised, so the channel closes.
            channel.close()
            Harness.equal(channel.isOpen, false)
            Harness.equal(channel.write(CarLifeMessage(channel: 2, id: 131073, payload: Data(repeating: 7, count: 64))), false,
                          "a closed channel must refuse every write")
        }

        Harness.test("a session whose keepalives are refused closes itself") {
            let host = RecordingHost()
            let statuses = StatusCollector()
            let diagnostics = DiagnosticCollector()
            var now: Int64 = 0
            let session = CarLifeSession(
                peer: "192.168.43.1", config: CarLifeConfig(), info: CarLifeDeviceInfo(), host: host,
                status: { statuses.values.append($0) }, diagnostic: { diagnostics.lines.append($0) },
                clock: { now }
            )
            let control = RecordingChannel(channel: 1)
            session.attach(control)
            session.receive(CarLifeMessage(channel: 1, id: 98305,
                payload: CarLifeProtoWriter().number(1, 1).number(2, 0).build()))
            Harness.equal(control.sent.first?.id, 65538, "MATCH succeeds before the link starts refusing writes")
            control.acceptsWrites = false
            for _ in 0..<3 {
                now += 2_000_000_000
                session.tick()
            }
            Harness.equal(session.isActive, false, "three refused keepalives must end the session")
            Harness.expect(diagnostics.lines.contains { $0.contains("link_lost") },
                           "the log must name the reason: \(diagnostics.lines)")
            Harness.equal(control.closed, true)
        }

        Harness.test("a streaming session refreshes its keyframe on a fixed interval") {
            let host = RecordingHost()
            var now: Int64 = 0
            let session = CarLifeSession(
                peer: "192.168.43.1", config: CarLifeConfig(), info: CarLifeDeviceInfo(), host: host,
                status: { _ in }, diagnostic: { _ in }, clock: { now }
            )
            session.attach(RecordingChannel(channel: 1))
            session.attach(RecordingChannel(channel: 2))
            session.receive(CarLifeMessage(channel: 1, id: 98305,
                payload: CarLifeProtoWriter().number(1, 1).number(2, 0).build()))
            session.receive(CarLifeMessage(channel: 1, id: 98311,
                payload: CarLifeProtoWriter().number(1, 800).number(2, 480).build()))
            session.receive(CarLifeMessage(channel: 1, id: 98313, payload: Data()))
            Harness.equal(host.keyframeRequests, 1, "the stream start asks for one")
            Harness.equal(session.video(Data([0, 0, 0, 1, 0x65])), true)
            now += 4_000_000_000
            session.tick()
            Harness.equal(host.keyframeRequests, 1, "four seconds is not yet a refresh")
            now += 2_000_000_000
            session.tick()
            Harness.equal(host.keyframeRequests, 2, "five seconds refreshes the keyframe")
        }

        Harness.test("a dropped head unit reports a reconnecting reason, not a bare code") {
            Harness.expect(CarLifeServer.describe("peer_closed").contains("重新回连"), "peer_closed wording")
            Harness.expect(CarLifeServer.describe("keepalive_refused").contains("重新回连"), "keepalive wording")
            Harness.expect(CarLifeServer.describe("user_stopped").contains("停止"), "user_stopped wording")
            Harness.expect(CarLifeServer.describe("truncated").contains("truncated"), "unknown cause is preserved")
        }

        Harness.test("a restart is silent so the head unit's channels survive") {
            var policy = CarLifeSourceRecoveryPolicy()
            let restart = policy.decide(.listenerFailed("d"))
            Harness.equal(CarLifeSourceStopNotification.forAction(restart), .silent)
            var spent = CarLifeSourceRecoveryPolicy()
            for _ in 0..<CarLifeSourceRecoveryPolicy.maxAttempts { _ = spent.decide(.listenerFailed("d")) }
            guard case .giveUp = spent.decide(.listenerFailed("d")) else {
                Harness.expect(false, "an exhausted budget must give up"); return
            }
            Harness.equal(CarLifeSourceStopNotification.forAction(.giveUp("x")), .teardown)
        }

        Harness.test("the listener rebuild budget is bounded and its delay grows") {
            Harness.equal(CarLifeListenerRecovery.delay(forRebuild: 1), 0.5)
            Harness.equal(CarLifeListenerRecovery.delay(forRebuild: 4), 2)
            Harness.equal(CarLifeListenerRecovery.delay(forRebuild: 16), 8)
            Harness.equal(CarLifeListenerRecovery.delay(forRebuild: 999), 8, "capped")
            var recovery = CarLifeListenerRecovery()
            // A counted loop, not `1...maxRebuilds`: a budget of zero must be reported as
            // "no rebuild at all" rather than trapping on an invalid range.
            var rebuild = 0
            while let delay = recovery.next() {
                rebuild += 1
                Harness.equal(delay, CarLifeListenerRecovery.delay(forRebuild: rebuild))
                Harness.expect(rebuild <= CarLifeListenerRecovery.maxRebuilds, "the budget must be bounded")
                if rebuild > CarLifeListenerRecovery.maxRebuilds { break }
            }
            Harness.equal(rebuild, CarLifeListenerRecovery.maxRebuilds, "every rebuild in the budget is used")
            Harness.expect(recovery.exhausted, "the rebuild budget must be spent")
            Harness.equal(recovery.next(), nil, "an exhausted budget must stop the run")
            recovery.reset()
            Harness.equal(recovery.rebuilds, 0)
            Harness.equal(recovery.next(), CarLifeListenerRecovery.delay(forRebuild: 1))
        }

        Harness.test("a restarting source never closes the head unit's transport") {
            // sourceReady=false + recovering=true is exactly the restart window.
            Harness.equal(CarLifeSourceLinkPolicy.shouldStopTransport(sourceReady: false, recovering: true), false)
            Harness.equal(CarLifeSourceLinkPolicy.shouldStopTransport(sourceReady: false, recovering: false), true)
            Harness.equal(CarLifeSourceLinkPolicy.shouldStopTransport(sourceReady: true, recovering: false), false)
            // Auto-start must not open a second transport during a drive.
            Harness.equal(CarLifeSourceLinkPolicy.shouldStartTransport(sourceReady: true, autoStart: true, running: true), false)
            Harness.equal(CarLifeSourceLinkPolicy.shouldStartTransport(sourceReady: true, autoStart: true, running: false), true)
            Harness.equal(CarLifeSourceLinkPolicy.shouldStartTransport(sourceReady: true, autoStart: false, running: false), false)
            Harness.equal(CarLifeSourceLinkPolicy.shouldStartTransport(sourceReady: false, autoStart: true, running: false), false)
            // The encoder re-attaches only with a real negotiated size.
            Harness.equal(CarLifeSourceLinkPolicy.shouldReattachEncoder(sourceReady: true, running: true, width: 800, height: 480), true)
            Harness.equal(CarLifeSourceLinkPolicy.shouldReattachEncoder(sourceReady: true, running: true, width: 0, height: 0), false)
            Harness.equal(CarLifeSourceLinkPolicy.shouldReattachEncoder(sourceReady: false, running: true, width: 800, height: 480), false)
            Harness.equal(CarLifeSourceLinkPolicy.shouldReattachEncoder(sourceReady: true, running: false, width: 800, height: 480), false)
        }
    }

    /// A real loopback socket pair, so the channel tests exercise the actual syscalls.
    /// Returns nil when the host refuses bind(2), which the sandbox does.
    private static func loopbackPair() -> (Int32, Int32)? {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        guard listener >= 0 else { return nil }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, Darwin.listen(listener, 1) == 0 else { Darwin.close(listener); return nil }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = getsockname(listener, $0, &length) }
        }
        let client = socket(AF_INET, SOCK_STREAM, 0)
        guard client >= 0 else { Darwin.close(listener); return nil }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(client, $0, length) }
        }
        guard connected == 0 else { Darwin.close(client); Darwin.close(listener); return nil }
        let server = accept(listener, nil, nil)
        Darwin.close(listener)
        guard server >= 0 else { Darwin.close(client); return nil }
        return (client, server)
    }
}

/// A channel that refuses every write, standing in for a head unit that stopped reading.
final class RefusingChannel: CarLifeChannel {
    let channel: Int
    var isUsb: Bool { false }
    var closed = false
    init(channel: Int) { self.channel = channel }
    func write(_ message: CarLifeMessage) -> Bool { false }
    func close() { closed = true }
}
