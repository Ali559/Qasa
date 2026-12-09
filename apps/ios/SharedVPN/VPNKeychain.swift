import CryptoKit
import Foundation
import Security

/// What the tunnel extension needs from the keychain, readable after the first unlock since
/// boot (on-demand starts happen while the phone is locked): a copy of the license token and
/// the WireGuard private key. Vault keys stay in `VaultKeychainStore`, unlocked-only.
nonisolated enum VPNKeychain {
    private static let service = "qasa.vpn"
    private static let tokenAccount = "licenseToken"
    private static let keyAccount = "wireguardPrivateKey"

    static var token: String? {
        get { read(tokenAccount).flatMap { String(data: $0, encoding: .utf8) } }
        set { write(newValue.map { Data($0.utf8) }, tokenAccount) }
    }

    /// Keeps the copy in step with the app's license token. A nil read (the phone is locked,
    /// or the app has no token yet) leaves the copy alone; sign-out clears it explicitly.
    static func adoptToken(_ appToken: String?) {
        guard let appToken, appToken != token else { return }
        token = appToken
    }

    static var hasKey: Bool { read(keyAccount)?.count == 32 }

    /// 32 raw bytes (Curve25519 / X25519, WireGuard's key format); made on first use.
    static func privateKey() -> Data {
        if let key = read(keyAccount), key.count == 32 { return key }
        let key = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        write(key, keyAccount)
        return key
    }

    static func publicKeyBase64() -> String {
        // The stored bytes came from CryptoKit, so they always parse.
        let key = try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey())
        return key.publicKey.rawRepresentation.base64EncodedString()
    }

    static func clear() {
        write(nil, tokenAccount)
        write(nil, keyAccount)
    }

    // Shared access group first, then the app-private item, like `VaultKeychainStore`.

    private static func query(_ account: String, shared: Bool) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if shared { q[kSecAttrAccessGroup as String] = AppGroup.keychainAccessGroup }
        return q
    }

    private static func read(_ account: String) -> Data? {
        for shared in [true, false] {
            var q = query(account, shared: shared)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data {
                return data
            }
        }
        return nil
    }

    private static func write(_ value: Data?, _ account: String) {
        SecItemDelete(query(account, shared: true) as CFDictionary)
        SecItemDelete(query(account, shared: false) as CFDictionary)
        guard let value else { return }
        for shared in [true, false] {
            var q = query(account, shared: shared)
            q[kSecValueData as String] = value
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            if SecItemAdd(q as CFDictionary, nil) == errSecSuccess { return }
        }
        assertionFailure("VPN keychain write failed for \(account)")
    }
}
