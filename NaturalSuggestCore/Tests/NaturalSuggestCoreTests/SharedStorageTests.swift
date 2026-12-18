import Foundation
import Testing
import NaturalKanaStorage
import NaturalSuggestCore

@Test func signedGroupMetadataIsAuthoritative() throws {
    let base = "group.org.naturalkana"
    #expect(try SharedContainer.identifier(info: ["NaturalKanaAppGroup": base]) == base)
    #expect(try SharedContainer.identifier(info: ["NaturalKanaAppGroup": base, "ALTAppGroups": [base + ".EXAMPLE", "group.other"]]) == base + ".EXAMPLE")
    #expect(throws: SharingFailure.groupAmbiguous) {
        try SharedContainer.identifier(info: ["NaturalKanaAppGroup": base, "ALTAppGroups": []])
    }
    #expect(throws: SharingFailure.groupAmbiguous) {
        try SharedContainer.identifier(info: ["NaturalKanaAppGroup": base, "ALTAppGroups": [base, base + ".EXAMPLE"]])
    }
    #expect(throws: SharingFailure.groupAmbiguous) {
        try SharedContainer.identifier(info: ["NaturalKanaAppGroup": base, "ALTAppGroups": [base + "fake.EXAMPLE"]])
    }
    #expect(throws: SharingFailure.groupMetadata) { try SharedContainer.identifier(info: [:]) }
}

@Test func keychainRequiresActualPrefixAndExpectedSharedSuffix() {
    #expect(SharedKeychain.matches(group: "OLDPREFIX.org.naturalkana", suffix: "org.naturalkana"))
    #expect(!SharedKeychain.matches(group: "org.naturalkana", suffix: "org.naturalkana"))
    #expect(!SharedKeychain.matches(group: "$(AppIdentifierPrefix)org.naturalkana", suffix: "org.naturalkana"))
    #expect(!SharedKeychain.matches(group: "PREFIX.org.naturalkana.keyboard", suffix: "org.naturalkana"))
    #expect(!SharedKeychain.matches(group: "PREFIX.other.org.naturalkana", suffix: "org.naturalkana"))
}

@Test func standaloneKeychainUsesDedicatedTeamServiceOnlyWhenTeamIdentifierExists() {
    let withoutTeam = KeychainStore.standaloneStores(teamIdentifier: nil)
    #expect(withoutTeam.primary.service == KeychainStore.legacyService)
    #expect(withoutTeam.primary.accessGroup == nil)
    #expect(withoutTeam.legacy == nil)

    let emptyTeam = KeychainStore.standaloneStores(teamIdentifier: "")
    #expect(emptyTeam.primary.service == KeychainStore.legacyService)
    #expect(emptyTeam.legacy == nil)

    let withTeam = KeychainStore.standaloneStores(teamIdentifier: "TEAM123456")
    #expect(withTeam.primary.service == KeychainStore.teamService)
    #expect(withTeam.primary.accessGroup == nil)
    #expect(withTeam.legacy?.service == KeychainStore.legacyService)
    #expect(withTeam.legacy?.accessGroup == nil)
}

