import Foundation
import Testing
@testable import NaturalSuggestCore

private struct LanguageFixture: Sendable {
    let id: String
    let draft: String
    let casual: String
    let polite: String
    let wrongLanguage: String
    var language: SuggestionLanguage { SuggestionLanguage(rawValue: id)! }
    var response: Data {
        try! JSONSerialization.data(withJSONObject: ["assessment": "rewrite", "suggestions": [
            ["text": polite, "register": "polite"],
            ["text": casual, "register": "casual"],
            ["text": casual, "register": "casual"],
            ["text": wrongLanguage, "register": "casual"]
        ]])
    }
    static let all: [LanguageFixture] = [
        .init(id: "japanese", draft: "昨日友達を会いました。", casual: "昨日友達に会った。", polite: "昨日友達に会いました。", wrongLanguage: "Yesterday I met a friend."),
        .init(id: "english", draft: "Yesterday I go to school.", casual: "Yesterday I went to school.", polite: "Yesterday, I went to school.", wrongLanguage: "昨日学校に行きました。"),
        .init(id: "chinese", draft: "我明天有工作，所以请等一点我。", casual: "我明天要上班，你等我一下。", polite: "我明天要上班，麻烦您稍等一下。", wrongLanguage: "明日は仕事だから待ってください。"),
        .init(id: "korean", draft: "저는 어제 친구가 만났어요.", casual: "나 어제 친구 만났어.", polite: "저는 어제 친구를 만났어요.", wrongLanguage: "昨日友達に会いました。"),
        .init(id: "french", draft: "Tu peux me dire c'est où la gare ?", casual: "Tu peux me dire où est la gare ?", polite: "Tu pourrais me dire où est la gare ?", wrongLanguage: "Я завтра работаю."),
        .init(id: "russian", draft: "Я завтра идти на работу.", casual: "Я завтра пойду на работу.", polite: "Завтра я пойду на работу.", wrongLanguage: "Je travaille demain.")
    ]
}

struct MultilingualPipelineTests {
    @Test func allBundledLanguagesHaveRealisticDetectionAndPromptRoutes() throws {
        #expect(Set(SuggestionLanguage.allCases.map(\.rawValue)) == Set(LanguageFixture.all.map(\.id)))
        for fixture in LanguageFixture.all {
            #expect(fixture.language.draftProfile.accepts(fixture.draft, composingLatin: false))
            #expect(SuggestionLanguage.detect(fixture.draft, primary: .japanese, among: SuggestionLanguage.allCases) == fixture.language)
            var settings = SuggestionSettings.bothRegisters
            settings.autoLanguage = true; settings.language = .japanese
            let resolved = try #require(settings.resolvingLanguage(for: fixture.draft))
            #expect(resolved.language == fixture.language)
            let prompt = try PromptBuilder().make(draft: fixture.draft, settings: resolved)
            #expect(prompt.system.contains("Output only \(fixture.language.promptName) candidates"))
            let payload = try #require(JSONSerialization.jsonObject(with: Data(prompt.user.utf8)) as? [String: Any])
            #expect(payload["language"] as? String == fixture.id)
            #expect(payload["dialect"] as? String == "off")
        }
    }

    @Test func everyLanguageValidatesOrdersAndFiltersItsOwnResponse() throws {
        for fixture in LanguageFixture.all {
            var settings = SuggestionSettings.bothRegisters; settings.language = fixture.language
            let report = try ResponseValidator().inspect(fixture.response, draft: fixture.draft, settings: settings)
            #expect(report.diagnostics == .ready)
            #expect(report.receivedCount == 4)
            #expect(report.suggestions.map(\.text) == [fixture.casual, fixture.polite])
            #expect(report.suggestions.map(\.register) == [.casual, .polite])
            settings.registerPreference = .politeCasual
            #expect(try ResponseValidator().validate(fixture.response, draft: fixture.draft, settings: settings).map(\.text) == [fixture.polite])
            let natural = Data(#"{"assessment":"natural","suggestions":[]}"#.utf8)
            #expect(try ResponseValidator().inspect(natural, draft: fixture.draft, settings: settings).diagnostics == .natural)
        }
    }
}

private actor MultilingualRoutingProvider: SuggestionProvider {
    private var requestedLanguages: [String] = []
    func suggest(_ prompt: Prompt, quality: Bool) async throws -> ProviderResult {
        guard let object = try JSONSerialization.jsonObject(with: Data(prompt.user.utf8)) as? [String: Any],
              let id = object["language"] as? String,
              let fixture = LanguageFixture.all.first(where: { $0.id == id }) else { throw SuggestionError.configuration }
        requestedLanguages.append(id)
        return ProviderResult(json: fixture.response)
    }
    func calls() -> [String] { requestedLanguages }
}

@MainActor struct MultilingualEngineTests {
    @Test func autoLanguageRunsEachPipelineAndDisabledLanguagesDoNotRequest() async throws {
        let suite = "NaturalKana.multilingual-tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let engine = SuggestionEngine(budget: DailyBudget(defaults: defaults), prompt: try PromptBuilder())
        let provider = MultilingualRoutingProvider()
        var settings = SuggestionSettings.bothRegisters
        settings.enabled = true; settings.consent = true; settings.autoLanguage = true; settings.language = .japanese
        for (index, fixture) in LanguageFixture.all.enumerated() {
            let snapshot = DraftSnapshot(text: fixture.draft, fieldID: "fixture-\(fixture.id)")
            engine.update(snapshot, settings: settings, provider: provider, explicit: true)
            let deadline = ContinuousClock.now + .seconds(5)
            while await provider.calls().count < index + 1 || engine.status == .waiting || engine.status == .requesting {
                try #require(ContinuousClock.now < deadline, "Pipeline did not finish: \(fixture.id), \(engine.status)")
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(engine.status == .ready)
            #expect(engine.language == fixture.language)
            #expect(engine.suggestions.map(\.text) == [fixture.casual, fixture.polite])
            #expect(engine.accept(index: 0, current: snapshot) == fixture.casual)
        }
        #expect(await provider.calls() == LanguageFixture.all.map(\.id))
        for fixture in LanguageFixture.all {
            var disabled = settings; disabled.setSuggestions(false, for: fixture.language)
            engine.update(DraftSnapshot(text: fixture.draft, fieldID: "disabled-\(fixture.id)"), settings: disabled, provider: provider, explicit: true)
            #expect(engine.suggestions.isEmpty)
            #expect(engine.status == .disabled)
        }
        #expect(await provider.calls().count == LanguageFixture.all.count)
    }
}
