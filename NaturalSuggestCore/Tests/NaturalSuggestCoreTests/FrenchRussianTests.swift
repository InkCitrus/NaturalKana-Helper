import Foundation
import Testing
@testable import NaturalSuggestCore

struct FrenchRussianTests {
    private let french = SuggestionLanguage(rawValue: "french")!
    private let russian = SuggestionLanguage(rawValue: "russian")!

    @Test func learnerDraftsAndCandidates() {
        for text in ["Je suis aller au magasin hier.", "Tu peux me dire c'est où la gare ?", "Je voudrais un café.", "Merci !", "Ça va ?", "J’aime bien cette idée."] {
            #expect(french.draftProfile.accepts(text, composingLatin: false))
        }
        for text in ["I have a meeting tomorrow.", "Я завтра работаю.", "Traduis cette phrase en anglais."] {
            #expect(!french.draftProfile.accepts(text, composingLatin: false))
            #expect(!french.acceptsCandidate(text, original: "Je travaille demain."))
        }
        #expect(french.acceptsCandidate("Tu pourrais me dire où se trouve la gare ?", original: "Tu peux me dire c'est où la gare ?"))
        #expect(french.acceptsCandidate("Je voudrais un cafe\u{301}.", original: "Je voudrais un cafe."))
        #expect(!french.acceptsCandidate("Je voudrais 明日.", original: "Je voudrais 明日."))
        #expect(russian.draftProfile.accepts("У меня завтра meeting, поэтому не смогу прийти.", composingLatin: false))
        #expect(russian.acceptsCandidate("У меня завтра встреча, поэтому не смогу прийти.", original: "У меня завтра meeting."))
        #expect(russian.acceptsCandidate("Мой iPhone не работает.", original: "Мой iPhone сломан."))
        #expect(russian.acceptsCandidate("Всё хорошо.", original: "Все хорошо."))
        for text in ["У меня завтра meeting.", "今日は会議です。", "Переведи это предложение на английский."] {
            #expect(!russian.acceptsCandidate(text, original: "У меня завтра meeting."))
        }
        #expect(!russian.draftProfile.accepts("Je travaille demain.", composingLatin: false))
    }

    @Test func automaticLanguageAndSavedSettings() throws {
        let all = SuggestionLanguage.allCases
        #expect(SuggestionLanguage.detect("Je travaille demain.", primary: .english, among: all) == french)
        #expect(SuggestionLanguage.detect("Я завтра работаю.", primary: french, among: all) == russian)
        #expect(SuggestionLanguage.detect("I have a meeting tomorrow.", primary: french, among: all) == .english)
        // English "non-" words are not French; a standalone "non" still is.
        #expect(SuggestionLanguage.detect("Simpson’s Paradox: Don’t forget the confounding varible.(Non-randomness)", primary: .japanese, among: all) == .english)
        #expect(SuggestionLanguage.detect("We support non-profit groups.", primary: .japanese, among: all) == .english)
        #expect(SuggestionLanguage.detect("Non, je ne peux pas venir.", primary: .japanese, among: all) == french)
        for language in [french, russian] {
            var settings = SuggestionSettings(); settings.language = language
            let decoded = try JSONDecoder().decode(SuggestionSettings.self, from: JSONEncoder().encode(settings))
            #expect(decoded.language == language)
            let prompt = try PromptBuilder().make(draft: language.testDraft, settings: settings)
            #expect(prompt.system.contains("Output only \(language.promptName) candidates"))
            #expect(prompt.system.contains("\(language.promptName) phrasing assistant"))
            let payload = try #require(JSONSerialization.jsonObject(with: Data(prompt.user.utf8)) as? [String: Any])
            #expect(payload["language"] as? String == language.rawValue)
            #expect(payload["dialect"] as? String == "off")
        }
    }

    @Test func responseValidationPreservesAccentsAndCyrillic() throws {
        for (language, draft, candidate) in [(french, "Je voudrais un cafe.", "Je voudrais un café."), (russian, "Я завтра работать.", "Я завтра работаю.")] {
            var settings = SuggestionSettings(); settings.language = language
            let data = try JSONSerialization.data(withJSONObject: ["assessment": "rewrite", "suggestions": [["text": candidate, "register": "polite"]]])
            #expect(try ResponseValidator().validate(data, draft: draft, settings: settings).map(\.text) == [candidate])
        }
    }
}
