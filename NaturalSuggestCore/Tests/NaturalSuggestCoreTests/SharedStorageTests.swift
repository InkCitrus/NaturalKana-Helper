import Foundation
import Testing
import NaturalSuggestCore
#if os(macOS)
@testable import NaturalSuggestUI
#endif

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

    let raw = try Data(contentsOf: store.fileURL)
    let rawText = String(decoding: raw, as: UTF8.self)
    #expect(!rawText.contains(deepSeekToken))
    #expect(!rawText.contains(openAIToken))

    let dirAttrs = try FileManager.default.attributesOfItem(atPath: dir.path)
    let fileAttrs = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
    #expect((dirAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    #expect((fileAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    let resourceValues = try store.fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
    #expect(resourceValues.isExcludedFromBackup == true)

    let otherMachine = LocalCredentialStore(directory: dir, machineSecret: Data("test-machine-secret-B".utf8))
    #expect(throws: (any Error).self) {
        _ = try otherMachine.read(ProviderKind.deepSeek.rawValue)
    }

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

@Test @MainActor func suggestionModelUsesLocalCredentialStoreSingleTrack() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("nk-model-cred-\(UUID().uuidString)", isDirectory: true)
    let credDir = root.appendingPathComponent("creds", isDirectory: true)
    let suiteName = "nk-model-cred-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suiteName)
    }

    let store = LocalCredentialStore(directory: credDir, machineSecret: Data("model-test-secret".utf8))
    let model = SuggestionModel(defaults: defaults, credentialStore: store)
    #expect(model.saveKey("  demo-key-xyz  ", for: .deepSeek))
    #expect(store.hasKey(ProviderKind.deepSeek.rawValue))
    #expect(try store.read(ProviderKind.deepSeek.rawValue) == "demo-key-xyz")
    #expect(model.hasConfiguredKey(for: .deepSeek))

    model.deleteKey(.deepSeek)
    #expect(!store.hasKey(ProviderKind.deepSeek.rawValue))
    #expect(defaults.stringArray(forKey: "nk.deletedLegacyKeys")?.contains(ProviderKind.deepSeek.rawValue) == true)
}

private final class MockConnectionTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0
    private var _responses: [(Data, Int)]
    init(responses: [(Data, Int)]) { self._responses = responses }
    var count: Int { lock.withLock { _count } }
    func setResponses(_ responses: [(Data, Int)]) { lock.withLock { _responses = responses } }
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        lock.withLock {
            let idx = min(_count, max(0, _responses.count - 1))
            _count += 1
            return _responses[idx]
        }
    }
}

@Test @MainActor func connectionTestBypassesCacheReportsErrorsAndResetsOnConfigChange() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("nk-conntest-\(UUID().uuidString)", isDirectory: true)
    let credDir = root.appendingPathComponent("creds", isDirectory: true)
    let suiteName = "nk-conntest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suiteName)
    }

    let okBody = Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"{\"assessment\":\"natural\",\"reading\":\"\",\"suggestions\":[]}"}}],"usage":{"prompt_tokens":8,"completion_tokens":4}}"#.utf8)
    let transport = MockConnectionTransport(responses: [(okBody, 200)])
    let store = LocalCredentialStore(directory: credDir, machineSecret: Data("conntest-secret".utf8))
    let model = SuggestionModel(defaults: defaults, credentialStore: store, transport: transport)
    model.settings.provider = .deepSeek
    var cfg = model.settings.configuration(for: .deepSeek)
    cfg.fastModel = "deepseek-flash"
    model.settings.setConfiguration(cfg, for: .deepSeek)
    #expect(model.saveKey("sk-demo-key", for: .deepSeek))

    func waitUntilFinished() async {
        for _ in 0..<200 {
            if model.connectionTestState != .testing { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    model.testConnection()
    await waitUntilFinished()
    if case .succeeded(let seconds) = model.connectionTestState {
        #expect(seconds >= 0)
    } else {
        Issue.record("Expected succeeded connection test, got \(model.connectionTestState)")
    }
    #expect(transport.count == 1)
    #expect(model.suggestions.isEmpty)
    #expect(model.draftReading == nil)

    // A second test must always hit the network instead of returning a cached suggestion result.
    model.testConnection()
    await waitUntilFinished()
    if case .succeeded = model.connectionTestState {
    } else {
        Issue.record("Expected second succeeded connection test, got \(model.connectionTestState)")
    }
    #expect(transport.count == 2)

    // Provider switch resets the displayed test state.
    model.settings.provider = .openAI
    #expect(model.connectionTestState == .idle)

    // Switch back and verify HTTP 401 surfaces as .failed(.httpStatus(401)).
    model.settings.provider = .deepSeek
    transport.setResponses([(Data(#"{"error":{"code":"invalid_api_key"}}"#.utf8), 401)])
    model.testConnection()
    await waitUntilFinished()
    #expect(model.connectionTestState == .failed(.httpStatus(401)))

    // Deleting the key resets connection test state back to .idle.
    model.deleteKey(.deepSeek)
    #expect(model.connectionTestState == .idle)
}
#endif
