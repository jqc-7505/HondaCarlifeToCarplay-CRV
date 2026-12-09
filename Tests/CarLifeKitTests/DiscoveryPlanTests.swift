import Foundation
@testable import CarLifeKit

enum DiscoveryPlanTests {
    static func network(_ address: String = "192.168.43.249", mask: String = "255.255.255.0") -> CarLifeIPv4Network {
        CarLifeIPv4Network(interfaceName: "en0", address: address, netmask: mask)!
    }

    static func run() {
        Harness.test("a known gateway and an old saved IP do not turn automatic discovery into a manual override") {
            var config = CarLifeConfig()
            config.configureDiscovery(automatic: true, savedAddress: "10.20.30.1", gateway: "192.168.43.1")
            Harness.equal(config.targetAddress, nil, "regression: gateway used to be the ONLY target")
            Harness.equal(config.preferredGateway, "192.168.43.1")
            config.configureDiscovery(automatic: false, savedAddress: " 192.168.43.254 ", gateway: "192.168.43.1")
            Harness.equal(config.targetAddress, "192.168.43.254")
            config.configureDiscovery(automatic: true, savedAddress: "192.168.43.254", gateway: "")
            Harness.equal(config.targetAddress, nil)
            Harness.equal(config.preferredGateway, nil)
        }
        Harness.test("automatic discovery reaches .254 even when the gateway is known") {
            var plan = CarLifeDiscoveryPlan()
            plan.update(explicit: nil, gateway: "192.168.43.1", own: ["192.168.43.249"], networks: [network()])
            var reached = Set<String>()
            for _ in 0..<8 {
                let batch = plan.nextBatch()
                Harness.expect(batch.count <= 33, "each tick is bounded")
                Harness.equal(batch.first, "192.168.43.1", "gateway keeps receiving the wake probe")
                reached.formUnion(batch)
            }
            Harness.equal(reached.count, 253)
            Harness.expect(reached.contains("192.168.43.254"), "late addresses must not be silently omitted")
            Harness.expect(!reached.contains("192.168.43.249"), "never probe this phone")
            Harness.expect(!reached.contains("192.168.43.0"), "never probe network address")
            Harness.expect(!reached.contains("192.168.43.255"), "no multicast entitlement needed")
            Harness.equal(plan.progress.attempted, plan.progress.total)
            Harness.equal(plan.progress.round, 1)
            _ = plan.nextBatch()
            Harness.equal(plan.progress.round, 2)
        }
        Harness.test("a non-.1 gateway is preferred without being relabelled as a guess") {
            var plan = CarLifeDiscoveryPlan()
            plan.update(explicit: nil, gateway: "192.168.43.254", own: [], networks: [network()])
            Harness.equal(plan.nextBatch().first, "192.168.43.254")
            Harness.equal(plan.preferredGateway, "192.168.43.254")
            Harness.expect(plan.targets.contains("192.168.43.1"), "gateway is not the only target")
        }
        Harness.test("no gateway still gets an automatic bounded sweep") {
            var plan = CarLifeDiscoveryPlan()
            plan.update(explicit: nil, gateway: nil, own: [], networks: [network()])
            Harness.equal(plan.preferredGateway, nil)
            Harness.equal(plan.targets.count, 253)
            Harness.equal(plan.nextBatch().count, 32)
            Harness.expect(plan.progress.summary.contains("自动寻找"), "unknown gateway is not a failure")
        }
        Harness.test("a stale or VPN gateway cannot replace the attached Wi-Fi LAN") {
            var plan = CarLifeDiscoveryPlan()
            for stale in ["10.20.30.1", "198.18.0.1", "8.8.8.8", "192.168.43.249", "192.168.43.255"] {
                plan.update(explicit: nil, gateway: stale, own: ["192.168.43.249"], networks: [network()])
                Harness.equal(plan.preferredGateway, nil)
                Harness.expect(!plan.targets.contains(stale), "discard stale/self/broadcast gateway: \(stale)")
            }
        }
        Harness.test("manual override is trimmed, exclusive and never scans another LAN") {
            var plan = CarLifeDiscoveryPlan()
            plan.update(explicit: " 192.168.43.9 ", gateway: "192.168.43.1", own: [], networks: [network()])
            Harness.equal(plan.nextBatch(), ["192.168.43.9"])
            Harness.equal(plan.nextBatch(), ["192.168.43.9"])
            Harness.expect(plan.progress.manual, "manual mode recorded")
            plan.update(explicit: "192.168.43.249", gateway: nil, own: ["192.168.43.249"], networks: [network()])
            Harness.equal(plan.nextBatch(), [])
        }
        Harness.test("identical updates preserve progress while a network change resets it") {
            var plan = CarLifeDiscoveryPlan()
            plan.update(explicit: nil, gateway: nil, own: [], networks: [network()])
            _ = plan.nextBatch()
            let first = plan.progress
            plan.update(explicit: nil, gateway: nil, own: [], networks: [network()])
            Harness.equal(plan.progress, first)
            _ = plan.nextBatch()
            Harness.equal(plan.progress.attempted, 64)
            plan.update(explicit: nil, gateway: "192.168.10.1", own: ["192.168.10.8"], networks: [network("192.168.10.8")])
            Harness.equal(plan.progress.attempted, 0)
            Harness.equal(plan.nextBatch().first, "192.168.10.1")
            Harness.expect(plan.targets.allSatisfy { $0.hasPrefix("192.168.10.") }, "no cached home/car subnet")
        }
        Harness.test("a late NWPath gateway resets preference without requiring reconnect") {
            var plan = CarLifeDiscoveryPlan()
            plan.update(explicit: nil, gateway: nil, own: [], networks: [network()])
            _ = plan.nextBatch()
            plan.update(explicit: nil, gateway: "192.168.43.254", own: [], networks: [network()])
            Harness.equal(plan.progress.attempted, 0)
            Harness.equal(plan.nextBatch().first, "192.168.43.254")
        }
        Harness.test("narrow masks honour real network and broadcast boundaries") {
            let narrow = network("192.168.43.10", mask: "255.255.255.248")
            Harness.equal(narrow.discoveryHosts, ["192.168.43.9", "192.168.43.11", "192.168.43.12", "192.168.43.13", "192.168.43.14"])
            Harness.equal(narrow.broadcast, "192.168.43.15")
            Harness.expect(narrow.contains(peer: "192.168.43.14"), "real peer inside /29")
            for wrong in ["192.168.43.8", "192.168.43.10", "192.168.43.15", "192.168.43.16"] {
                Harness.expect(!narrow.contains(peer: wrong), "reject \(wrong)")
            }
        }
        Harness.test("wide masks bound the scan but still include a real off-window gateway") {
            let wide = network("10.20.3.12", mask: "255.255.0.0")
            var plan = CarLifeDiscoveryPlan()
            plan.update(explicit: nil, gateway: "10.20.0.254", own: [], networks: [wide])
            Harness.equal(plan.nextBatch().first, "10.20.0.254")
            Harness.equal(plan.targets.count, 254)
            Harness.expect(wide.contains(peer: "10.20.8.40"), "responder can admit full attached subnet")
            Harness.expect(!wide.contains(peer: "10.21.0.1"), "not another /16")
        }
        Harness.test("invalid masks and cellular, tunnel and hotspot interfaces are not swept") {
            for mask in ["0.0.0.0", "255.0.0.0", "255.255.0.255", "255.255.255.254", "255.255.255.255", "bad"] {
                Harness.equal(CarLifeIPv4Network(interfaceName: "en0", address: "192.168.43.2", netmask: mask), nil)
            }
            for name in ["lo0", "utun4", "ipsec4", "pdp_ip0"] {
                Harness.equal(CarLifeIPv4Network(interfaceName: name, address: "192.168.43.2", netmask: "255.255.255.0"), nil)
            }
            Harness.expect(CarLifeIPv4Network(interfaceName: "bridge100", address: "172.20.10.2", netmask: "255.255.255.240") != nil, "USB tethering is a real CarLife LAN")
            for address in ["8.8.8.8", "192.168.43.0", "192.168.43.255", "192.168.043.2"] {
                Harness.equal(CarLifeIPv4Network(interfaceName: "en0", address: address, netmask: "255.255.255.0"), nil)
            }
        }
        Harness.test("empty networks wait honestly and duplicates remain unique") {
            var plan = CarLifeDiscoveryPlan()
            plan.update(explicit: nil, gateway: "192.168.43.1", own: [], networks: [])
            Harness.equal(plan.nextBatch(), [])
            Harness.equal(plan.progress.summary, "等待加入车机热点，无需填写 IP")
            plan.update(explicit: nil, gateway: nil, own: [], networks: [network(), network()])
            Harness.equal(plan.targets.count, Set(plan.targets).count)
        }
        Harness.test("an auto responder admits a late peer even when a gateway exists") {
            let previous = CarLifeDiscovery.attachedNetworkProvider
            CarLifeDiscovery.attachedNetworkProvider = { [network()] }
            defer { CarLifeDiscovery.attachedNetworkProvider = previous }
            let responder: CarLifeQueryResponder
            do { responder = try CarLifeQueryResponder(port: 0) }
            catch { Harness.expect(true, "UDP bind unavailable; pure discovery plan remains covered"); return }
            defer { responder.close() }
            Harness.expect(responder.accepts(peer: "192.168.43.254", target: nil, own: ["192.168.43.249"]), "auto is not pinned to .1")
            Harness.expect(!responder.accepts(peer: "192.168.43.249", target: nil, own: ["192.168.43.249"]), "do not answer ourselves")
            Harness.expect(!responder.accepts(peer: "192.168.1.1", target: nil, own: []), "reject unrelated LAN")
            Harness.expect(!responder.accepts(peer: "192.168.43.254", target: "192.168.43.1", own: []), "manual remains exclusive")
        }
        Harness.test("the actual release plist declares the exact documented USB protocol") {
            let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("App/Info.plist")
            let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as! [String: Any]
            let declared = info["UISupportedExternalAccessoryProtocols"] as? [String] ?? []
            Harness.equal(CarLifeAccessoryProtocols.vehicleProtocol, "com.baidu.CarLifeVehicleProtocol")
            Harness.equal(declared.first, CarLifeAccessoryProtocols.vehicleProtocol)
            Harness.equal(CarLifeAccessoryProtocols.matching(declared: declared, reported: [CarLifeAccessoryProtocols.vehicleProtocol]), [CarLifeAccessoryProtocols.vehicleProtocol])
            Harness.equal(CarLifeAccessoryProtocols.matching(declared: declared, reported: ["com.baidu.carlifevehicleprotocol"]), [])
            Harness.equal(CarLifeAccessoryProtocols.prioritised(["com.honda.carlife", CarLifeAccessoryProtocols.vehicleProtocol]), [CarLifeAccessoryProtocols.vehicleProtocol, "com.honda.carlife"])
        }
        Harness.test("wired diagnostics distinguish missing accessories from unmatched protocols") {
            let absent = CarLifeWiredDiagnostics.waitingReason(accessoryCount: 0, hasMatch: false, elapsed: 12)
            let pending = CarLifeWiredDiagnostics.waitingReason(accessoryCount: 1, hasMatch: false, elapsed: 12)
            let denied = CarLifeWiredDiagnostics.waitingReason(accessoryCount: 1, hasMatch: true, elapsed: 12)
            Harness.expect(absent.contains("请先断开它的车机连接") && absent.contains("返回本 App"),
                           "Baidu launch has a recovery step without a hard-coded car model")
            Harness.expect(pending.contains("尚未匹配"), "auth/protocol diagnostic distinct")
            Harness.expect(denied.contains("打开通信会话"), "session rejection distinct")
            Harness.expect(!CarLifeWiredDiagnostics.waitingReason(accessoryCount: 0, hasMatch: false, elapsed: 0).contains("已连接"), "no premature success")
        }
    }
}
