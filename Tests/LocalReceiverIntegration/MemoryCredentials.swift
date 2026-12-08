// Integration fixture only. The production NWListener, receiver, RTSP parser and media engine
// are compiled unchanged; only persistence is replaced to avoid touching the user's Keychain.
import Foundation
import CryptoKit

final class AirPlayCredentials {
    let signingKey = Curve25519.Signing.PrivateKey()
    let identifier = "local-receiver-integration"
    private var controllers: [String: Data] = [:]
    init() throws {}
    func controller(_ identifier: String) throws -> Curve25519.Signing.PublicKey? {
        guard let data = controllers[identifier] else { return nil }
        return try Curve25519.Signing.PublicKey(rawRepresentation: data)
    }
    func saveController(_ identifier: String, key: Data) throws {
        if let old = controllers[identifier], old != key {
            throw ProtocolError.malformed("fixture controller key changed")
        }
        controllers[identifier] = key
    }
}
