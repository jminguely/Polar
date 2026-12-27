import Foundation
import Security
import CryptoKit

/// Manages a shared 256-bit group secret stored in iCloud Keychain (`kSecAttrSynchronizable = true`)
/// so Polar devices signed into the same Apple ID authenticate local Wi-Fi / Bonjour peer handoffs
/// automatically with zero pairing UI and zero exposure to strangers on public Wi-Fi.
public enum KeychainPeerSecret {
    private static let service = "ch.minguely.polar.peer-sync"
    private static let account = "peer_group_secret_v1"

    public static func getOrCreateSecret() -> String {
        if let existing = readSecret(synchronizable: true) ?? readSecret(synchronizable: false) {
            return existing
        }

        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let generated = bytes.map { String(format: "%02x", $0) }.joined()

        if !saveSecret(generated, synchronizable: true) {
            _ = saveSecret(generated, synchronizable: false)
        }
        return generated
    }

    public static func shortFingerprint(for secret: String) -> String {
        let digest = SHA256.hash(data: Data(secret.utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    private static func readSecret(synchronizable: Bool) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        if synchronizable {
            query[kSecAttrSynchronizable as String] = kCFBooleanTrue
        }

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    private static func saveSecret(_ secret: String, synchronizable: Bool) -> Bool {
        let data = Data(secret.utf8)
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        if synchronizable {
            query[kSecAttrSynchronizable as String] = kCFBooleanTrue
        }

        SecItemDelete(query as CFDictionary)
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }
}
