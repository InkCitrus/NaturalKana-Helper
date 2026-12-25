import SwiftUI
import Security
import NaturalSuggestCore

public enum ConnectionTestState: Equatable, Sendable {
    case idle
    case testing
    case succeeded(seconds: Double)
    case failed(Diagnostics)
}

@MainActor public final class SuggestionModel: ObservableObject {
    @Published public var settings: SuggestionSettings {
        didSet {
            UIText.language = settings.interfaceLanguage
            guard !isReloadingSettings, settings != oldValue else { return }
            var toStore = settings
            toStore.normalizeForStandaloneHelper()
            if toStore != settings {
                isReloadingSettings = true
                settings = toStore
                isReloadingSettings = false
            }
            if let data = try? JSONEncoder().encode(toStore) {
                defaults.set(data, forKey: "nk.settings")
            }
            if toStore.provider != oldValue.provider ||
                toStore.configuration(for: toStore.provider) != oldValue.configuration(for: oldValue.provider) {
                resetConnectionTest()
            }
            var oldAffects = oldValue
            var newAffects = toStore
            oldAffects.recordHistory = false; newAffects.recordHistory = false
            oldAffects.enableManualAccessibility = false; newAffects.enableManualAccessibility = false
            oldAffects.interfaceLanguage = .system; newAffects.interfaceLanguage = .system
            if oldAffects != newAffects {
                engine?.cancel(clearCache: true)
            }
        }
    }
    /// Language of the shown suggestions: the detected one when auto language is on.
    @Published public private(set) var suggestionLanguage: SuggestionLanguage = .japanese
    /// Languages this host can check.
    public var languages: [SuggestionLanguage] {
        get { engine?.languages ?? SuggestionLanguage.available }
        set { engine?.languages = newValue }
    }
    @Published public private(set) var suggestions: [Suggestion] = []
    @Published public private(set) var status: Diagnostics = .idle
    @Published public private(set) var connectionTestState: ConnectionTestState = .idle
    @Published public var settingsMessage = ""
    @Published public private(set) var keyStateVersion = 0
    private var isReloadingSettings = false
    private var connectionTestTask: Task<Void, Never>?
    private var connectionTestGeneration = 0
    @Published public private(set) var timingText = ""
    @Published public private(set) var suggestionDraft = ""
    /// Explanations the user asked for, keyed by suggestion text.
    @Published public private(set) var explanations: [String: ExplanationState] = [:]
    /// The suggestion whose explanation is shown; nil hides it.
    @Published public private(set) var explainedIndex: Int?
    /// The draft was already correct; the suggestions only offer another tone.
    @Published public private(set) var draftIsNatural = false
    /// One-sentence common reading of the original draft as written.
    @Published public private(set) var draftReading: String?
    /// State of the optional "what I wanted to say" intent check.
    @Published public private(set) var intentState: IntentCheckState = .idle
    public var onStatusChange: ((Diagnostics) -> Void)?
    private let defaults: UserDefaults
    private let localCredentialStore: LocalCredentialStore
    private let historyStore: HistoryStore
    private let transport: any HTTPTransport
    private let engine: SuggestionEngine?
    /// Process-local in-memory API key cache, invalidated when any settings window writes or deletes a key.
    private static var cachedKeys: [String: String] = [:]
    private static var cachedKeyRevision: String?
    private static let keyRevisionDefaultsKey = "nk.keyRevision"
    private static let deletedLegacyKeysDefaultsKey = "nk.deletedLegacyKeys"

    private func deletedLegacyAccounts() -> Set<String> {
        Set(defaults.stringArray(forKey: Self.deletedLegacyKeysDefaultsKey) ?? [])
    }
    private func markLegacyAccount(_ account: String, deleted: Bool) {
        var set = deletedLegacyAccounts()
        if deleted { set.insert(account) } else { set.remove(account) }
        defaults.set(Array(set).sorted(), forKey: Self.deletedLegacyKeysDefaultsKey)
    }
    private var legacyKeychainPair: (primary: KeychainStore, legacy: KeychainStore?) {
        KeychainStore.standaloneStores()
    }

    public init(
        defaults: UserDefaults = UserDefaults(suiteName: "NaturalKana")!,
        credentialStore: LocalCredentialStore = LocalCredentialStore(),
        historyStore: HistoryStore = HistoryStore(),
        transport: any HTTPTransport = EphemeralTransport()
    ) {
        self.defaults = defaults
        self.localCredentialStore = credentialStore
        self.historyStore = historyStore
        self.transport = transport
        var loaded = defaults.data(forKey: "nk.settings").flatMap { try? JSONDecoder().decode(SuggestionSettings.self, from: $0) } ?? SuggestionSettings()
        var normalized = loaded
        normalized.normalizeForStandaloneHelper()
        if normalized != loaded {
            loaded = normalized
            if let data = try? JSONEncoder().encode(loaded) { defaults.set(data, forKey: "nk.settings") }
        }
        settings = loaded
        engine = (try? PromptBuilder()).map { SuggestionEngine(budget: DailyBudget(defaults: defaults), prompt: $0) }
        UIText.language = settings.interfaceLanguage
        suggestionLanguage = settings.language
        bindEngineCallbacks()
    }

