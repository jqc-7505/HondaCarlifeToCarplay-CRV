import Foundation
@testable import CarLifeKit

enum ProjectionLaunchTests {
    static func run() {
        Harness.test("projection URLs accept host, path and case-insensitive forms") {
            Harness.equal(CarLifeProjectionURL.parse(URL(string: "xingge-carlife://start")!), .start)
            Harness.equal(CarLifeProjectionURL.parse(URL(string: "xingge-carlife://stop")!), .stop)
            Harness.equal(CarLifeProjectionURL.parse(URL(string: "xingge-carlife://diagnostics")!), .diagnostics)
            Harness.equal(CarLifeProjectionURL.parse(URL(string: "xingge-carlife:///start")!), .start)
            Harness.equal(CarLifeProjectionURL.parse(URL(string: "XINGGE-CARLIFE://START")!), .start)
            Harness.equal(CarLifeProjectionURL.parse(URL(string: "xingge-carlife:start")!), .start)
        }

        Harness.test("projection URLs reject foreign schemes and unknown commands") {
            Harness.equal(CarLifeProjectionURL.parse(URL(string: "https://start")!), nil)
            Harness.equal(CarLifeProjectionURL.parse(URL(string: "xingge-carlife://unknown")!), nil)
            Harness.equal(CarLifeProjectionURL.parse(URL(string: "xingge-carlife://")!), nil)
        }

        Harness.test("launch auto-start requires the switch, a saved network and a stopped link") {
            Harness.equal(CarLifeLaunchPolicy.shouldAutoStartOnLaunch(
                enabled: true, alreadyRunning: false, hasSavedWiFi: true), true)
            Harness.equal(CarLifeLaunchPolicy.shouldAutoStartOnLaunch(
                enabled: false, alreadyRunning: false, hasSavedWiFi: true), false)
            Harness.equal(CarLifeLaunchPolicy.shouldAutoStartOnLaunch(
                enabled: true, alreadyRunning: true, hasSavedWiFi: true), false)
            Harness.equal(CarLifeLaunchPolicy.shouldAutoStartOnLaunch(
                enabled: true, alreadyRunning: false, hasSavedWiFi: false), false)
        }

        Harness.test("accessory auto-start requires a matching CarLife protocol") {
            Harness.equal(CarLifeLaunchPolicy.shouldAutoStartOnAccessory(
                enabled: true, alreadyRunning: false, hasSavedWiFi: true,
                matchedProtocols: ["com.honda.carlife"]), true)
            Harness.equal(CarLifeLaunchPolicy.shouldAutoStartOnAccessory(
                enabled: true, alreadyRunning: false, hasSavedWiFi: true,
                matchedProtocols: []), false)
            Harness.equal(CarLifeLaunchPolicy.shouldAutoStartOnAccessory(
                enabled: false, alreadyRunning: false, hasSavedWiFi: true,
                matchedProtocols: ["com.honda.carlife"]), false)
            Harness.equal(CarLifeLaunchPolicy.shouldAutoStartOnAccessory(
                enabled: true, alreadyRunning: true, hasSavedWiFi: true,
                matchedProtocols: ["com.honda.carlife"]), false)
        }

        Harness.test("Wi-Fi wait is bounded and stops as soon as an address appears") {
            Harness.equal(CarLifeLaunchPolicy.shouldWaitForWiFi(attempt: 0, hasWiFiAddress: false), true)
            Harness.equal(CarLifeLaunchPolicy.shouldWaitForWiFi(
                attempt: CarLifeLaunchPolicy.maxWiFiWaitAttempts - 1, hasWiFiAddress: false), true)
            Harness.equal(CarLifeLaunchPolicy.shouldWaitForWiFi(
                attempt: CarLifeLaunchPolicy.maxWiFiWaitAttempts, hasWiFiAddress: false), false)
            Harness.equal(CarLifeLaunchPolicy.shouldWaitForWiFi(attempt: 3, hasWiFiAddress: true), false)
        }

        Harness.test("a pending intent command is consumed exactly once") {
            let suite = "ProjectionLaunchTests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            CarLifePendingProjectionCommand.store(.start, defaults: defaults)
            Harness.equal(CarLifePendingProjectionCommand.take(defaults: defaults), .start)
            Harness.equal(CarLifePendingProjectionCommand.take(defaults: defaults), nil)
        }
    }
}
