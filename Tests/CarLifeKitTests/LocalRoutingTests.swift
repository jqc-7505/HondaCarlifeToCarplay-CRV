import Foundation
import Network
@testable import CarLifeKit

enum LocalRoutingTests {
    static func run() {
        Harness.test("proxy patch excludes only exact phone, car and discovery endpoints") {
            let routing = try CarLifeLocalRouting(phoneAddress: "10.20.30.107", headUnitAddress: "10.20.30.1")
            Harness.equal(routing.addresses, ["10.20.30.107", "10.20.30.1"])
            Harness.expect(routing.fragment.contains("10.20.30.107/32"), "own address present")
            Harness.expect(routing.fragment.contains("10.20.30.1/32"), "car address present")
            Harness.expect(routing.fragment.contains("224.0.0.251/32"), "mDNS discovery bypass")
            for forbidden in ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "0.0.0.0/0", "198.18.0.0/15", "100.64.0.0/10", "FINAL,", "dns-server", "[Proxy]"] {
                Harness.expect(!routing.fragment.contains(forbidden), "fragment must preserve company/global routes: \(forbidden)")
            }
            Harness.equal(routing.ruleLines.count, 6)
        }
        Harness.test("changing Wi-Fi produces a new exact route instead of a stale one") {
            let a = try CarLifeLocalRouting(phoneAddress: "192.168.43.249")
            let b = try CarLifeLocalRouting(phoneAddress: "10.20.30.107")
            Harness.expect(a.fragment.contains("192.168.43.249/32"), "car-hotspot own IP")
            Harness.expect(!b.fragment.contains("192.168.43.249"), "no stale car-hotspot IP")
            Harness.equal(try CarLifeLocalRouting(phoneAddress: "10.1.2.3").addresses, ["10.1.2.3"])
            Harness.equal(try CarLifeLocalRouting(phoneAddress: "172.16.0.5").addresses, ["172.16.0.5"])
            Harness.equal(try CarLifeLocalRouting(phoneAddress: "10.20.30.1", headUnitAddress: "10.20.30.1").addresses.count, 1)
        }
        Harness.test("invalid or public endpoints cannot create a bypass rule") {
            for invalid in ["", "127.0.0.1", "198.18.0.1", "100.64.0.1", "8.8.8.8", "192.168.0.999", "192.168.1.1/24", "192.168.1.1\nFINAL,DIRECT", "192.168.001.1", "172.32.0.1", "::1"] {
                Harness.throwsError({ _ = try CarLifeLocalRouting(phoneAddress: invalid) }, "reject \(invalid)")
            }
            Harness.throwsError({ _ = try CarLifeLocalRouting(phoneAddress: "10.20.30.1", headUnitAddress: "8.8.8.8") }, "reject public car target")
        }
        Harness.test("gateway comes from public NWPath endpoints and ignores VPN/public/IPv6 values") {
            let port = NWEndpoint.Port(rawValue: 1)!
            let endpoints: [NWEndpoint] = [
                .hostPort(host: .ipv4(IPv4Address("198.18.0.1")!), port: port),
                .hostPort(host: .ipv6(IPv6Address("::1")!), port: port),
                .hostPort(host: .ipv4(IPv4Address("192.168.43.1")!), port: port)]
            Harness.equal(CarLifeWiFiPathMonitor.privateIPv4Gateway(in: endpoints), "192.168.43.1")
            Harness.equal(CarLifeWiFiPathMonitor.privateIPv4Gateway(in: []), nil)
            Harness.equal(CarLifeWiFiPathMonitor.privateIPv4Gateway(in: [.hostPort(host: .ipv4(IPv4Address("8.8.8.8")!), port: port)]), nil)
        }
        Harness.test("feature capture preserves facts without inferring cluster support") {
            let data = CarLifeProtoWriter().number(1, 4)
                .data(2, CarLifeProtoWriter().text(1, "CONTENT_ENCRYPTION").number(2, 0).build())
                .data(2, CarLifeProtoWriter().text(1, "CONNECT_TYPE").number(2, 5).build())
                .data(2, CarLifeProtoWriter().text(1, "bad\nkey").number(2, 1).build())
                .data(2, CarLifeProtoWriter().text(1, "missing_value").build()).build()
            Harness.equal(try CarLifeReceiverFeatures.parse(data), [CarLifeReceiverFeature(key: "CONNECT_TYPE", value: 5),CarLifeReceiverFeature(key: "CONTENT_ENCRYPTION", value: 0)])
            Harness.equal(try CarLifeReceiverFeatures.parse(Data()), [])
            Harness.throwsError({ _ = try CarLifeReceiverFeatures.parse(Data([255])) }, "malformed feature payload")
        }
    }
}
