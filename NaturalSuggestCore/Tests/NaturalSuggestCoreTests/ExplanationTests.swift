import Foundation
import Testing
@testable import NaturalSuggestCore

private actor ExplainingProvider: SuggestionProvider {
    var suggestionCalls = 0
    var explanations: [Prompt] = []
    let answer: String
    let fails: Bool
    init(answer: String = #"{"explanation":"「に」は不要です。"}"#, fails: Bool = false) { self.answer = answer; self.fails = fails }
    func suggest(_ prompt: Prompt, quality: Bool) async throws -> ProviderResult {
        guard prompt.reply == .explanation else {
            suggestionCalls += 1
            return ProviderResult(json: Data(#"{"assessment":"rewrite","suggestions":[{"text":"今何してる？","register":"casual"},{"text":"今何をしていますか？","register":"polite"}]}"#.utf8))
        }
        explanations.append(prompt)
        if fails { throw SuggestionError.invalidResponse }
        return ProviderResult(json: Data(answer.utf8))
    }
    func counts() -> (suggestions: Int, explanations: Int) { (suggestionCalls, explanations.count) }
    func lastExplanation() -> Prompt? { explanations.last }
}

private actor CapturingTransport: HTTPTransport {
    var body: [String: Any] = [:]
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        body = (try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:]
        let reply: [String: Any] = ["choices": [["finish_reason": "stop", "message": ["content": #"{"explanation":"ok"}"#]]]]
        return (try JSONSerialization.data(withJSONObject: reply), 200)
    }
    func schemaName() -> String? { ((body["response_format"] as? [String: Any])?["json_schema"] as? [String: Any])?["name"] as? String }
}

struct ExplanationPromptTests {
    @Test func explanationPromptUsesItsIndependentLanguage() throws {
        var settings = SuggestionSettings(); settings.interfaceLanguage = .japanese; settings.explanationLanguage = .english
        let prompt = try PromptBuilder().explanation(draft: "今何にしていますか", suggestion: Suggestion(text: "今何してる？", register: .casual), settings: settings)
        #expect(prompt.reply == .explanation)
        #expect(prompt.system.contains("short entry in English"))
        #expect(prompt.system.contains("Never present a grammar or meaning fix as a matter of tone"))
        #expect(prompt.system.contains("Skip trivial edits"))
        let payload = try #require(try JSONSerialization.jsonObject(with: Data(prompt.user.utf8)) as? [String: String])
        #expect(payload["draft"] == "今何にしていますか")
        #expect(payload["suggestion"] == "今何してる？")
        #expect(payload["register"] == "casual")
        #expect(payload["explanation_language"] == "English")
        #expect(payload["draft_assessment"] == nil)
        settings.explanationLanguage = .chinese
        let chinese = try PromptBuilder().explanation(draft: "a b", suggestion: .init(text: "c d", register: .polite), assessment: .natural, settings: settings)
        #expect(chinese.system.contains("short entry in Simplified Chinese"))
        // The example answers are in the reader's language, and the model learns whether the draft was already correct.
        #expect(chinese.system.contains("原句正确。"))
        #expect(chinese.system.contains("usage dictionary") && chinese.system.contains("No second person"))
        #expect(chinese.user.contains(#""draft_assessment":"natural""#))
    }
    @Test func explanationExamplesAreValidAnswers() throws {
        for language in [InterfaceLanguage.chinese, .english, .japanese] {
            var settings = SuggestionSettings(); settings.explanationLanguage = language
            let system = try PromptBuilder().explanation(draft: "a b", suggestion: .init(text: "c d", register: .casual), settings: settings).system
            let answers = system.split(separator: "\n").filter { $0.hasPrefix("Result: ") }.map { String($0.dropFirst(8)) }
            #expect(answers.count == 2)
            for answer in answers { #expect(try ResponseValidator().explanation(Data(answer.utf8)).contains("\n")) }
        }
    }
    @Test func suggestionPromptsStillAskForSuggestions() throws {
        var settings = SuggestionSettings(); settings.enabled = true
        #expect(try PromptBuilder().make(draft: "今何にしていますか", settings: settings).reply == .suggestions)
    }
    @Test func schemaProvidersReceiveTheExplanationSchema() async throws {
        let transport = CapturingTransport()
        let provider = CompatibleProvider(kind: .openAI, configuration: .init(baseURL: "https://example.com/v1", fastModel: "model-id"), key: "fixture", transport: transport)
        _ = try await provider.suggest(Prompt(system: "s", user: "u", reply: .explanation))
        #expect(await transport.schemaName() == "natural_explanation")
        _ = try await provider.suggest(Prompt(system: "s", user: "u"))
        #expect(await transport.schemaName() == "natural_suggestions")
    }
}

struct ExplanationValidatorTests {
    private func explain(_ json: String) throws -> String { try ResponseValidator().explanation(Data(json.utf8)) }
    @Test func keepsLinesAndRemovesControlCharacters() throws {
        #expect(try explain(#"{"explanation":"  First point.\n\n\u0007Second point.  "}"#) == "First point.\nSecond point.")
    }
    @Test func rejectsOtherShapes() {
        for json in [#"{"explanation":"  "}"#, #"{"explanation":"a","note":"b"}"#, #"{"suggestions":[]}"#, #"{"explanation":3}"#, "plain text"] {
            #expect(throws: SuggestionError.self, "\(json)") { try explain(json) }
        }
    }
    @Test func shortensRunawayAnswers() throws {
        let text = try explain(#"{"explanation":""# + String(repeating: "a", count: 900) + #""}"#)
        #expect(text.count == 600 && text.hasSuffix("…"))
    }
}

@MainActor struct ExplanationEngineTests {
    private var settings: SuggestionSettings { var value = SuggestionSettings(); value.enabled = true; value.consent = true; value.debounceMilliseconds = 10; return value }
    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while await !condition() {
            try #require(ContinuousClock.now < deadline, "Condition not met within \(timeout)")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
    private func ready(_ provider: ExplainingProvider, _ defaults: UserDefaults) async throws -> SuggestionEngine {
        let engine = SuggestionEngine(budget: DailyBudget(defaults: defaults), prompt: try PromptBuilder())
        engine.update(.init(text: "今何にしていますか", fieldID: "a"), settings: settings, provider: provider, explicit: true)
        try await waitUntil { engine.status == .ready }
        return engine
    }

    @Test func explanationsAreRequestedOnlyWhenAskedAndOnlyOnce() async throws {
        let suite = "NaturalKana.tests.explain." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let provider = ExplainingProvider()
        let engine = try await ready(provider, defaults)
        #expect(await provider.counts().suggestions == 1)
        #expect(await provider.counts().explanations == 0)
        #expect(defaults.integer(forKey: "nk.budget.used") == 1)

        let polite = try #require(engine.suggestions.last?.text)
        var published: [[String: ExplanationState]] = []
        engine.onExplanationChange = { published.append($0) }
        engine.explain(index: 1, provider: provider)
        #expect(engine.explanations[polite] == .loading)
        try await waitUntil { engine.explanations[polite] == .ready("「に」は不要です。") }
        #expect(await provider.lastExplanation()?.user.contains(polite) == true)
        #expect(await provider.lastExplanation()?.user.contains(#""draft_assessment":"rewrite""#) == true)
        #expect(defaults.integer(forKey: "nk.budget.used") == 2)

        // Asking again, or asking after the same draft is checked again, reuses the answer.
        engine.explain(index: 1, provider: provider)
        engine.update(.init(text: "今何にしていますか", fieldID: "a"), settings: settings, provider: provider, explicit: true)
        #expect(engine.explanations.isEmpty)
        engine.explain(index: 1, provider: provider)
        #expect(engine.explanations[polite] == .ready("「に」は不要です。"))
        #expect(await provider.counts().suggestions == 1)
        #expect(await provider.counts().explanations == 1)
        #expect(defaults.integer(forKey: "nk.budget.used") == 2)
        #expect(published.first == [polite: .loading])
    }

    @Test func newChecksDiscardPendingExplanations() async throws {
        let suite = "NaturalKana.tests.explain." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let provider = ExplainingProvider()
        let engine = try await ready(provider, defaults)
        engine.explain(index: 0, provider: provider)
        engine.cancel()
        #expect(engine.explanations.isEmpty)
        engine.explain(index: 0, provider: provider)
        try await Task.sleep(for: .milliseconds(50))
        #expect(engine.explanations.isEmpty)
    }

    @Test func failuresCanBeRetriedAndQuotaIsRespected() async throws {
        let suite = "NaturalKana.tests.explain." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let provider = ExplainingProvider(fails: true)
        let engine = try await ready(provider, defaults)
        let casual = try #require(engine.suggestions.first?.text)
        engine.explain(index: 0, provider: provider)
        try await waitUntil { engine.explanations[casual] == .failed(.invalidResponse) }
        engine.explain(index: 0, provider: provider)
        try await waitUntil { await provider.counts().explanations == 2 }

        let limited = ExplainingProvider()
        var capped = settings; capped.dailyCap = 1
        let other = SuggestionEngine(budget: DailyBudget(defaults: try #require(UserDefaults(suiteName: suite + ".cap"))), prompt: try PromptBuilder())
        defer { UserDefaults.standard.removePersistentDomain(forName: suite + ".cap") }
        other.update(.init(text: "今何にしていますか", fieldID: "a"), settings: capped, provider: limited, explicit: true)
        try await waitUntil { other.status == .ready }
        other.explain(index: 0, provider: limited)
        #expect(other.explanations[casual] == .failed(.quota))
        #expect(await limited.counts().explanations == 0)
    }
}
