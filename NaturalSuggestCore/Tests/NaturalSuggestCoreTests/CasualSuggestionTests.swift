import Foundation
import Testing
@testable import NaturalSuggestCore

struct CasualSuggestionTests {
    @Test func casualVersionsOfCorrectDraftsAreOffByDefault() throws {
        #expect(!SuggestionSettings().casualForCorrectDrafts)
        let saved = try JSONDecoder().decode(SuggestionSettings.self, from: Data(#"{"consent":true,"registerPreference":"both"}"#.utf8))
        #expect(!saved.casualForCorrectDrafts && saved.registerPreference == .both)
        var on = saved; on.casualForCorrectDrafts = true
        #expect(on.fingerprint != saved.fingerprint)
        #expect(try JSONDecoder().decode(SuggestionSettings.self, from: JSONEncoder().encode(on)).casualForCorrectDrafts)
    }
    @Test func theSwitchOnlyAffectsCorrectDrafts() throws {
        let settings = SuggestionSettings()
        let prompt = try PromptBuilder().make(draft: "今何にしていますか", settings: settings)
        #expect(prompt.registers == [.casual, .polite])
        #expect(prompt.user.contains(#""casual_for_correct":false"#))
        // Corrections keep both registers whatever the switch says.
        let rewrite = #"{"assessment":"rewrite","suggestions":[{"text":"今何してる？","register":"casual"},{"text":"今何してますか？","register":"polite"}]}"#
        #expect(try ResponseValidator().validate(Data(rewrite.utf8), draft: "今何にしていますか", settings: settings).map(\.register) == [.casual, .polite])
        var on = settings; on.casualForCorrectDrafts = true
        #expect(try PromptBuilder().make(draft: "はい、分かります", settings: on).user.contains(#""casual_for_correct":true"#))
        var polite = settings; polite.registerPreference = .politeCasual
        #expect(try PromptBuilder().make(draft: "今何にしていますか", settings: polite).registers == [.polite])
    }
}
