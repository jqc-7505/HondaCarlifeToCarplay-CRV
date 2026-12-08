import Foundation
#if canImport(CarLifeKit)
@testable import CarLifeKit
#endif

enum WiFiProfileTests {
    static func run() {
        Harness.test("multiple Wi-Fi profiles and selection survive a new store instance") {
            let name = "xingge.profiles.test." + UUID().uuidString
            let defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            let store = CarLifeWiFiProfileStore(defaults: defaults)
            let desk = try store.prepare(ssid: "Desk", channel: 36)
            store.commit(desk)
            let car = try store.prepare(ssid: "Car", channel: 149)
            store.commit(car)
            Harness.equal(store.profiles.count, 2)
            Harness.expect(store.select(desk.id), "desk profile selectable")
            let restored = CarLifeWiFiProfileStore(defaults: defaults)
            Harness.equal(restored.selected, desk)
            Harness.equal(restored.profiles.map(\.ssid), ["Desk", "Car"])
            Harness.expect(restored.select(car.id), "car profile selectable")
            Harness.equal(CarLifeWiFiProfileStore(defaults: defaults).selected?.channel, 149)
            Harness.expect(!restored.select(UUID()), "unknown selection is rejected")
            Harness.equal(restored.selectedID, car.id)
        }
        Harness.test("editing updates identity and duplicate names cannot overwrite another profile") {
            let name = "xingge.profiles.test." + UUID().uuidString
            let defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            let store = CarLifeWiFiProfileStore(defaults: defaults)
            let first = try store.prepare(ssid: "Desk", channel: 36); store.commit(first)
            let changed = try store.prepare(id: first.id, ssid: "Home", channel: 44); store.commit(changed)
            Harness.equal(store.profiles.count, 1)
            Harness.equal(changed.id, first.id)
            Harness.equal(store.selected?.ssid, "Home")
            let duplicate = try store.prepare(ssid: "Home", channel: 48); store.commit(duplicate)
            Harness.equal(store.profiles.count, 1)
            Harness.equal(store.selected?.channel, 48)
            let second = try store.prepare(ssid: "Car", channel: 149); store.commit(second)
            Harness.throwsError({ _ = try store.prepare(id: first.id, ssid: "Car", channel: 36) }, "do not overwrite Car while renaming Home")
            Harness.equal(store.profiles.count, 2)
            Harness.equal(store.remove(second.id), second)
            Harness.equal(store.selectedID, first.id)
            Harness.equal(CarLifeWiFiProfileStore(defaults: defaults).selectedID, first.id)
            _ = store.remove(first.id)
            Harness.equal(CarLifeWiFiProfileStore(defaults: defaults).profiles.count, 0)
            Harness.equal(store.selectedID, nil)
        }
        Harness.test("invalid profile drafts never change persisted state and record has no password") {
            let name = "xingge.profiles.test." + UUID().uuidString
            let defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            let store = CarLifeWiFiProfileStore(defaults: defaults)
            Harness.throwsError({ _ = try store.prepare(ssid: "  ", channel: 36) }, "empty SSID")
            Harness.throwsError({ _ = try store.prepare(ssid: String(repeating: "网", count: 11), channel: 36) }, "SSID length is bytes, not characters")
            Harness.throwsError({ _ = try store.prepare(ssid: "Desk", channel: 0) }, "zero channel")
            Harness.equal(store.profiles.count, 0)
            let p = try store.prepare(ssid: "  Desk  ", channel: 36); store.commit(p)
            Harness.equal(p.ssid, "Desk")
            let values = defaults.persistentDomain(forName: name)!
            let key = values.keys.first { values[$0] is Data }!
            let data = values[key] as! Data
            let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            let profile = (json["profiles"] as! [[String: Any]])[0]
            Harness.equal(Set(profile.keys), Set(["id", "ssid", "channel"]))
            defaults.set(Data([0xff]), forKey: key)
            Harness.equal(CarLifeWiFiProfileStore(defaults: defaults).profiles.count, 0)
        }
    }
}
