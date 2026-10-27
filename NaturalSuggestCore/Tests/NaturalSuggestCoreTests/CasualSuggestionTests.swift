import Foundation
import Testing
@testable import NaturalSuggestCore

struct CasualSuggestionTests {
    @Test func casualSuggestionsAreOffByDefaultAndForSavedSettings() throws {
        #expect(!SuggestionSettings().casualSuggestions)
        let saved = try JSONDecoder().decode(SuggestionSettings.self, from: Data(#"{"consent":true,"registerPreference":"both"}"#.utf8))
        #expect(!saved.casualSuggestions && saved.effectiveRegisterPreference == .politeCasual)
        var on = saved; on.casualSuggestions = true
        #expect(on.effectiveRegisterPreference == .both)
        #expect(on.fingerprint != saved.fingerprint)
        #expect(try JSONDecoder().decode(SuggestionSettings.self, from: JSONEncoder().encode(on)).casualSuggestions)
        // With casual on, the register choice applies as before.
        on.registerPreference = .politeCasual
        #expect(on.effectiveRegisterPreference == .politeCasual)
        on.registerPreference = .friendsCasual
        #expect(on.effectiveRegisterPreference == .friendsCasual)
    }
    @Test func withoutCasualOnlyPoliteIsRequestedAndShown() throws {
        let settings = SuggestionSettings()
        let prompt = try PromptBuilder().make(draft: "今何にしていますか", settings: settings)
        #expect(prompt.registers == [.polite])
        #expect(prompt.user.contains(#""register_pref":"politeCasual""#))
        let json = #"{"assessment":"rewrite","suggestions":[{"text":"今何してる？","register":"casual"},{"text":"今何してますか？","register":"polite"}]}"#
        #expect(try ResponseValidator().validate(Data(json.utf8), draft: "今何にしていますか", settings: settings).map(\.register) == [.polite])
        var kansai = settings; kansai.dialect = .kansai
        #expect(try PromptBuilder().make(draft: "今何にしていますか", settings: kansai).registers == [.polite, .kansai])
        #expect(try PromptBuilder().make(draft: "今何にしていますか", settings: .bothRegisters).registers == [.casual, .polite])
    }
}
