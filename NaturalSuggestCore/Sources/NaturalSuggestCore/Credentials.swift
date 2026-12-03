import Foundation
import Security

public struct KeychainFailure: Error, Sendable {
    public let status: OSStatus
    public init(_ status: OSStatus) { self.status = status }
}

public struct KeychainStore: Sendable {
    public let service: String
    public let accessGroup: String?
    public init(service: String = "NaturalKana.provider", accessGroup: String? = nil) { self.service = service; self.accessGroup = accessGroup }
    private func query(_ account: String) -> [String: Any] {
        var value: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        if let accessGroup { value[kSecAttrAccessGroup as String] = accessGroup }
        return value
    }
    public func read(_ account: String) throws -> String {
        var attributes = query(account)
        attributes[kSecReturnData as String] = true; attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { throw SuggestionError.missingKey }
        guard status == errSecSuccess else { throw KeychainFailure(status) }
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8) else { throw SuggestionError.missingKey }
        return key
    }
    /// Queries attributes only; never reads or logs the provider key's bytes.
    public func availability(_ account: String) -> OSStatus {
        var attributes = query(account)
        attributes[kSecReturnAttributes as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(attributes as CFDictionary, nil)
    }
    public func write(_ key: String, account: String) throws {
        let attributes = query(account)
        if key.isEmpty {
            let status = SecItemDelete(attributes as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainFailure(status) }
            return
        }
        // Standalone macOS login keychain items keep their original creator's ACL across SecItemUpdate.
        // Recreating the item when no shared access group is used binds ownership cleanly to the current signer.
        if accessGroup == nil {
            let deleted = SecItemDelete(attributes as CFDictionary)
            guard deleted == errSecSuccess || deleted == errSecItemNotFound else { throw KeychainFailure(deleted) }
            var new = attributes; new[kSecValueData as String] = Data(key.utf8)
            new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(new as CFDictionary, nil)
            guard added == errSecSuccess else { throw KeychainFailure(added) }
            return
        }
        let update: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        let status = SecItemUpdate(attributes as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var new = attributes; new[kSecValueData as String] = Data(key.utf8)
            new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(new as CFDictionary, nil)
            guard added == errSecSuccess else { throw KeychainFailure(added) }
        } else if status != errSecSuccess { throw KeychainFailure(status) }
    }
}