    private func bindEngineCallbacks() {
        engine?.onChange = { [weak self] items, state in
            guard let self else { return }
            suggestionLanguage = engine?.language ?? settings.language
            if items != suggestions { explainedIndex = nil }
            suggestions = items; status = state
            draftIsNatural = !items.isEmpty && engine?.draftAssessment == .natural
            draftReading = engine?.draftReading
            suggestionDraft = engine?.suggestionDraft ?? ""
            timingText = engine?.cacheHit == true ? UIText.t("缓存命中，无需联网") : engine?.requestSeconds.map { String(format: UIText.t("本次联网耗时 %.2f 秒"), $0) } ?? ""
            onStatusChange?(state)
        }
        engine?.onExplanationChange = { [weak self] states in
            self?.explanations = states
            if states.isEmpty { self?.explainedIndex = nil }
        }
        engine?.onIntentChange = { [weak self] state in
            guard let self else { return }
            if case .ready = state { explainedIndex = nil }
            else if state == .idle { explainedIndex = nil }
            intentState = state
        }
    }

    public func reload() {
        if let data = defaults.data(forKey: "nk.settings"), var new = try? JSONDecoder().decode(SuggestionSettings.self, from: data) {
            new.normalizeForStandaloneHelper()
            if new != settings {
                resetConnectionTest()
                engine?.cancel(clearCache: true)
                isReloadingSettings = true
                settings = new
                isReloadingSettings = false
            }
        }
    }

    private func resetConnectionTest() {
        connectionTestGeneration &+= 1
        connectionTestTask?.cancel()
        connectionTestTask = nil
        if connectionTestState != .idle {
            connectionTestState = .idle
        }
    }

    public var dailyRequestsUsed: Int {
        _ = status
        return DailyBudget(defaults: defaults).usedToday()
    }

    /// Metadata-only check so displaying key status never triggers a Keychain ACL password dialog.
    public func hasConfiguredKey(for kind: ProviderKind) -> Bool {
        _ = keyStateVersion
        let revision = defaults.string(forKey: Self.keyRevisionDefaultsKey)
        if revision == Self.cachedKeyRevision, let cached = Self.cachedKeys[kind.rawValue], !cached.isEmpty {
            return true
        }
        if localCredentialStore.hasKey(kind.rawValue) { return true }
        guard !deletedLegacyAccounts().contains(kind.rawValue) else { return false }
        let stores = legacyKeychainPair
        if stores.primary.availability(kind.rawValue) == errSecSuccess { return true }
        if let legacy = stores.legacy, legacy.availability(kind.rawValue) == errSecSuccess { return true }
        return false
    }

    @discardableResult public func saveKey(_ rawKey: String, for kind: ProviderKind) -> Bool {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return save(providerKeys: [kind: trimmed])
    }

    @discardableResult public func save(openAIKey: String = "", qwenKey: String = "", providerKeys: [ProviderKind: String] = [:]) -> Bool {
        do {
            var updatedKeys: [String: String] = [:]
            func writeKey(_ key: String, account: String) throws {
                try localCredentialStore.write(key, account: account)
                markLegacyAccount(account, deleted: false)
                updatedKeys[account] = key
            }
            if !openAIKey.isEmpty { try writeKey(openAIKey, account: ProviderKind.openAI.rawValue) }
            if !qwenKey.isEmpty { try writeKey(qwenKey, account: ProviderKind.qwen.rawValue) }
            for (kind, key) in providerKeys where !key.isEmpty { try writeKey(key, account: kind.rawValue) }
            if !updatedKeys.isEmpty {
                let revision = UUID().uuidString
                defaults.set(revision, forKey: Self.keyRevisionDefaultsKey)
                Self.cachedKeyRevision = revision
                for (account, key) in updatedKeys { Self.cachedKeys[account] = key }
                keyStateVersion += 1
            }
            var toStore = settings
            toStore.normalizeForStandaloneHelper()
            defaults.set(try JSONEncoder().encode(toStore), forKey: "nk.settings")
            engine?.cancel(clearCache: true)
            resetConnectionTest()
            settingsMessage = ""
            return true
        } catch {
            settingsMessage = Self.credentialError(error)
            return false
        }
    }

