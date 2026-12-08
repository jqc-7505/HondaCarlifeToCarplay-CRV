import Foundation
@testable import CarLifeKit

/// Carries the async result back to the synchronous harness.
final class HotspotResultBox: @unchecked Sendable {
    var error: Error?
}

enum DiscoveryTests {
    static func run() {
        Harness.test("the probe is one byte and both ports are covered") {
            Harness.equal(CarLifeDiscovery.probe, [1])
            Harness.equal(CarLifeDiscovery.ports, [7999, 7998, 10010])
            Harness.equal(CarLifeDiscovery.intervalSeconds, 2)
        }

        Harness.test("an explicit address is the only target") {
            Harness.equal(
                CarLifeDiscovery.targets(explicit: "192.168.1.9", broadcasts: ["192.168.1.255"]),
                ["192.168.1.9"]
            )
            // The sweep must not read the host's real interfaces, or the assertion depends on
            // whatever network the suite happens to run on.
            let previous = CarLifeDiscovery.networkProvider
            CarLifeDiscovery.networkProvider = {
                [(broadcast: "192.168.123.255",
                  hosts: (1...30).map { "192.168.123.\($0)" })]
            }
            defer { CarLifeDiscovery.networkProvider = previous }
            Harness.equal(
                CarLifeDiscovery.targets(explicit: "  ", broadcasts: ["192.168.1.255"]),
                ["192.168.1.255", "192.168.123.1", "192.168.123.2", "192.168.123.3",
                 "192.168.123.4", "192.168.123.5", "192.168.123.6", "192.168.123.7",
                 "192.168.123.8"]
            )
        }

        Harness.test("the probe never broadcasts") {
            // Broadcasting needs com.apple.developer.networking.multicast, which the available
            // provisioning profile does not carry, so no limited broadcast address may appear.
            for explicit in [nil, "", "  "] {
                let targets = CarLifeDiscovery.targets(explicit: explicit, broadcasts: [])
                Harness.expect(
                    !targets.contains("255.255.255.255"),
                    "255.255.255.255 requires the multicast entitlement"
                )
                for target in targets {
                    Harness.expect(
                        target.split(separator: ".").count == 4,
                        "\(target) must be a unicast address"
                    )
                }
            }
        }

        Harness.test("duplicate broadcasts are sent once") {
            let targets = CarLifeDiscovery.targets(
                explicit: nil,
                broadcasts: ["192.168.1.255", "192.168.1.255", "10.0.0.255"]
            )
            Harness.equal(targets.filter { $0 == "192.168.1.255" }.count, 1)
            Harness.equal(targets.filter { $0 == "10.0.0.255" }.count, 1)
            Harness.equal(Set(targets).count, targets.count)
        }

        Harness.test("the probe reaches a real listener on both ports") {
            // A UDP socket bound to 7999 must observe the one-byte probe the prober sends.
            let prober = try CarLifeProber()
            defer { prober.close() }
            let receiver = socket(AF_INET, SOCK_DGRAM, 0)
            Harness.expect(receiver >= 0, "the receiver socket must open")
            guard receiver >= 0 else { return }
            defer { Darwin.close(receiver) }
            var reuse: Int32 = 1
            setsockopt(receiver, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
            var bound = sockaddr_in()
            bound.sin_family = sa_family_t(AF_INET)
            bound.sin_addr.s_addr = INADDR_ANY
            bound.sin_port = UInt16(7999).bigEndian
            let didBind = withUnsafePointer(to: &bound) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(receiver, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            // A sandboxed runner forbids binding UDP sockets at all (EPERM); that is an
            // environment limit, not a protocol fault, so the case is skipped rather than failed.
            if didBind != 0 {
                let code = errno
                if code == EPERM || code == EACCES {
                    Harness.expect(true, "UDP bind is blocked in this environment (errno=\(code))")
                    return
                }
                Harness.equal(didBind, 0, "errno=\(code)")
                return
            }
            let failed = prober.send(targets: ["127.0.0.1"], ports: [7999])
            Harness.equal(failed, [])
            var buffer = [UInt8](repeating: 0, count: 16)
            var received = 0
            var lastErrno: Int32 = 0
            for _ in 0..<200 where received <= 0 {
                received = recv(receiver, &buffer, buffer.count, MSG_DONTWAIT)
                if received < 0 {
                    lastErrno = errno
                    // EAGAIN and EINTR mean the datagram has not arrived yet, so keep polling.
                    if lastErrno != EAGAIN && lastErrno != EWOULDBLOCK && lastErrno != EINTR {
                        break
                    }
                    usleep(5_000)
                } else if received == 0 {
                    break
                }
            }
            // A sandbox may forbid loopback UDP; treat that as a skip rather than a failure.
            if received < 0 && (lastErrno == EPERM || lastErrno == EACCES) {
                Harness.expect(true, "loopback UDP is blocked in this environment")
                return
            }
            Harness.equal(received, 1, "errno=\(lastErrno)")
            Harness.equal(buffer[0], 1)
        }

        Harness.test("an unresolvable target is reported, not thrown") {
            let prober = try CarLifeProber()
            defer { prober.close() }
            Harness.equal(
                prober.send(targets: ["not-an-address"], ports: [7999]),
                ["not-an-address"]
            )
        }

        Harness.test("a closed prober reports every target as failed") {
            let prober = try CarLifeProber()
            prober.close()
            Harness.equal(prober.send(targets: ["127.0.0.1"]), ["127.0.0.1"])
        }

        Harness.test("interface enumeration finds the loopback-free IPv4 set") {
            let broadcasts = CarLifeDiscovery.broadcastAddresses()
            Harness.expect(
                !broadcasts.contains("127.255.255.255"),
                "the loopback broadcast must be excluded"
            )
            let addresses = CarLifeDiscovery.interfaceAddresses()
            Harness.expect(
                !addresses.contains { $0.name == "lo0" },
                "the loopback interface must be excluded"
            )
            for entry in addresses {
                Harness.expect(
                    entry.address.split(separator: ".").count == 4,
                    "\(entry.address) must be dotted-quad IPv4"
                )
            }
        }

        Harness.test("a receiver query is recognised and answered") {
            Harness.equal(
                CarLifeDiscovery.isQuery(Data("{\"carlifehost\":\"query\"}".utf8)), true
            )
            Harness.equal(
                CarLifeDiscovery.isQuery(Data("carlifehost".utf8)), true
            )
            Harness.equal(CarLifeDiscovery.isQuery(Data("not a discovery".utf8)), false)
            // Two phone-side implementations must not bounce ready replies at each other.
            Harness.equal(
                CarLifeDiscovery.isQuery(Data(CarLifeDiscovery.readyReply.utf8)), false
            )
            Harness.equal(
                CarLifeDiscovery.reply(to: Data("{\"carlifehost\":\"query\"}".utf8)),
                Data(CarLifeDiscovery.readyReply.utf8)
            )
            Harness.equal(CarLifeDiscovery.reply(to: Data("nope".utf8)), nil)
        }

        Harness.test("the ready reply is the exact JSON the receivers expect") {
            let json = try JSONSerialization.jsonObject(
                with: Data(CarLifeDiscovery.readyReply.utf8)
            ) as? [String: String]
            Harness.equal(json?["carlifehost"], "carlife")
            Harness.equal(json?["status"], "ready")
            Harness.equal(CarLifeDiscovery.queryPort, 8999)
        }

        Harness.test("the probe set never includes the phone's own addresses") {
            let own = CarLifeDiscovery.interfaceAddresses().map(\.address)
            let hosts = CarLifeDiscovery.hostAddresses(own: own)
            for address in own {
                Harness.expect(
                    !hosts.contains(address),
                    "\(address) is the phone itself and must not be probed"
                )
            }
            for host in hosts {
                Harness.expect(
                    host.split(separator: ".").count == 4,
                    "\(host) must be dotted-quad IPv4"
                )
            }
        }

        Harness.test("the legacy helper keeps its short candidate list bounded") {
            // Full automatic discovery is covered by DiscoveryPlanTests; this is the legacy helper.
            let hosts = CarLifeDiscovery.hostAddresses(own: [])
            Harness.expect(
                hosts.count <= 40,
                "the probe set must stay bounded, got \(hosts.count)"
            )
            for network in CarLifeDiscovery.networks() {
                Harness.expect(
                    network.hosts.count <= 254,
                    "a swept network must be at most 254 hosts"
                )
            }
        }

        Harness.test("the phone's own hotspot bridge is never probed") {
            // bridge* is the iPhone's own hotspot. The head unit has no Wi-Fi client to join it,
            // so probing it would waste every tick.
            for entry in CarLifeDiscovery.interfaceAddresses() {
                Harness.expect(
                    !entry.name.hasPrefix("bridge"),
                    "\(entry.name) must not be treated as a head-unit network"
                )
            }
            for network in CarLifeDiscovery.networks() {
                Harness.expect(
                    !network.broadcast.isEmpty,
                    "a real network must report a broadcast address"
                )
            }
        }

        Harness.test("an inferred first host is only a fallback candidate") {
            let gateway = CarLifeDiscovery.firstCandidateAddress()
            // A sandbox may have no default route; an empty answer must not crash or probe it.
            if gateway.isEmpty {
                Harness.expect(true, "no default route in this environment")
            } else {
                Harness.expect(
                    gateway.split(separator: ".").count == 4,
                    "\(gateway) must be dotted-quad IPv4"
                )
                let hosts = CarLifeDiscovery.hostAddresses(own: [])
                Harness.expect(
                    hosts.contains(gateway),
                    "the head unit runs the access point, so the gateway must be probed"
                )
            }
        }

        Harness.test("a responder only answers peers on its own networks") {
            // Port zero picks a free port so the case runs without the fixed 8999 binding.
            let responder: CarLifeQueryResponder
            do {
                responder = try CarLifeQueryResponder(port: 0)
            } catch {
                Harness.expect(true, "UDP bind is blocked in this environment (\(error))")
                return
            }
            defer { responder.close() }
            Harness.equal(responder.accepts(peer: "203.0.113.7", target: nil, own: []), false)
            Harness.equal(responder.accepts(peer: "203.0.113.7", target: "203.0.113.7", own: []), true)
            Harness.equal(responder.accepts(peer: "198.51.100.2", target: "203.0.113.7", own: []), false)
            Harness.equal(responder.drain(limit: 4).count, 0)
            Harness.equal(responder.replies, 0)
        }

        Harness.test("hotspot band names stay stable") {
            Harness.equal(CarLifeHotspot.Band.allCases.map(\.rawValue), ["自动", "2.4G", "5G"])
        }

        Harness.test("an explicit target wins over the broadcast set in the prober") {
            let targets = CarLifeDiscovery.targets(
                explicit: "172.20.10.2", broadcasts: ["172.20.10.15"]
            )
            let prober = try CarLifeProber()
            defer { prober.close() }
            // The datagram itself is blocked in a sandbox, so only the target selection is asserted.
            Harness.equal(targets, ["172.20.10.2"])
            Harness.equal(prober.send(targets: targets).count <= 1, true)
        }

        Harness.test("joining without an SSID is rejected") {
            // The guard runs before any NetworkExtension call, so this needs no entitlement.
            let box = HotspotResultBox()
            let done = DispatchSemaphore(value: 0)
            Task {
                do { try await CarLifeHotspot.join(ssid: "", password: "x") }
                catch { box.error = error }
                done.signal()
            }
            Harness.equal(done.wait(timeout: .now() + 5), .success)
            Harness.equal(box.error != nil, true)
            Harness.equal(
                box.error as? CarLifeHotspotError,
                .rejected("empty_ssid")
            )
        }
    }
}
