import Foundation
import XCTest
@testable import LocalCarPlayCore

final class BonjourAdvertisementTests: XCTestCase {
    func testServiceRecordMatchesUpstreamFields() throws {
        let record = try CarPlayBonjourAdvertisement.record(deviceID: "02:03:04:05:06:07", features: 0x615653aee2,
            identifier: "fixture-receiver", publicKey: Data(repeating: 0xab, count: 32))
        XCTAssertEqual(record["deviceid"], "02:03:04:05:06:07")
        XCTAssertEqual(record["features"], "0x5653aee2,0x61")
        XCTAssertEqual(record["pi"], "fixture-receiver")
        XCTAssertEqual(record["pk"], String(repeating: "ab", count: 32))
        XCTAssertEqual(record["model"], "TDSCarKit1,1")
        XCTAssertEqual(record["protovers"], "1.1")
        XCTAssertEqual(record["srcvers"], "509.11")
        XCTAssertEqual(Set(record.keys), Set(["deviceid", "features", "pi", "pk", "model", "protovers", "srcvers", "flags"]))
    }
    func testRejectsMalformedMetadata() throws {
        XCTAssertThrowsError(try CarPlayBonjourAdvertisement.record(deviceID: "not-a-mac", features: 0, identifier: "id", publicKey: Data(count: 32)))
        XCTAssertThrowsError(try CarPlayBonjourAdvertisement.record(deviceID: "02:03:04:05:06:07", features: 0, identifier: "", publicKey: Data(count: 32)))
        XCTAssertThrowsError(try CarPlayBonjourAdvertisement.record(deviceID: "02:03:04:05:06:07", features: 0, identifier: "id", publicKey: Data(count: 31)))
    }
    func testAppDeclaresExactlyThePublishedService() throws {
        let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("App/Info.plist")
        let values = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as! [String: Any]
        XCTAssertTrue((values["NSBonjourServices"] as? [String] ?? []).contains(CarPlayBonjourAdvertisement.serviceType))
        // A release bump must not break the Bonjour capability test. Validate the format
        // rather than pinning an unrelated older app version.
        let version = values["CFBundleShortVersionString"] as? String ?? ""
        XCTAssertNotNil(version.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression))
        XCTAssertTrue((values["UIBackgroundModes"] as? [String] ?? []).contains("audio"))
    }
}
