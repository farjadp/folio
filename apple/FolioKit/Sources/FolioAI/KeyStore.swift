import Foundation
import Security

public enum KeyStoreError: Error, Equatable { case failed(OSStatus) }

/// API keys in the Keychain of this device. They are not in a Folio backup, not in iCloud Keychain and not in a device backup
/// that is restored to another device.
public struct KeyStore: Sendable {
    private let service: String
    public init(service: String = "app.folio.reader.ai") { self.service = service }

    private func query(_ provider: AIProvider) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: provider.rawValue]
    }

    public func has(_ provider: AIProvider) -> Bool { SecItemCopyMatching(query(provider) as CFDictionary, nil) == errSecSuccess }

    public func key(for provider: AIProvider) throws -> String? {
        var q = query(provider)
        q[kSecReturnData as String] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else { throw KeyStoreError.failed(status) }
        return String(data: data, encoding: .utf8)
    }

    public func save(_ key: String, for provider: AIProvider) throws {
        let new: [String: Any] = [kSecValueData as String: Data(key.utf8), kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query(provider) as CFDictionary, new as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query(provider).merging(new) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw KeyStoreError.failed(status) }
    }

    public func delete(_ provider: AIProvider) throws {
        let status = SecItemDelete(query(provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeyStoreError.failed(status) }
    }
}
