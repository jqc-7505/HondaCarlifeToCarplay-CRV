import XCTest
import Foundation
@testable import LocalCarPlayCore

final class LocalIdentityResourceTests: XCTestCase {
    func testBundledIdentityMatchesCertificate() throws {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("App/LocalIdentity")
        let identity = try AccessoryIdentity(certificateChain: Data(contentsOf: folder.appendingPathComponent("certificate.p7b")),
            leafCertificate: Data(contentsOf: folder.appendingPathComponent("leaf.cer")),
            privateKeyX963: Data(contentsOf: folder.appendingPathComponent("private.x963")))
        XCTAssertEqual(try identity.sign(challenge: Data(repeating: 1, count: 32)).count, 64)
        XCTAssertThrowsError(try identity.sign(challenge: Data(repeating: 1, count: 31)))
        print("BUNDLED_IDENTITY: CERTIFICATE_KEY_MATCH; SIGNATURE=64_BYTES")
    }
}
