import Foundation
import CryptoKit
import Security
#if os(macOS)
import IOKit
#endif

public struct KeychainFailure: Error, Sendable {
    public let status: OSStatus
    public init(_ status: OSStatus) { self.status = status }
}

public struct KeychainStore: Sendable {
    public static let legacyService = "NaturalKana.provider"
    public static let teamService = "NaturalKana.provider.team"
    public let service: String
    public let accessGroup: String?
    public init(service: String = KeychainStore.legacyService, accessGroup: String? = nil) { self.service = service; self.accessGroup = accessGroup }
    /// Returns the running macOS binary's Apple Team ID (present on Apple Development / Developer ID signatures),
    /// or nil for unsigned, ad-hoc, or self-signed builds without a TeamIdentifier.
    public static func currentTeamIdentifier() -> String? {
        #if os(macOS)
        var code: SecCode?
        var staticCode: SecStaticCode?
        guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode else { return nil }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let team = info[kSecCodeInfoTeamIdentifier as String] as? String,
              !team.isEmpty else { return nil }
        return team
        #else
        return nil
        #endif
    }
    /// Standalone macOS builds signed with an Apple Team ID use a dedicated Keychain service (`teamService`)
    /// so macOS binds the item's partition ID to `teamid:<TeamID>` instead of a legacy self-signed/ad-hoc `cdhash`.
    /// Existing keys stored under `legacyService` are read once as a fallback and migrated silently to `teamService`.
    public static func standaloneStores(teamIdentifier: String? = currentTeamIdentifier()) -> (primary: KeychainStore, legacy: KeychainStore?) {
        guard let teamIdentifier, !teamIdentifier.isEmpty else {
            return (KeychainStore(service: legacyService), nil)
        }
        return (KeychainStore(service: teamService), KeychainStore(service: legacyService))
    }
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
        // If a legacy item owned by a different signer refuses SecItemDelete (-25244), fall through to SecItemUpdate.
        if accessGroup == nil {
            let deleted = SecItemDelete(attributes as CFDictionary)
            if deleted == errSecSuccess || deleted == errSecItemNotFound {
                var new = attributes; new[kSecValueData as String] = Data(key.utf8)
                new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                let added = SecItemAdd(new as CFDictionary, nil)
                guard added == errSecSuccess else { throw KeychainFailure(added) }
                return
            }
            guard deleted == errSecInvalidOwnerEdit else { throw KeychainFailure(deleted) }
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

#if os(macOS)
public enum LocalCredentialError: Error, Sendable {
    case insecurePath, encryptionFailed, ioFailed(Int32)
}

/// Device-bound AES-256-GCM encrypted credential file for the standalone macOS helper.
/// Stored inside a 0700 directory as a 0600 file excluded from Time Machine / iCloud backups so
/// unsigned or self-signed updates do not trigger repeated macOS Keychain cdhash password prompts.
public struct LocalCredentialStore: Sendable {
    private static let lock = NSLock()
    private static let domainInfo = Data("NaturalKanaHelper.local-credentials.v1".utf8)
    private struct Envelope: Codable {
        let version: Int
        let salt: Data
        let box: Data
    }

    public let directory: URL
    private let machineSecretOverride: Data?
    public var fileURL: URL { directory.appendingPathComponent("credentials.enc") }

    public init(directory: URL? = nil, machineSecret: Data? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.directory = support.appendingPathComponent("NaturalKana Helper", isDirectory: true)
        }
        self.machineSecretOverride = machineSecret
    }

    private static func hardwareUUID() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let value = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
              !value.isEmpty else { return nil }
        return value
    }