    public func testConnection() {
        reload()
        connectionTestGeneration &+= 1
        let version = connectionTestGeneration
        connectionTestTask?.cancel()
        settingsMessage = ""
        let activeProvider = client(settings.provider)
        guard let promptBuilder = try? PromptBuilder() else {
            connectionTestState = .failed(.unavailable)
            return
        }
        var probeSettings = settings
        probeSettings.qualityMode = false
        probeSettings.maximumSuggestions = 1
        probeSettings.highlightChanges = false
        let probeDraft = probeSettings.language.testDraft
        connectionTestState = .testing
        connectionTestTask = Task { [weak self] in
            guard let self else { return }
            do {
                let request = try promptBuilder.make(draft: probeDraft, settings: probeSettings)
                let started = ContinuousClock.now
                let response = try await activeProvider.suggest(request, quality: false)
                try Task.checkCancellation()
                guard connectionTestGeneration == version else { return }
                _ = try ResponseValidator().inspect(response.json, draft: probeDraft, settings: probeSettings)
                let elapsed = started.duration(to: .now).components
                let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                connectionTestState = .succeeded(seconds: seconds)
            } catch is CancellationError {
                return
            } catch {
                guard connectionTestGeneration == version, !Task.isCancelled else { return }
                connectionTestState = .failed(Diagnostics(error: error))
            }
        }
    }

    public func testSuggestion() {
        testConnection()
    }

    public func deleteKey(_ kind: ProviderKind) {
        do {
            try localCredentialStore.write("", account: kind.rawValue)
            // Prevent one-way legacy Keychain fallback from resurrecting a deleted key.
            markLegacyAccount(kind.rawValue, deleted: true)
            Self.cachedKeys.removeValue(forKey: kind.rawValue)
            let revision = UUID().uuidString
            defaults.set(revision, forKey: Self.keyRevisionDefaultsKey)
            Self.cachedKeyRevision = revision
            keyStateVersion += 1
            engine?.cancel(clearCache: true)
            resetConnectionTest()
            settingsMessage = ""
        } catch {
            settingsMessage = UIText.t("无法删除密钥。")
        }
    }

    public func cancel() { engine?.cancel(clearCache: true) }
    public func invalidate() { engine?.cancel() }
    public func dismiss() { engine?.dismiss() }

    public func update(_ snapshot: DraftSnapshot, explicit: Bool = false) {
        reload()
        let provider: any SuggestionProvider = settings.qualityMode
            ? QualityProvider(first: client(settings.provider), second: client(settings.comparisonProvider), judge: client(settings.provider))
            : client(settings.provider)
        guard let engine else {
            status = .unavailable; onStatusChange?(.unavailable); return
        }
        engine.update(snapshot, settings: settings, provider: provider, explicit: explicit)
    }

    private func readKey(_ kind: ProviderKind) -> String {
        let revision = defaults.string(forKey: Self.keyRevisionDefaultsKey)
        if revision != Self.cachedKeyRevision {
            Self.cachedKeys.removeAll()
            Self.cachedKeyRevision = revision
        }
        if let cached = Self.cachedKeys[kind.rawValue] { return cached }
        if let key = try? localCredentialStore.read(kind.rawValue), !key.isEmpty {
            Self.cachedKeys[kind.rawValue] = key
            return key
        }
        // One-way silent migration from legacy macOS Keychain items when no local encrypted file entry exists.
        guard !deletedLegacyAccounts().contains(kind.rawValue) else { return "" }
        let stores = legacyKeychainPair
        var migratedKey: String?
        if stores.primary.availability(kind.rawValue) == errSecSuccess, let key = try? stores.primary.read(kind.rawValue), !key.isEmpty {
            migratedKey = key
        } else if let legacy = stores.legacy, legacy.availability(kind.rawValue) == errSecSuccess, let key = try? legacy.read(kind.rawValue), !key.isEmpty {
            migratedKey = key
        }
        guard let key = migratedKey else { return "" }
        _ = try? localCredentialStore.write(key, account: kind.rawValue)
        Self.cachedKeys[kind.rawValue] = key
        return key
    }

    private func client(_ kind: ProviderKind) -> CompatibleProvider {
        CompatibleProvider(kind: kind, configuration: settings.configuration(for: kind), key: readKey(kind), transport: transport)
    }

    /// True when the candidate list is currently displaying intent-based rewrites rather than initial polish suggestions.
    public var isShowingIntentSuggestions: Bool {
        if case .ready(_, let report) = intentState {
            return report.match == .mismatch || !report.suggestions.isEmpty
        }
        return false
    }

    /// The candidates currently active on the card (intent rewrites when replacing initial candidates, otherwise initial suggestions).
    public var activeSuggestions: [Suggestion] {
        if case .ready(_, let report) = intentState, report.match == .mismatch || !report.suggestions.isEmpty {
            return report.suggestions
        }
        return suggestions
    }