@Test func credentialStorageModeDefaultsToLocalEncryptedAndRoundTrips() throws {
    let legacy = try JSONDecoder().decode(SuggestionSettings.self, from: Data("{}".utf8))
    #expect(legacy.credentialStorage == .localEncrypted)
    #expect(legacy.enableManualAccessibility == false)

    var settings = SuggestionSettings()
    settings.credentialStorage = .keychain
    settings.enableManualAccessibility = true
    let encoded = try JSONEncoder().encode(settings)
    let decoded = try JSONDecoder().decode(SuggestionSettings.self, from: encoded)
    #expect(decoded.credentialStorage == .keychain)
    #expect(decoded.enableManualAccessibility == true)

    let unknown = try JSONDecoder().decode(SuggestionSettings.self, from: Data(#"{"credentialStorage":"futureMode"}"#.utf8))
    #expect(unknown.credentialStorage == .localEncrypted)
}

#if os(macOS)
@Test func localCredentialStoreEncryptsRoundTripsAndHardensPermissions() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("nk-cred-\(UUID().uuidString)", isDirectory: true)
    let dir = root.appendingPathComponent("store", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let store = LocalCredentialStore(directory: dir, machineSecret: Data("test-machine-secret-A".utf8))
    let deepSeekToken = "demo-token-alpha-123456"
    let openAIToken = "demo-token-beta-789012"

    try store.write(deepSeekToken, account: ProviderKind.deepSeek.rawValue)
    try store.write(openAIToken, account: ProviderKind.openAI.rawValue)

    #expect(store.hasKey(ProviderKind.deepSeek.rawValue))
    #expect(try store.read(ProviderKind.deepSeek.rawValue) == deepSeekToken)
    #expect(try store.read(ProviderKind.openAI.rawValue) == openAIToken)
    #expect(try store.readAll() == [
        ProviderKind.deepSeek.rawValue: deepSeekToken,
        ProviderKind.openAI.rawValue: openAIToken,
    ])

    // On-disk envelope must never contain plaintext keys.
    let raw = try Data(contentsOf: store.fileURL)
    let rawText = String(decoding: raw, as: UTF8.self)
    #expect(!rawText.contains(deepSeekToken))
    #expect(!rawText.contains(openAIToken))

    // Directory is 0700, file is 0600, and file is excluded from backups.
    let dirAttrs = try FileManager.default.attributesOfItem(atPath: dir.path)
    let fileAttrs = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
    #expect((dirAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    #expect((fileAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    let resourceValues = try store.fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
    #expect(resourceValues.isExcludedFromBackup == true)

    // A store bound to a different machine secret cannot decrypt the file.
    let otherMachine = LocalCredentialStore(directory: dir, machineSecret: Data("test-machine-secret-B".utf8))
    #expect(throws: (any Error).self) {
        _ = try otherMachine.read(ProviderKind.deepSeek.rawValue)
    }

    // Deleting one account keeps the other; deleting the last removes the file.
    try store.write("", account: ProviderKind.openAI.rawValue)
    #expect(!store.hasKey(ProviderKind.openAI.rawValue))
    #expect(try store.read(ProviderKind.deepSeek.rawValue) == deepSeekToken)
    try store.write("", account: ProviderKind.deepSeek.rawValue)
    #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
}

@Test func localCredentialStoreRejectsSymlinkTargets() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("nk-cred-sym-\(UUID().uuidString)", isDirectory: true)
    let dir = root.appendingPathComponent("store", isDirectory: true)
    let decoy = root.appendingPathComponent("decoy.txt")
    defer { try? FileManager.default.removeItem(at: root) }

    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data("untouched".utf8).write(to: decoy)

    let store = LocalCredentialStore(directory: dir, machineSecret: Data("test-machine-secret-A".utf8))
    try FileManager.default.createSymbolicLink(at: store.fileURL, withDestinationURL: decoy)

    do {
        try store.write("demo-token-gamma", account: ProviderKind.deepSeek.rawValue)
        Issue.record("Expected LocalCredentialError.insecurePath for symlinked credential file")
    } catch let error as LocalCredentialError {
        if case .insecurePath = error { } else { Issue.record("Unexpected error: \(error)") }
    }
    #expect(try String(contentsOf: decoy, encoding: .utf8) == "untouched")

    let linkedDir = root.appendingPathComponent("linked-dir", isDirectory: true)
    let realDir = root.appendingPathComponent("real-dir", isDirectory: true)
    try FileManager.default.createDirectory(at: realDir, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: linkedDir, withDestinationURL: realDir)
    let dirSymlinkStore = LocalCredentialStore(directory: linkedDir, machineSecret: Data("test-machine-secret-A".utf8))
    do {
        try dirSymlinkStore.write("demo-token-delta", account: ProviderKind.deepSeek.rawValue)
        Issue.record("Expected LocalCredentialError.insecurePath for symlinked directory")
    } catch let error as LocalCredentialError {
        if case .insecurePath = error { } else { Issue.record("Unexpected error: \(error)") }
    }
}
#endif
