import CommonCrypto
import CryptoKit
import Foundation
import Network
import Security

/// The pairing code, the key made from it, and the encrypted connection settings.
nonisolated enum SyncSecurity {
    // No 0/O, 1/I/L or U, which are easy to misread.
    private static let alphabet = Array("23456789ABCDEFGHJKMNPQRSTVWXYZ")
    static let codeLength = 10

    static func makeCode() -> String {
        var generator = SystemRandomNumberGenerator()
        return String((0..<codeLength).map { _ in alphabet.randomElement(using: &generator)! })
    }

    static func normalize(_ code: String) -> String { String(code.uppercased().filter(alphabet.contains)) }

    static func display(_ code: String) -> String { code.count == codeLength ? "\(code.prefix(5))-\(code.suffix(5))" : code }

    /// Deliberately slow, so the code can't practically be guessed from recorded traffic.
    static func key(from code: String) async -> Data {
        await Task.detached(priority: .userInitiated) {
            let salt = Array("com.rohanbatra.MusicAgenda.sync.v1".utf8)
            var key = [UInt8](repeating: 0, count: 32)
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), code, code.utf8.count, salt, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &key, key.count)
            return Data(key)
        }.value
    }

    /// TLS using the shared key: a device without the code can neither connect nor read anything.
    static func parameters(key: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let identity = Data("MusicAgenda".utf8)
        key.withUnsafeBytes { keyBytes in
            identity.withUnsafeBytes { identityBytes in
                sec_protocol_options_add_pre_shared_key(options, DispatchData(bytes: keyBytes) as __DispatchData,
                                                        DispatchData(bytes: identityBytes) as __DispatchData)
            }
        }
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)

        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        let parameters = NWParameters(tls: tls, tcp: tcp)
        // Also connect directly between devices, for networks that keep them apart.
        parameters.includePeerToPeer = true
        return parameters
    }

    // MARK: Keychain

    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.rohanbatra.MusicAgenda.sync", kSecAttrAccount: account]
    }

    static func load(_ account: String) -> Data? {
        var result: CFTypeRef?
        let request = query(account).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        return SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
    }

    @discardableResult
    static func store(_ data: Data?, as account: String) -> Bool {
        SecItemDelete(query(account) as CFDictionary)
        guard let data else { return true }
        let item = query(account).merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