    private func deriveKey(salt: Data) -> SymmetricKey {
        let ikmData: Data
        if let machineSecretOverride {
            ikmData = machineSecretOverride
        } else {
            let host = Self.hardwareUUID() ?? (NSUserName() + ":" + FileManager.default.homeDirectoryForCurrentUser.path)
            ikmData = Data("\(host):uid=\(getuid())".utf8)
        }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikmData), salt: salt, info: Self.domainInfo, outputByteCount: 32)
    }

    private func assertNotSymlink(_ url: URL) throws {
        var st = stat()
        if lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK {
            throw LocalCredentialError.insecurePath
        }
    }

    private func ensureSecureDirectory() throws {
        try assertNotSymlink(directory)
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } else {
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
        try assertNotSymlink(directory)
    }

    private func readAllUnlocked() throws -> [String: String] {
        try assertNotSymlink(directory)
        try assertNotSymlink(fileURL)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [:] }
        let raw = try Data(contentsOf: fileURL)
        guard !raw.isEmpty else { return [:] }
        let envelope = try JSONDecoder().decode(Envelope.self, from: raw)
        guard envelope.version == 1, envelope.salt.count >= 16 else { throw LocalCredentialError.encryptionFailed }
        let key = deriveKey(salt: envelope.salt)
        let sealed = try AES.GCM.SealedBox(combined: envelope.box)
        let plaintext = try AES.GCM.open(sealed, using: key)
        return try JSONDecoder().decode([String: String].self, from: plaintext)
    }

    private func writeAllUnlocked(_ values: [String: String]) throws {
        try assertNotSymlink(directory)
        try assertNotSymlink(fileURL)
        if values.isEmpty {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            return
        }
        try ensureSecureDirectory()
        var saltBytes = [UInt8](repeating: 0, count: 32)
        let rndStatus = SecRandomCopyBytes(kSecRandomDefault, saltBytes.count, &saltBytes)
        guard rndStatus == errSecSuccess else { throw LocalCredentialError.encryptionFailed }
        let salt = Data(saltBytes)
        let key = deriveKey(salt: salt)
        let plaintext = try JSONEncoder().encode(values)
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else { throw LocalCredentialError.encryptionFailed }
        let encoded = try JSONEncoder().encode(Envelope(version: 1, salt: salt, box: combined))

        let tempURL = directory.appendingPathComponent(".credentials.\(UUID().uuidString).tmp")
        let fd = open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw LocalCredentialError.ioFailed(errno) }
        var moved = false
        defer {
            if !moved { unlink(tempURL.path) }
        }
        do {
            try encoded.withUnsafeBytes { buffer in
                guard let base = buffer.baseAddress else { return }
                var written = 0
                while written < buffer.count {
                    let count = Darwin.write(fd, base.advanced(by: written), buffer.count - written)
                    if count < 0 { throw LocalCredentialError.ioFailed(errno) }
                    written += count
                }
            }
            _ = fsync(fd)
            close(fd)
        } catch {
            close(fd)
            throw error
        }
        var mutableTemp = tempURL
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? mutableTemp.setResourceValues(resourceValues)
        guard rename(tempURL.path, fileURL.path) == 0 else { throw LocalCredentialError.ioFailed(errno) }
        moved = true
        var mutableDest = fileURL
        try? mutableDest.setResourceValues(resourceValues)
    }

    public func read(_ account: String) throws -> String {
        Self.lock.lock(); defer { Self.lock.unlock() }
        let map = try readAllUnlocked()
        guard let key = map[account], !key.isEmpty else { throw SuggestionError.missingKey }
        return key
    }

    public func readAll() throws -> [String: String] {
        Self.lock.lock(); defer { Self.lock.unlock() }
        return try readAllUnlocked()
    }

    public func hasKey(_ account: String) -> Bool {
        Self.lock.lock(); defer { Self.lock.unlock() }
        return (try? readAllUnlocked()[account])?.isEmpty == false
    }

    public func write(_ key: String, account: String) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var map = (try? readAllUnlocked()) ?? [:]
        if key.isEmpty {
            map.removeValue(forKey: account)
        } else {
            map[account] = key
        }
        try writeAllUnlocked(map)
    }

    public func clearAll() throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        try writeAllUnlocked([:])
    }
}
#endif
