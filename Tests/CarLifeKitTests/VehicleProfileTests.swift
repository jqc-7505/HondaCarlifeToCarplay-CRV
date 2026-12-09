import Foundation
@testable import CarLifeKit

/// Vehicle presets are pure policy, so they are verified on the host before any
/// real-car session. Nothing here claims the CR-V handshake works on a vehicle.
enum VehicleProfileTests {
    private static func isolatedDefaults() -> UserDefaults {
        let suite = "VehicleProfileTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    static func run() {
        Harness.test("shipped defaults keep the upstream behaviour unchanged") {
            let defaults = isolatedDefaults()
            Harness.equal(CarLifeVehicleProfileStore.profile(defaults), .integra2023)
            Harness.equal(CarLifeVehicleProfileStore.videoTier(defaults), .hd720p30)
            Harness.equal(CarLifeVehicleProfileStore.usbProtocolPreference(defaults), .documentedFirst)
            Harness.equal(CarLifeVehicleProfile.integra2023.usbProtocolPreference, .documentedFirst)
            Harness.equal(CarLifeVehicleProfile.integra2023.isExperimental, false)
            Harness.equal(CarLifeVideoTier.hd720p30.width, 1280)
            Harness.equal(CarLifeVideoTier.hd720p30.height, 720)
            Harness.equal(CarLifeVideoTier.hd720p30.fps, 30)
        }

        Harness.test("the CR-V 2023 preset is explicitly experimental and prefers Honda EA strings") {
            let crv = CarLifeVehicleProfile.crv2023
            Harness.equal(crv.usbProtocolPreference, .hondaFirst)
            Harness.equal(crv.isExperimental, true)
            Harness.expect(crv.headUnit.contains("10.1"), "CR-V head unit names the 10.1 inch screen")
            Harness.expect(crv.verificationNote.contains("没有任何 CR-V 实车日志"),
                           "the preset must not claim real-car verification")
            Harness.expect(CarLifeVehicleProfile.integra2023.verificationNote.contains("尚未通过"),
                           "the upstream preset also documents its unverified USB handshake")
        }

        Harness.test("hondaFirst reorders only reported protocols and never invents one") {
            let declared = [
                "com.baidu.CarLifeVehicleProtocol",
                "com.honda.displayaudio.carlife",
                "com.honda.carlife",
                "com.baidu.carlife.iphone",
            ]
            let standard = CarLifeAccessoryProtocols.prioritised(declared)
            Harness.equal(standard.first, Optional("com.baidu.CarLifeVehicleProtocol"))
            Harness.equal(standard, declared)

            let honda = CarLifeAccessoryProtocols.prioritised(declared, preference: .hondaFirst)
            Harness.equal(Array(honda.prefix(2)), ["com.honda.displayaudio.carlife", "com.honda.carlife"])
            Harness.expect(honda.last == "com.baidu.carlife.iphone", ".iphone candidates stay last")
            Harness.equal(Set(honda), Set(declared))

            let reported = ["com.honda.carlife", "com.baidu.CarLifeVehicleProtocol"]
            Harness.equal(
                CarLifeAccessoryProtocols.matching(declared: declared, reported: reported,
                                                   preference: .hondaFirst),
                ["com.honda.carlife", "com.baidu.CarLifeVehicleProtocol"])
            Harness.equal(
                CarLifeAccessoryProtocols.matching(declared: declared, reported: reported),
                ["com.baidu.CarLifeVehicleProtocol", "com.honda.carlife"])
            // Case-sensitive exact matching still applies.
            Harness.equal(
                CarLifeAccessoryProtocols.matching(declared: declared,
                                                   reported: ["COM.HONDA.CARLIFE"],
                                                   preference: .hondaFirst), [] as [String])
        }

        Harness.test("every video tier validates against CarLifeConfig") {
            for tier in CarLifeVideoTier.allCases {
                Harness.expect(tier.isValid, "\(tier.rawValue) must satisfy both config validators")
                var config = CarLifeConfig()
                config.maxWidth = tier.width
                config.maxHeight = tier.height
                config.fps = tier.fps
                try config.validate()
            }
        }

        Harness.test("applyVideoTier drives the negotiation ceiling from the saved tier") {
            let defaults = isolatedDefaults()
            CarLifeVehicleProfileStore.setVideoTier(.fullHD1080p60, defaults)
            var config = CarLifeConfig()
            CarLifeDrivingPolicy.applyVideoTier(to: &config, defaults: defaults)
            Harness.equal(config.maxWidth, 1920)
            Harness.equal(config.maxHeight, 1080)
            Harness.equal(config.fps, 60)
            try config.validate()
        }

        Harness.test("preset persistence, manual override and fallback on corrupt values") {
            let defaults = isolatedDefaults()
            CarLifeVehicleProfileStore.setProfile(.crv2023, defaults)
            Harness.equal(CarLifeVehicleProfileStore.profile(defaults), .crv2023)
            Harness.equal(CarLifeVehicleProfileStore.usbProtocolPreference(defaults), .hondaFirst)

            CarLifeVehicleProfileStore.setUSBProtocolPreference(.documentedFirst, defaults)
            Harness.equal(CarLifeVehicleProfileStore.usbProtocolPreference(defaults), .documentedFirst)

            // A preset switch drops the manual override so the preset's own ordering applies.
            CarLifeVehicleProfileStore.setProfile(.integra2023, defaults)
            Harness.equal(CarLifeVehicleProfileStore.usbProtocolPreference(defaults), .documentedFirst)

            defaults.set("not-a-profile", forKey: CarLifeVehicleProfileStore.profileKey)
            defaults.set("not-a-tier", forKey: CarLifeVehicleProfileStore.videoTierKey)
            defaults.set("not-a-preference", forKey: CarLifeVehicleProfileStore.protocolPreferenceKey)
            Harness.equal(CarLifeVehicleProfileStore.profile(defaults), .integra2023)
            Harness.equal(CarLifeVehicleProfileStore.videoTier(defaults), .hd720p30)
            Harness.equal(CarLifeVehicleProfileStore.usbProtocolPreference(defaults), .documentedFirst)
        }
    }
}
