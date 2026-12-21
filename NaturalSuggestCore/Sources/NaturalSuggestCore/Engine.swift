import Foundation

public struct LRUCache<Key: Hashable, Value> {
    private var values: [Key: Value] = [:]
    private var order: [Key] = []
    private let capacity: Int
    public init(capacity: Int = 64) { self.capacity = max(1, capacity) }
    public mutating func get(_ key: Key) -> Value? {
        guard let value = values[key] else { return nil }
        order.removeAll { $0 == key }; order.append(key); return value
    }
    public mutating func put(_ key: Key, _ value: Value) {
        values[key] = value; order.removeAll { $0 == key }; order.append(key)
        while order.count > capacity { values.removeValue(forKey: order.removeFirst()) }
    }
    public mutating func clear() { values.removeAll(); order.removeAll() }
}
@MainActor public final class DailyBudget {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public func reserve(_ requests: Int, limit: Int, now: Date = Date()) -> Bool {
        let day = Int(Calendar.current.startOfDay(for: now).timeIntervalSince1970)
        if defaults.integer(forKey: "nk.budget.day") != day {
            defaults.set(day, forKey: "nk.budget.day"); defaults.set(0, forKey: "nk.budget.used")
        }
        let used = defaults.integer(forKey: "nk.budget.used")
        guard limit <= 0 || used + requests <= limit else { return false }
        defaults.set(used + requests, forKey: "nk.budget.used"); return true
    }
}
/// An explanation the user asked for, keyed by suggestion text.
public enum ExplanationState: Equatable, Sendable {
    case loading, ready(String), failed(Diagnostics)
}
/// Result of comparing the draft against the user's stated intended meaning.
public enum IntentCheckState: Equatable, Sendable {
    case idle
    case loading(String)
    case ready(intent: String, report: ResponseValidator.IntentReport)
    case failed(intent: String, status: Diagnostics)
}
public enum HistorySourceKind: String, Codable, CaseIterable, Sendable {
    case polish, intentRewrite
}
public struct HistoryAlternative: Codable, Equatable, Hashable, Sendable {
    public var text: String
    public var register: Register
    public init(text: String, register: Register) {
        self.text = text
        self.register = register
    }
}
/// Full snapshot of an accepted rewrite captured immediately before `cancel()` clears engine state.
public struct AcceptedSuggestionRecord: Equatable, Sendable {
    public let draft: String
    public let suggestion: Suggestion
    public let language: SuggestionLanguage
    public let sourceKind: HistorySourceKind
    public let draftAssessment: ResponseValidator.Assessment?
    public let draftReading: String?
    public let userIntent: String?
    public let intentDifference: String?
    public let explanation: String?
    public let alternatives: [HistoryAlternative]
    public let appID: String
    public init(draft: String, suggestion: Suggestion, language: SuggestionLanguage, sourceKind: HistorySourceKind,
                draftAssessment: ResponseValidator.Assessment?, draftReading: String?, userIntent: String?,
                intentDifference: String?, explanation: String?, alternatives: [HistoryAlternative], appID: String) {
        self.draft = draft
        self.suggestion = suggestion
        self.language = language
        self.sourceKind = sourceKind
        self.draftAssessment = draftAssessment
        self.draftReading = draftReading
        self.userIntent = userIntent
        self.intentDifference = intentDifference
        self.explanation = explanation
        self.alternatives = alternatives
        self.appID = appID
    }
}
@MainActor public final class SuggestionEngine {
    public private(set) var suggestions: [Suggestion] = []
    public private(set) var explanations: [String: ExplanationState] = [:]
    public var onExplanationChange: (([String: ExplanationState]) -> Void)?
    public private(set) var status: Diagnostics = .idle
    public private(set) var requestSeconds: Double?
    public private(set) var cacheHit = false
    public private(set) var receivedCandidateCount: Int?
    /// The model's verdict on the draft behind the shown suggestions; natural means they are only other-register versions.
    public private(set) var draftAssessment: ResponseValidator.Assessment?
    /// One-sentence common reading of the original draft as written, returned in the same request.
    public private(set) var draftReading: String?
    /// On-demand check comparing the original draft against a user-supplied intended meaning.
    public private(set) var intentState: IntentCheckState = .idle
    public var onIntentChange: ((IntentCheckState) -> Void)?
    /// Languages this host can check; with auto language, drafts are detected among them.
    public var languages = SuggestionLanguage.available
    /// Language of the current suggestions (the detected one when auto language is on).
    public private(set) var language: SuggestionLanguage = .japanese
    private var personalEntries: [PersonalLexiconEntry] = []
    public var onChange: (([Suggestion], Diagnostics) -> Void)?
    private var task: Task<Void, Never>?
    private var generation = 0
    private var current: DraftSnapshot?
    private var currentSettings: String?
    private var acceptedSnapshot: DraftSnapshot?
    /// Resolved settings of the shown suggestions, reused for their explanations and intent checks.
    private var acceptedSettings: SuggestionSettings?
    private var explanationTasks: [Task<Void, Never>] = []
    private var explanationCache = LRUCache<String, String>()
    private var intentTask: Task<Void, Never>?
    private var intentCache = LRUCache<String, ResponseValidator.IntentReport>()
    private var dismissedSnapshot: DraftSnapshot?
    private var dismissedSettings: String?
    private var lastRequest = ContinuousClock.now - .seconds(10)
    private var cache = LRUCache<String, ResponseValidator.Report>()
    private let profile: (any LanguageProfile)?
    private let budget: DailyBudget
    private let prompt: PromptBuilder
    /// Replaces every language pack's reference lexicon (tests); nil uses each pack's own.
    private let lexicon: Lexicon?
    public init(profile: (any LanguageProfile)? = nil, budget: DailyBudget = DailyBudget(),
                prompt: PromptBuilder, lexicon: Lexicon? = nil) {
        self.profile = profile; self.budget = budget; self.prompt = prompt; self.lexicon = lexicon
    }
    public func cancel(clearCache: Bool = false) {
        requestSeconds = nil; cacheHit = false; receivedCandidateCount = nil; draftAssessment = nil; draftReading = nil
        generation += 1; task?.cancel(); task = nil; current = nil; currentSettings = nil; acceptedSnapshot = nil; acceptedSettings = nil
        explanationTasks.forEach { $0.cancel() }; explanationTasks = []
        intentTask?.cancel(); intentTask = nil
        if !explanations.isEmpty { explanations = [:]; onExplanationChange?([:]) }
        if intentState != .idle { intentState = .idle; onIntentChange?(.idle) }
        if clearCache { cache.clear(); explanationCache.clear(); intentCache.clear(); dismissedSnapshot = nil; dismissedSettings = nil }; publish([], .idle)
    }
    public func dismiss() {
        dismissedSettings = currentSettings ?? dismissedSettings
        dismissedSnapshot = current ?? dismissedSnapshot
        cancel()
    }
    public func setPersonalLexicon(_ entries: [PersonalLexiconEntry]) {
        guard entries != personalEntries else { return }
        personalEntries = entries; cancel(clearCache: true)
    }
    private func publish(_ items: [Suggestion], _ state: Diagnostics) { suggestions = items; status = state; onChange?(items, state) }
    public func update(_ snapshot: DraftSnapshot, settings chosen: SuggestionSettings, provider: any SuggestionProvider, explicit: Bool = false) {
        // Unrecognised drafts keep the primary language here and are filtered by its gate below.
        let settings = chosen.resolvingLanguage(for: snapshot.text, among: languages) ?? chosen
        // A late host update must not reopen a palette dismissed for this draft.
        // Editing the draft, changing fields, or an explicit request resumes suggestions.
        if dismissedSnapshot == snapshot, dismissedSettings == settings.fingerprint, !explicit { return }
        dismissedSnapshot = nil
        // Repeated clicks must not cancel a valid in-flight response. Changed text/settings still cancel it.
        let fingerprint = settings.fingerprint
        if current == snapshot, currentSettings == fingerprint,
           status == .requesting || (!explicit && status != .idle) { return }
        cancel(); current = snapshot; currentSettings = fingerprint; language = settings.language
        guard settings.enabled, settings.consent else { publish([], .disabled); return }
        guard settings.suggestionsEnabled(for: settings.language) else { publish([], .languageDisabled(settings.language)); return }
        guard !snapshot.secure, !settings.blockedApps.contains(snapshot.appID) else { publish([], .filtered(.protectedField)); return }
        guard !snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { publish([], .filtered(.empty)); return }
        guard !snapshot.composingLatin else { publish([], .filtered(.composing)); return }
        guard snapshot.text.count >= max(1, settings.minimumLength) else { publish([], .filtered(.tooShort(max(1, settings.minimumLength)))); return }
        guard (profile ?? settings.language.draftProfile).accepts(snapshot.text, composingLatin: false) else { publish([], .filtered(.language)); return }
        let version = generation
        let key = TextNormalization.nfkc(snapshot.text) + fingerprint + prompt.version
        if let cached = cache.get(key) {
            cacheHit = true; acceptedSnapshot = snapshot; acceptedSettings = settings; draftAssessment = cached.assessment; draftReading = cached.reading
            publish(cached.suggestions, cached.diagnostics); return
        }
        publish([], .waiting)
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let punctuation = snapshot.text.last.map { "。！？!?.".contains($0) } ?? false
                if !explicit && !punctuation { try await Task.sleep(for: .milliseconds(max(0, settings.debounceMilliseconds))) }
                let earliest = lastRequest + .milliseconds(700)
                if ContinuousClock.now < earliest { try await Task.sleep(until: earliest, clock: .continuous) }
                try Task.checkCancellation()
                guard generation == version else { return }
                guard budget.reserve(settings.qualityMode ? 3 : 1, limit: settings.dailyCap) else { publish([], .quota); return }
                lastRequest = .now; publish([], .requesting)
                let request = try prompt.make(draft: snapshot.text, settings: settings, lexicon: lexicon, personalEntries: personalEntries)
                let started = ContinuousClock.now
                let response = try await provider.suggest(request, quality: settings.qualityMode)
                try Task.checkCancellation()
                guard generation == version, current == snapshot else { return }
                let elapsed = started.duration(to: .now).components
                requestSeconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                let report = try ResponseValidator().inspect(response.json, draft: snapshot.text, settings: settings)
                receivedCandidateCount = report.receivedCount
                let items = report.suggestions
                // Explicitly natural drafts can be reused without another request. Unknown empty results cannot.
                if !items.isEmpty || report.assessment == .natural { cache.put(key, report) }
                acceptedSnapshot = snapshot; acceptedSettings = settings; draftAssessment = report.assessment; draftReading = report.reading
                publish(items, report.diagnostics)
            } catch is CancellationError { /* New text must never revive old suggestions. */ }
            catch {
                guard generation == version, !Task.isCancelled else { return }
                publish([], Diagnostics(error: error))
            }
        }
    }
    /// Explains one shown suggestion. Nothing is sent until the user asks; a repeated question is answered from the cache.
    public func explain(index: Int, provider: any SuggestionProvider) {
        guard suggestions.indices.contains(index) else { return }
        explainSuggestion(suggestions[index], assessment: draftAssessment, provider: provider)
    }
    /// Explains one suggestion produced by an intent check.
    public func explainIntentSuggestion(index: Int, provider: any SuggestionProvider) {
        guard case .ready(_, let report) = intentState, report.suggestions.indices.contains(index) else { return }
        explainSuggestion(report.suggestions[index], assessment: report.match == .match ? .natural : .rewrite, provider: provider)
    }
    private func explainSuggestion(_ suggestion: Suggestion, assessment: ResponseValidator.Assessment?, provider: any SuggestionProvider) {
        guard let settings = acceptedSettings, let draft = acceptedSnapshot?.text else { return }
        // Loading or answered: nothing to do. A failed explanation may be retried.
        switch explanations[suggestion.text] {
        case .loading?, .ready?: return
        case .failed?, nil: break
        }
        let key = [TextNormalization.nfkc(draft), suggestion.text, suggestion.register.rawValue, assessment?.rawValue ?? "", settings.language.rawValue,
                   settings.explanationLanguage.resolved.rawValue, prompt.version].joined(separator: "\u{1F}")
        if let cached = explanationCache.get(key) { setExplanation(.ready(cached), for: suggestion.text); return }
        guard budget.reserve(1, limit: settings.dailyCap) else { setExplanation(.failed(.quota), for: suggestion.text); return }
        setExplanation(.loading, for: suggestion.text)
        let version = generation
        explanationTasks.append(Task { [weak self] in
            guard let self else { return }
            do {
                let request = try prompt.explanation(draft: draft, suggestion: suggestion, assessment: assessment, settings: settings)
                let response = try await provider.suggest(request, quality: settings.qualityMode)
                try Task.checkCancellation()
                guard generation == version else { return }
                let text = try ResponseValidator().explanation(response.json)
                explanationCache.put(key, text)
                setExplanation(.ready(text), for: suggestion.text)
            } catch is CancellationError { /* A new check discards old explanations. */ }
            catch {
                guard generation == version, !Task.isCancelled else { return }
                setExplanation(.failed(Diagnostics(error: error)), for: suggestion.text)
            }
        })
    }
    /// Compares the checked draft against a user-supplied intended meaning. Sent only on demand and cached per draft+intent.
    public func checkIntent(_ rawIntent: String, provider: any SuggestionProvider) {
        guard let settings = acceptedSettings, let draft = acceptedSnapshot?.text else { return }
        let intent = rawIntent.components(separatedBy: .newlines)
            .map { String(String.UnicodeScalarView($0.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        let bounded = String(intent.prefix(200))
        guard !bounded.isEmpty else { return }
        intentTask?.cancel(); intentTask = nil
        let key = [TextNormalization.nfkc(draft), TextNormalization.nfkc(bounded), settings.fingerprint, prompt.version].joined(separator: "\u{1F}")
        if let cached = intentCache.get(key) { setIntent(.ready(intent: bounded, report: cached)); return }
        guard budget.reserve(1, limit: settings.dailyCap) else { setIntent(.failed(intent: bounded, status: .quota)); return }
        setIntent(.loading(bounded))
        let version = generation
        intentTask = Task { [weak self] in
            guard let self else { return }
            do {
                let request = try prompt.intentCheck(draft: draft, intent: bounded, settings: settings, lexicon: lexicon, personalEntries: personalEntries)
                let response = try await provider.suggest(request, quality: settings.qualityMode)
                try Task.checkCancellation()
                guard generation == version else { return }
                let report = try ResponseValidator().intentCheck(response.json, draft: draft, intent: bounded, settings: settings)
                if report.match == .match || !report.suggestions.isEmpty { intentCache.put(key, report) }
                setIntent(.ready(intent: bounded, report: report))
            } catch is CancellationError { /* A new check or updated intent discards old results. */ }
            catch {
                guard generation == version, !Task.isCancelled else { return }
                setIntent(.failed(intent: bounded, status: Diagnostics(error: error)))
            }
        }
    }
    public func clearIntent() {
        intentTask?.cancel(); intentTask = nil
        if intentState != .idle { setIntent(.idle) }
    }
    private func setIntent(_ state: IntentCheckState) { intentState = state; onIntentChange?(state) }
    private func setExplanation(_ state: ExplanationState, for text: String) { explanations[text] = state; onExplanationChange?(explanations) }
    public var suggestionDraft: String { acceptedSnapshot?.text ?? "" }
    public func acceptWithRecord(index: Int, current snapshot: DraftSnapshot) -> AcceptedSuggestionRecord? {
        guard snapshot == acceptedSnapshot, !snapshot.secure, suggestions.indices.contains(index) else { cancel(); return nil }
        let chosen = suggestions[index]
        let explanation: String? = if case .ready(let text)? = explanations[chosen.text] { text } else { nil }
        let userIntent: String?
        let intentDifference: String?
        if case .ready(let intent, let report) = intentState {
            userIntent = intent
            intentDifference = report.difference
        } else {
            userIntent = nil
            intentDifference = nil
        }
        let alternatives = suggestions.enumerated()
            .filter { $0.offset != index }
            .prefix(5)
            .map { HistoryAlternative(text: $0.element.text, register: $0.element.register) }
        let record = AcceptedSuggestionRecord(
            draft: snapshot.text,
            suggestion: chosen,
            language: language,
            sourceKind: .polish,
            draftAssessment: draftAssessment,
            draftReading: draftReading,
            userIntent: userIntent,
            intentDifference: intentDifference,
            explanation: explanation,
            alternatives: Array(alternatives),
            appID: snapshot.appID
        )
        cancel()
        return record
    }
    public func acceptIntentWithRecord(index: Int, current snapshot: DraftSnapshot) -> AcceptedSuggestionRecord? {
        guard snapshot == acceptedSnapshot, !snapshot.secure,
              case .ready(let intent, let report) = intentState, report.suggestions.indices.contains(index) else { cancel(); return nil }
        let chosen = report.suggestions[index]
        let explanation: String? = if case .ready(let text)? = explanations[chosen.text] { text } else { nil }
        let alternatives = report.suggestions.enumerated()
            .filter { $0.offset != index }
            .prefix(5)
            .map { HistoryAlternative(text: $0.element.text, register: $0.element.register) }
        let record = AcceptedSuggestionRecord(
            draft: snapshot.text,
            suggestion: chosen,
            language: language,
            sourceKind: .intentRewrite,
            draftAssessment: draftAssessment,
            draftReading: draftReading,
            userIntent: intent,
            intentDifference: report.difference,
            explanation: explanation,
            alternatives: Array(alternatives),
            appID: snapshot.appID
        )
        cancel()
        return record
    }
    public func accept(index: Int, current snapshot: DraftSnapshot) -> String? {
        acceptWithRecord(index: index, current: snapshot)?.suggestion.text
    }
    public func acceptIntentSuggestion(index: Int, current snapshot: DraftSnapshot) -> String? {
        acceptIntentWithRecord(index: index, current: snapshot)?.suggestion.text
    }
}