    private func recordAccepted(_ record: AcceptedSuggestionRecord?, snapshot: DraftSnapshot) {
        guard let record, settings.recordHistory, !snapshot.secure, snapshot.fieldID != "settings-test" else { return }
        _ = try? historyStore.record(HistoryEntry.make(from: record))
        NotificationCenter.default.post(name: .naturalKanaHistoryDidChange, object: nil)
    }

    public func accept(_ index: Int, snapshot: DraftSnapshot) -> String? {
        reload()
        guard settings.enabled, settings.consent, !settings.blockedApps.contains(snapshot.appID) else { cancel(); return nil }
        let record = engine?.acceptWithRecord(index: index, current: snapshot)
        recordAccepted(record, snapshot: snapshot)
        return record?.suggestion.text
    }

    /// Accepts whichever candidate list is currently active on the card, keeping the exact snapshot verification flow.
    public func acceptActive(_ index: Int, snapshot: DraftSnapshot) -> String? {
        reload()
        guard settings.enabled, settings.consent, !settings.blockedApps.contains(snapshot.appID) else { cancel(); return nil }
        let record = isShowingIntentSuggestions
            ? engine?.acceptIntentWithRecord(index: index, current: snapshot)
            : engine?.acceptWithRecord(index: index, current: snapshot)
        recordAccepted(record, snapshot: snapshot)
        return record?.suggestion.text
    }

    /// Shows or hides why a suggestion was made. Only the first question costs a request; quality mode asks one provider.
    public func explain(_ index: Int) {
        guard explainedIndex != index else { explainedIndex = nil; return }
        reload()
        guard settings.enabled, settings.consent, suggestions.indices.contains(index) else { return }
        explainedIndex = index
        engine?.explain(index: index, provider: client(settings.provider))
    }

    /// Shows or hides an explanation for the currently active candidate list (initial or intent rewrite).
    public func explainActive(_ index: Int) {
        guard explainedIndex != index else { explainedIndex = nil; return }
        reload()
        guard settings.enabled, settings.consent, activeSuggestions.indices.contains(index) else { return }
        explainedIndex = index
        if isShowingIntentSuggestions { engine?.explainIntentSuggestion(index: index, provider: client(settings.provider)) }
        else { engine?.explain(index: index, provider: client(settings.provider)) }
    }

    /// Compares the checked draft against the user's intended meaning on demand; quality mode asks the primary provider once.
    public func checkIntent(_ intent: String) {
        reload()
        guard settings.enabled, settings.consent else { return }
        engine?.checkIntent(intent, provider: client(settings.provider))
    }

    /// Returns to the initial polish suggestions without re-requesting.
    public func clearIntent() {
        explainedIndex = nil
        engine?.clearIntent()
    }

    private static func credentialError(_ error: any Error) -> String {
        if let error = error as? LocalCredentialError {
            switch error {
            case .insecurePath: return UIText.t("本地密钥文件路径不安全，已拒绝读写。")
            case .encryptionFailed: return UIText.t("本地密钥加密失败，请重试。")
            case .ioFailed(let code): return UIText.t("本地密钥文件读写失败（错误 %@）。", "\(code)")
            }
        }
        return UIText.t("请求未完成，发生了未识别的错误，请重试")
    }

    public var statusText: String { status.message }
    public var receivedCandidateCount: Int? { engine?.receivedCandidateCount }
}

public enum HighlightedSuggestion {
    /// Highlights changed words only when there is meaningful unchanged content to contrast against;
    /// an entirely (or almost entirely) rewritten sentence stays primary text instead of turning into a wall of solid accent blue.
    public static func shouldHighlight(_ segments: [SuggestionSpan]) -> Bool {
        SuggestionDiff.shouldHighlight(segments)
    }
    /// Resolves spans for display: prefers valid, informative AI segments, and falls back to a local word-aware diff
    /// when model annotations are missing, malformed, or degenerate (all changed / all unchanged).
    public static func resolvedSpans(_ candidate: String, original: String, enabled: Bool = true,
                                     segments: [SuggestionSpan]? = nil, language: SuggestionLanguage? = nil) -> [SuggestionSpan]? {
        SuggestionDiff.resolvedSpans(candidate, original: original, enabled: enabled, segments: segments, language: language)
    }
    public static func text(_ candidate: String, original: String, enabled: Bool = true,
                            segments: [SuggestionSpan]? = nil, language: SuggestionLanguage? = nil) -> Text {
        guard let spans = resolvedSpans(candidate, original: original, enabled: enabled, segments: segments, language: language) else {
            return Text(candidate).foregroundColor(.primary)
        }
        return spans.reduce(Text("")) { text, span in
            text + Text(span.text).foregroundColor(span.changed ? .accentColor : .primary)
        }
    }
}
