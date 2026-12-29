import Foundation
import Security

/// Small values that must never lie in a file: the connection with its keys. Every failure is thrown, because "there is nothing" and "it cannot
/// be read now" lead to very different things.
public protocol SecretStore: Sendable {
    func get(_ name: String) throws -> Data?
    /// nil removes it.
    func set(_ name: String, _ value: Data?) throws
}

/// Only on this device and only while it is unlocked: not in a backup, not in iCloud.
public struct KeychainSecrets: SecretStore {
    private let service: String
    public init(service: String) { self.service = service }

    private func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name, kSecUseDataProtectionKeychain: true]
    }
    public func get(_ name: String) throws -> Data? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query(name).merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else { throw RemoteError(.locked, "keychain \(status)") }
        return data
    }
    public func set(_ name: String, _ value: Data?) throws {
        guard let value else {
            let status = SecItemDelete(query(name) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw RemoteError(.locked, "keychain \(status)") }
            return
        }
        let new: [CFString: Any] = [kSecValueData: value, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query(name) as CFDictionary, new as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query(name).merging(new) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw RemoteError(.locked, "keychain \(status)") }
    }
}
