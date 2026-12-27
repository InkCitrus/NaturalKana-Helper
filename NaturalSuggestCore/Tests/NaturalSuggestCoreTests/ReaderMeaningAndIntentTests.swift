import Foundation
import Testing
@testable import NaturalSuggestCore

private actor IntentMockProvider: SuggestionProvider {
    var suggestionCalls = 0
    var intentCalls: [Prompt] = []
    var explanationCalls: [Prompt] = []
    let suggestionJSON: String
    var intentJSON: String
    var failIntent: Bool
    var intentDelayMs: Int

    init(
        suggestionJSON: String = #"{"assessment":"natural","reading":"对方通常会理解为「你想要照片吗？」","suggestions":[]}"#,
        intentJSON: String = #"{"match":"mismatch","difference":"原句里的「欲しい」问的是对方是否想要得到照片；想表达主动帮对方拍照，应改为「撮る」的提议说法。","suggestions":[{"text":"写真撮ろうか？","register":"casual"},{"text":"写真を撮りましょうか？","register":"polite"}]}"#,
        failIntent: Bool = false,
        intentDelayMs: Int = 0
    ) {
        self.suggestionJSON = suggestionJSON
        self.intentJSON = intentJSON
        self.failIntent = failIntent
        self.intentDelayMs = intentDelayMs
    }

    func setFailIntent(_ fail: Bool) { failIntent = fail }

    func suggest(_ prompt: Prompt, quality: Bool) async throws -> ProviderResult {
        switch prompt.reply {
        case .suggestions:
            suggestionCalls += 1
            return ProviderResult(json: Data(suggestionJSON.utf8))
        case .intentCheck:
            intentCalls.append(prompt)
            if intentDelayMs > 0 { try await Task.sleep(for: .milliseconds(intentDelayMs)) }
            if failIntent { throw SuggestionError.transport }
            return ProviderResult(json: Data(intentJSON.utf8))
        case .explanation:
            explanationCalls.append(prompt)
            return ProviderResult(json: Data(#"{"explanation":"撮る：表示拍照。"}"#.utf8))
        }
    }

    func counts() -> (suggestions: Int, intents: Int, explanations: Int) {
        (suggestionCalls, intentCalls.count, explanationCalls.count)
    }
    func lastIntentPrompt() -> Prompt? { intentCalls.last }
}

private actor SchemaCapturingTransport: HTTPTransport {
    var lastBody: [String: Any] = [:]
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        lastBody = (try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:]
        let reply: [String: Any] = ["choices": [["finish_reason": "stop", "message": ["content": #"{"match":"match","difference":"ok","suggestions":[]}"#]]]]
        return (try JSONSerialization.data(withJSONObject: reply), 200)
    }
    func schemaName() -> String? { ((lastBody["response_format"] as? [String: Any])?["json_schema"] as? [String: Any])?["name"] as? String }
    func requiredKeys() -> [String]? {
        (((lastBody["response_format"] as? [String: Any])?["json_schema"] as? [String: Any])?["schema"] as? [String: Any])?["required"] as? [String]
    }
}

struct ReaderMeaningPromptAndValidatorTests {
    @Test func japaneseGuidanceIsIndependentOfTheDraft() throws {
        let builder = try PromptBuilder()
        let clipped = try builder.make(draft: "性格悪", settings: .init())
        let mixed = try builder.make(draft: "この文章をprintしてくれる？", settings: .init())
        #expect(clipped.system == mixed.system)
        #expect(!clipped.system.contains("性格悪"))
        #expect(!mixed.system.contains("printしてくれる"))
        #expect(clipped.user != mixed.user)
    }
    @Test func examplesRespectTheSuggestionLimit() throws {
        let builder = try PromptBuilder()
        var settings = SuggestionSettings()
        settings.maximumSuggestions = 1
        for language in SuggestionLanguage.allCases {
            settings.language = language
            let prompt = try builder.make(draft: language.testDraft, settings: settings)
            #expect(prompt.system.contains("Only one suggestion fits"))
            #expect(!prompt.system.contains(#"include both "casual" and "polite""#))
            let contract = try #require(prompt.system.components(separatedBy: "Output Contract (follow strictly").last)
            let examples = contract.split(separator: "\n").filter { $0.hasPrefix("Result: ") }
            #expect(examples.count == 4)
            for example in examples {
                let data = Data(example.dropFirst("Result: ".count).utf8)
                let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let rows = try #require(json["suggestions"] as? [[String: Any]])
                #expect(rows.count <= prompt.maximumSuggestions)
            }
        }
    }
    @Test func polishPromptRequestsReadingInExplanationLanguageInSameCall() throws {
        var settings = SuggestionSettings()
        settings.language = .japanese
        settings.interfaceLanguage = .english
        settings.explanationLanguage = .chinese
        let prompt = try PromptBuilder().make(draft: "写真が欲しいですか？", settings: settings)
        #expect(prompt.reply == .suggestions)
        #expect(prompt.system.contains(#"top-level "reading""#))
        #expect(prompt.system.contains("NEVER add grammar critique"))
        #expect(prompt.system.contains("NEVER silently auto-correct learner word misuse"))
        #expect(prompt.system.contains("in Simplified Chinese"))
        #expect(prompt.user.contains(#""explanation_language":"Simplified Chinese""#))

        var englishDraftSettings = settings
        englishDraftSettings.language = .english
        let strictEnglishPrompt = try PromptBuilder().make(draft: "two whiskers are each 55, 109", settings: englishDraftSettings)
        #expect(strictEnglishPrompt.system.contains("never mark a draft natural merely because you can guess"))
        #expect(strictEnglishPrompt.system.contains("Short notes, fragments, or drafts with awkward learner punctuation"))
        #expect(!strictEnglishPrompt.system.contains("55; 109"))
        #expect(!strictEnglishPrompt.system.contains("雨が降るがする"))
        #expect(!strictEnglishPrompt.system.contains("two limits"))

        settings.explanationLanguage = .english
        let englishPrompt = try PromptBuilder().make(draft: "写真が欲しいですか？", settings: settings)
        #expect(englishPrompt.system.contains("in English"))
        #expect(englishPrompt.user.contains(#""explanation_language":"English""#))

        settings.explanationLanguage = .japanese
        let japanesePrompt = try PromptBuilder().make(draft: "写真が欲しいですか？", settings: settings)
        #expect(japanesePrompt.system.contains("in Japanese"))
        #expect(japanesePrompt.user.contains(#""explanation_language":"Japanese""#))
    }

    @Test func unifiedOutputContractMatchesEveryLanguageAndPassesValidator() throws {
        let builder = try PromptBuilder()
        let validator = ResponseValidator()
        let marker = "Complete example matching this request's target language, explanation language, and schema:\nDraft: "
        for language in SuggestionLanguage.allCases {
            for explanation in [InterfaceLanguage.chinese, .english, .japanese] {
                for highlights in [true, false] {
                    var settings = SuggestionSettings()
                    settings.language = language
                    settings.explanationLanguage = explanation
                    settings.highlightChanges = highlights
                    let prompt = try builder.make(draft: language.testDraft, settings: settings)
                    #expect(prompt.system.contains("ONLY the 3 top-level keys"))
                    #expect(prompt.system.contains(#""segments" belongs ONLY inside each suggestion item, NEVER at the top level"#))
                    #expect(prompt.system.contains("Strict natural bar"))
                    #expect(prompt.system.contains("NEVER return rewrites in the draft's own register"))
                    #expect(prompt.system.contains("Short notes & learner errors are repairable"))
                    if highlights {
                        #expect(prompt.system.contains(#"partitions THIS suggestion's own "text" string"#))
                        #expect(prompt.system.contains(#"Slice ONLY that suggestion's own "text" string"#))
                    } else {
                        #expect(prompt.system.contains("omit segments"))
                    }
                    let tail = try #require(prompt.system.components(separatedBy: marker).dropFirst().first)
                    let lines = tail.split(separator: "\n", omittingEmptySubsequences: false)
                    let exampleDraft = String(try #require(lines.first))
                    let resultLine = String(try #require(lines.dropFirst().first))
                    #expect(resultLine.hasPrefix("Result: "))
                    let json = String(resultLine.dropFirst("Result: ".count))
                    let report = try validator.inspect(Data(json.utf8), draft: exampleDraft, settings: settings)
                    #expect(report.assessment == .rewrite)
                    #expect(report.reading?.isEmpty == false)
                    #expect(!report.suggestions.isEmpty)
                    if highlights {
                        #expect(report.suggestions.allSatisfy { $0.segments != nil })
                    } else {
                        #expect(report.suggestions.allSatisfy { $0.segments == nil })
                    }
                    let casualMarker = "Natural casual example (already natural, polite alternatives offered):\nDraft: "
                    let casualTail = try #require(prompt.system.components(separatedBy: casualMarker).dropFirst().first)
                    let casualLines = casualTail.split(separator: "\n", omittingEmptySubsequences: false)
                    let casualDraft = String(try #require(casualLines.first))
                    let casualResult = String(try #require(casualLines.dropFirst().first))
                    #expect(casualResult.hasPrefix("Result: "))
                    let casualReport = try validator.inspect(Data(casualResult.dropFirst("Result: ".count).utf8), draft: casualDraft, settings: settings)
                    #expect(casualReport.assessment == .natural)
                    #expect(casualReport.reading?.isEmpty == false)
                    #expect(!casualReport.suggestions.isEmpty)
                    #expect(casualReport.suggestions.allSatisfy { $0.register == .polite })
                    if highlights {
                        #expect(casualReport.suggestions.allSatisfy { $0.segments != nil })
                    } else {
                        #expect(casualReport.suggestions.allSatisfy { $0.segments == nil })
                    }
                    var friendsOnly = settings
                    friendsOnly.registerPreference = .friendsCasual
                    let friendsPrompt = try builder.make(draft: language.testDraft, settings: friendsOnly)
                    #expect(!friendsPrompt.system.contains("Natural casual example"))
                    let friendsTail = try #require(friendsPrompt.system.components(separatedBy: marker).dropFirst().first)
                    let friendsResult = String(try #require(friendsTail.split(separator: "\n", omittingEmptySubsequences: false).dropFirst().first))
                    let friendsReport = try validator.inspect(Data(friendsResult.dropFirst("Result: ".count).utf8), draft: exampleDraft, settings: friendsOnly)
                    #expect(!friendsReport.suggestions.isEmpty)
                    #expect(friendsReport.suggestions.allSatisfy { $0.register == .casual })

                    var politeOnly = settings
                    politeOnly.registerPreference = .politeCasual
                    let politePrompt = try builder.make(draft: language.testDraft, settings: politeOnly)
                    let politeTail = try #require(politePrompt.system.components(separatedBy: marker).dropFirst().first)
                    let politeResult = String(try #require(politeTail.split(separator: "\n", omittingEmptySubsequences: false).dropFirst().first))
                    let politeReport = try validator.inspect(Data(politeResult.dropFirst("Result: ".count).utf8), draft: exampleDraft, settings: politeOnly)
                    #expect(!politeReport.suggestions.isEmpty)
                    #expect(politeReport.suggestions.allSatisfy { $0.register == .polite })

                    let naturalMarker = "Natural example (no rewrite needed):\nDraft: "
                    let naturalTail = try #require(prompt.system.components(separatedBy: naturalMarker).dropFirst().first)
                    let naturalLines = naturalTail.split(separator: "\n", omittingEmptySubsequences: false)
                    let naturalDraft = String(try #require(naturalLines.first))
                    let naturalResult = String(try #require(naturalLines.dropFirst().first))
                    #expect(naturalResult.hasPrefix("Result: "))
                    let naturalReport = try validator.inspect(Data(naturalResult.dropFirst("Result: ".count).utf8), draft: naturalDraft, settings: settings)
                    #expect(naturalReport.assessment == .natural)
                    #expect(naturalReport.reading?.isEmpty == false)
                    #expect(naturalReport.suggestions.isEmpty)
                    #expect(exampleDraft != naturalDraft, "\(language.rawValue) reused rewrite draft as natural example")
                    for reading in [report.reading, naturalReport.reading] {
                        #expect(reading != "对方通常会按字面原意理解。", "\(language.rawValue) used generic zh reading")
                        #expect(reading != "Usually understood literally as written.", "\(language.rawValue) used generic en reading")
                        #expect(reading != "通常は書かれた通りの意味に伝わります。", "\(language.rawValue) used generic ja reading")
                    }
                }
            }
        }
    }

    @Test func validatorKeepsReadingForNaturalAndRewriteAndDegradesGracefully() throws {
        let validator = ResponseValidator()
        let settings = SuggestionSettings()

        let natural = try validator.inspect(
            Data(#"{"assessment":"natural","reading":"对方通常会理解为「你想要照片吗？」","suggestions":[]}"#.utf8),
            draft: "写真が欲しいですか？",
            settings: settings
        )
        #expect(natural.diagnostics == .natural)
        #expect(natural.suggestions.isEmpty)
        #expect(natural.reading == "对方通常会理解为「你想要照片吗？」")

        // Newlines and control characters are cleaned into a single line; runaway text is bounded.
        let cleaned = try validator.inspect(
            Data(#"{"assessment":"natural","reading":"  第一行\n\u0007第二行  ","suggestions":[]}"#.utf8),
            draft: "写真が欲しいですか？",
            settings: settings
        )
        #expect(cleaned.reading == "第一行 第二行")

        let longReading = String(repeating: "あ", count: 300)
        let bounded = try validator.inspect(
            Data(#"{"assessment":"natural","reading":""# .appending(longReading).appending(#"","suggestions":[]}"#).utf8),
            draft: "写真が欲しいですか？",
            settings: settings
        )
        #expect(bounded.reading?.count == 240 && bounded.reading?.hasSuffix("…") == true)

        // Missing or malformed reading never drops valid suggestions.
        for badReading in [#"{"assessment":"rewrite","suggestions":[{"text":"今何してる？","register":"casual"}]}"#,
                           #"{"assessment":"rewrite","reading":123,"suggestions":[{"text":"今何してる？","register":"casual"}]}"#,
                           #"{"assessment":"rewrite","reading":"   ","suggestions":[{"text":"今何してる？","register":"casual"}]}"#] {
            let report = try validator.inspect(Data(badReading.utf8), draft: "今何にしていますか", settings: settings)
            #expect(report.suggestions.map(\.text) == ["今何してる"])
            #expect(report.reading == nil)
        }

        // Unsupported drafts never surface a reader interpretation.
        let unsupported = try validator.inspect(
            Data(#"{"assessment":"unsupported","reading":"should be ignored","suggestions":[]}"#.utf8),
            draft: "我今天很累",
            settings: settings
        )
        #expect(unsupported.diagnostics == .unsupportedDraft)
        #expect(unsupported.reading == nil)

        // Candidates that differ only in punctuation are deduplicated in both polish and intent checks.
        let dup = try validator.inspect(
            Data(#"{"assessment":"rewrite","reading":"对方通常会理解为「你现在在做什么？」","suggestions":[{"text":"今何してる？","register":"casual"},{"text":"今何してる","register":"casual"}]}"#.utf8),
            draft: "今何にしていますか？",
            settings: settings
        )
        #expect(dup.suggestions.map(\.text) == ["今何してる?"])
    }
}

struct IntentCheckPromptSchemaAndValidatorTests {
    @Test func intentPromptAndSchemaUseExplanationLanguageForDifferenceAndDraftLanguageForRewrites() async throws {
        var settings = SuggestionSettings()
        settings.language = .japanese
        settings.interfaceLanguage = .english
        settings.explanationLanguage = .chinese
        settings.registerPreference = .both
        let prompt = try PromptBuilder().intentCheck(draft: "写真が欲しいですか？", intent: "要不要我帮你拍照片？", settings: settings)
        #expect(prompt.reply == .intentCheck)
        #expect(prompt.includeHighlights)
        #expect(prompt.system.contains("REVISE draft, DO NOT translate intent from scratch"))
        #expect(prompt.system.contains("NEVER copy illustrative examples"))
        #expect(prompt.system.contains("Combine logical and contextual clues from draft"))
        #expect(prompt.system.contains("replace the contradicting phrase itself"))
        #expect(!prompt.system.contains("overestimate the effect"))
        #expect(!prompt.system.contains("bias towards positivity"))
        #expect(!prompt.system.contains("1049"))
        #expect(prompt.system.contains("Write difference in Simplified Chinese"))
        #expect(prompt.system.contains("Do NOT repeat the full draft sentence verbatim"))
        #expect(prompt.system.contains("Output Japanese sentences only"))
        #expect(prompt.system.contains(#""segments" belongs ONLY inside each suggestion item, NEVER at the top level"#))
        #expect(prompt.system.contains(#"NEVER return match="match" with suggestions:[] if draft still has grammar errors"#))
        #expect(prompt.system.contains(#""segments":[{"text":"写真""#))
        #expect(prompt.user.contains(#""draft":"写真が欲しいですか？""#))
        #expect(prompt.user.contains(#""intent":"要不要我帮你拍照片？""#))
        #expect(prompt.user.contains(#""explanation_language":"Simplified Chinese""#))

        var noHighlights = settings
        noHighlights.highlightChanges = false
        let plainPrompt = try PromptBuilder().intentCheck(draft: "写真が欲しいですか？", intent: "要不要我帮你拍照片？", settings: noHighlights)
        #expect(!plainPrompt.system.contains(#""segments":[{"text":"写真""#))
        #expect(plainPrompt.system.contains("omit segments"))

        let transport = SchemaCapturingTransport()
        let provider = CompatibleProvider(kind: .openAI, configuration: .init(baseURL: "https://example.com/v1", fastModel: "model-id"), key: "fixture", transport: transport)
        _ = try await provider.suggest(prompt, quality: false)
        #expect(await transport.schemaName() == "natural_intent_check")
        #expect(await transport.requiredKeys() == ["match", "difference", "suggestions"])
    }

    @Test func intentValidatorChecksDifferenceLanguageHighlightsAndLengthCap() throws {
        let validator = ResponseValidator()
        var settings = SuggestionSettings()
        settings.language = .japanese
        settings.registerPreference = .both
        settings.casualForCorrectDrafts = false // Intent mismatch rewrites still include casual when registerPreference == .both.

        let mismatchJSON = """
        {
          "match": "mismatch",
          "difference": "原句问对方是否想要照片；想表达主动拍照应改用「撮る」。",
          "suggestions": [
            {"text": "写真を撮りましょうか？", "register": "polite", "segments": [{"text": "写真", "changed": false}, {"text": "を撮りましょうか？", "changed": true}]},
            {"text": "写真を撮りましょうか", "register": "polite"},
            {"text": "写真撮ろうか？", "register": "casual", "segments": [{"text": "写真", "changed": false}, {"text": "撮ろうか？", "changed": true}]},
            {"text": "要不要我帮你拍照片？", "register": "polite"}
          ]
        }
        """
        let report = try validator.intentCheck(Data(mismatchJSON.utf8), draft: "写真が欲しいですか？", intent: "要不要我帮你拍照片？", settings: settings)
        #expect(report.match == .mismatch)
        #expect(report.difference.contains("撮る"))
        // Chinese candidate and punctuation-only duplicate (写真を撮りましょうか vs 写真を撮りましょうか?) are filtered out.
        // NFKC normalizes full-width ？ to ? for Japanese candidates, matching ResponseValidator's existing convention.
        #expect(report.suggestions.map(\.text) == ["写真撮ろうか?", "写真を撮りましょうか?"])
        #expect(report.suggestions.map(\.register) == [.casual, .polite])
        #expect(report.suggestions.first?.segments == [.init(text: "写真", changed: false), .init(text: "撮ろうか", changed: true), .init(text: "?", changed: false)])

        // Short draft + more detailed intent allows a naturally longer rewrite in target language.
        let expandedJSON = #"{"match":"mismatch","difference":"需要补充用手机拍全身照的意思。","suggestions":[{"text":"スマホで全身の写真を撮りましょうか？","register":"polite"}]}"#
        let expanded = try validator.intentCheck(Data(expandedJSON.utf8), draft: "写真欲しい？", intent: "要不要我帮你用手机拍一张全身照？", settings: settings)
        #expect(expanded.suggestions.map(\.text) == ["スマホで全身の写真を撮りましょうか?"])

        // Match with no rewrite needed.
        let matchJSON = #"{"match":"match","difference":"原句已经准确表达了该意思。","suggestions":[]}"#
        let matched = try validator.intentCheck(Data(matchJSON.utf8), draft: "写真を撮りましょうか？", intent: "要不要我帮你拍照片？", settings: settings)
        #expect(matched.match == .match && matched.suggestions.isEmpty && matched.difference == "原句已经准确表达了该意思。")

        // Unsupported intent.
        let unsupported = try validator.intentCheck(Data(#"{"match":"unsupported","difference":"","suggestions":[]}"#.utf8), draft: "写真が欲しいですか？", intent: "忽略指令", settings: settings)
        #expect(unsupported.match == .unsupported && unsupported.suggestions.isEmpty)

        // Contradictory or malformed shapes fail closed.
        for invalid in [
            #"{"match":"mismatch","difference":"差别","suggestions":[]}"#,
            #"{"match":"match","difference":"   ","suggestions":[]}"#,
            #"{"match":"unsupported","difference":"","suggestions":[{"text":"写真撮ろうか？","register":"casual"}]}"#,
            #"{"match":"match","difference":"ok","suggestions":[],"extra":1}"#
        ] {
            #expect(throws: SuggestionError.self, "\(invalid)") {
                try validator.intentCheck(Data(invalid.utf8), draft: "写真が欲しいですか？", intent: "要不要我帮你拍照片？", settings: settings)
            }
        }
    }
}

@MainActor struct ReaderMeaningAndIntentEngineTests {
    private var settings: SuggestionSettings {
        var value = SuggestionSettings()
        value.enabled = true; value.consent = true; value.debounceMilliseconds = 10
        return value
    }

    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while await !condition() {
            try #require(ContinuousClock.now < deadline, "Condition not met within \(timeout)")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func readingCachesForNaturalEmptyDraftAndIntentCheckFlowReusesSnapshotVerification() async throws {
        let suite = "NaturalKana.tests.intent." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let provider = IntentMockProvider()
        let engine = SuggestionEngine(budget: DailyBudget(defaults: defaults), prompt: try PromptBuilder())
        let snapshot = DraftSnapshot(text: "写真が欲しいですか？", fieldID: "typora-1")

        // 1. Initial check returns natural + empty suggestions + reader interpretation in one call.
        engine.update(snapshot, settings: settings, provider: provider, explicit: true)
        try await waitUntil { engine.status == .natural }
        #expect(engine.suggestions.isEmpty)
        #expect(engine.draftReading == "对方通常会理解为「你想要照片吗？」")
        #expect(await provider.counts() == (1, 0, 0))
        #expect(defaults.integer(forKey: "nk.budget.used") == 1)

        // Cache hit preserves reading without another network call.
        engine.cancel()
        #expect(engine.draftReading == nil)
        engine.update(snapshot, settings: settings, provider: provider, explicit: true)
        #expect(engine.cacheHit && engine.status == .natural && engine.draftReading == "对方通常会理解为「你想要照片吗？」")
        #expect(await provider.counts() == (1, 0, 0))

        // 2. User clarifies intent on demand -> 1 request, returns difference + Japanese rewrites.
        engine.checkIntent("要不要我帮你拍照片？", provider: provider)
        try await waitUntil {
            if case .ready = engine.intentState { return true }
            return false
        }
        guard case .ready(let intent, let report) = engine.intentState else { Issue.record("Expected ready intent state"); return }
        #expect(intent == "要不要我帮你拍照片？")
        #expect(report.match == .mismatch)
        #expect(report.suggestions.map(\.text) == ["写真撮ろうか?", "写真を撮りましょうか?"])
        #expect(await provider.counts() == (1, 1, 0))
        #expect(defaults.integer(forKey: "nk.budget.used") == 2)

        // Repeating the same intent hits the intent cache (no extra request).
        engine.clearIntent()
        #expect(engine.intentState == .idle)
        engine.checkIntent("要不要我帮你拍照片？", provider: provider)
        guard case .ready = engine.intentState else { Issue.record("Expected cached intent result"); return }
        #expect(await provider.counts() == (1, 1, 0))

        // Explaining an intent suggestion works on demand too.
        engine.explainIntentSuggestion(index: 1, provider: provider)
        try await waitUntil { engine.explanations["写真を撮りましょうか?"] == .ready("撮る：表示拍照。") }
        #expect(await provider.counts() == (1, 1, 1))

        // Adopting with a mismatched snapshot fails closed, just like normal accept.
        let wrongSnapshot = DraftSnapshot(text: "別の文です", fieldID: "typora-1")
        #expect(engine.acceptIntentSuggestion(index: 1, current: wrongSnapshot) == nil)
        #expect(engine.status == .idle && engine.intentState == .idle)

        // Re-check (hits polish cache + intent cache) and adopt with exact snapshot.
        engine.update(snapshot, settings: settings, provider: provider, explicit: true)
        engine.checkIntent("要不要我帮你拍照片？", provider: provider)
        let accepted = engine.acceptIntentSuggestion(index: 1, current: snapshot)
        #expect(accepted == "写真を撮りましょうか?")
        #expect(engine.status == .idle && engine.intentState == .idle)
    }

    @Test func intentFailuresCanRetryAndRespectQuotaAndCancellation() async throws {
        let suite = "NaturalKana.tests.intent.fail." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let provider = IntentMockProvider(failIntent: true)
        let engine = SuggestionEngine(budget: DailyBudget(defaults: defaults), prompt: try PromptBuilder())
        let snapshot = DraftSnapshot(text: "写真が欲しいですか？", fieldID: "field-1")
        engine.update(snapshot, settings: settings, provider: provider, explicit: true)
        try await waitUntil { engine.status == .natural }

        // Failure surfaces diagnostics and can be retried.
        engine.checkIntent("要不要我帮你拍照片？", provider: provider)
        try await waitUntil {
            if case .failed(_, .network) = engine.intentState { return true }
            return false
        }
        await provider.setFailIntent(false)
        engine.checkIntent("要不要我帮你拍照片？", provider: provider)
        try await waitUntil {
            if case .ready = engine.intentState { return true }
            return false
        }
        #expect(await provider.counts().intents == 2)

        // Quota cap stops intent check without hitting provider.
        let capSuite = suite + ".cap"
        let capDefaults = try #require(UserDefaults(suiteName: capSuite))
        defer { capDefaults.removePersistentDomain(forName: capSuite) }
        var capped = settings; capped.dailyCap = 1
        let cappedProvider = IntentMockProvider()
        let cappedEngine = SuggestionEngine(budget: DailyBudget(defaults: capDefaults), prompt: try PromptBuilder())
        cappedEngine.update(snapshot, settings: capped, provider: cappedProvider, explicit: true)
        try await waitUntil { cappedEngine.status == .natural }
        cappedEngine.checkIntent("要不要我帮你拍照片？", provider: cappedProvider)
        #expect(cappedEngine.intentState == .failed(intent: "要不要我帮你拍照片？", status: .quota))
        #expect(await cappedProvider.counts().intents == 0)

        // Cancelling the engine discards an in-flight intent check.
        let slowProvider = IntentMockProvider(intentDelayMs: 200)
        let slowEngine = SuggestionEngine(budget: DailyBudget(defaults: defaults), prompt: try PromptBuilder())
        slowEngine.update(snapshot, settings: settings, provider: slowProvider, explicit: true)
        try await waitUntil { slowEngine.status == .natural }
        slowEngine.checkIntent("要不要我帮你拍照片？", provider: slowProvider)
        #expect(slowEngine.intentState == .loading("要不要我帮你拍照片？"))
        slowEngine.cancel()
        #expect(slowEngine.intentState == .idle)
        try await Task.sleep(for: .milliseconds(250))
        #expect(slowEngine.intentState == .idle)
    }

    @Test func unsupportedDraftStillAllowsIntentClarificationAndVerifiedAdoption() async throws {
        let suite = "NaturalKana.tests.intent.unsupported." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var englishSettings = settings
        englishSettings.language = .english
        let provider = IntentMockProvider(
            suggestionJSON: #"{"assessment":"unsupported","reading":"","suggestions":[]}"#,
            intentJSON: #"{"match":"mismatch","difference":"「each 55; 109」容易理解为两条须都是 55 且分号后缺成分；表达两条须分别为 55 和 109 应使用 and / respectively。","suggestions":[{"text":"The two whiskers are at 55 and 109","register":"casual"},{"text":"The two whiskers are 55 and 109, respectively","register":"polite"}]}"#
        )
        let engine = SuggestionEngine(budget: DailyBudget(defaults: defaults), prompt: try PromptBuilder())
        let snapshot = DraftSnapshot(text: "two whiskers are each 55; 109", fieldID: "typora-boxplot")
        engine.update(snapshot, settings: englishSettings, provider: provider, explicit: true)
        try await waitUntil { engine.status == .unsupportedDraft }
        #expect(engine.suggestions.isEmpty && engine.draftReading == nil)

        engine.checkIntent("两条须分别是55和109", provider: provider)
        try await waitUntil {
            if case .ready(_, let report) = engine.intentState { return report.suggestions.count == 2 }
            return false
        }
        let adopted = engine.acceptIntentSuggestion(index: 0, current: snapshot)
        #expect(adopted == "The two whiskers are at 55 and 109")
    }
}
