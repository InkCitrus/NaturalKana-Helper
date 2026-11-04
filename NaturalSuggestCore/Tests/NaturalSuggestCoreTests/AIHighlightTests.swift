import Foundation
import Testing
@testable import NaturalSuggestCore

struct AIHighlightTests {
    private func inspect(_ row: [String: Any], draft: String = "この映画はとても恐怖", settings: SuggestionSettings = SuggestionSettings()) throws -> Suggestion {
        let data = try JSONSerialization.data(withJSONObject: ["assessment": "rewrite", "suggestions": [row]])
        return try #require(ResponseValidator().validate(data, draft: draft, settings: settings).first)
    }
    @Test(arguments: ["怖い", "恐ろしい"])
    func japaneseSemanticUnitsStayWhole(_ word: String) throws {
        let candidate = "この映画はとても" + word
        let result = try inspect(["text": candidate, "register": "casual", "segments": [
            ["text": "この映画はとても", "changed": false], ["text": word, "changed": true]]])
        #expect(result.segments == [.init(text: "この映画はとても", changed: false), .init(text: word, changed: true)])
        #expect(result.text == candidate)
    }
    @Test func repeatedFragmentsKeepTheirOwnPosition() {
        let result = AIHighlights.validate([["text": "cat ", "changed": false], ["text": "cat", "changed": true]],
                                           raw: "cat cat", candidate: "cat cat", preservePunctuation: false)
        #expect(result == [.init(text: "cat ", changed: false), .init(text: "cat", changed: true)])
    }
    @Test func badAnnotationsDoNotDiscardOrChangeAValidSuggestion() throws {
        let candidate = "この映画はとても怖い"
        let invalid: [Any] = [NSNull(), [], "<b>怖い</b>", [["text": "wrong", "changed": true]],
                              [["text": candidate, "changed": 1]], [["text": candidate, "changed": "true"]],
                              [["text": candidate, "changed": true, "extra": "ignored?"]],
                              [["text": "", "changed": true], ["text": candidate, "changed": false]]]
        for value in invalid {
            let result = try inspect(["text": candidate, "register": "casual", "segments": value])
            #expect(result.text == candidate)
            #expect(result.segments == nil)
        }
        #expect(try inspect(["text": candidate, "register": "casual"]).segments == nil)
    }
    @Test func normalizationAndRemovedFinalPunctuationKeepTheRange() throws {
        var settings = SuggestionSettings(); settings.language = .english
        let result = try inspect(["text": "  Ｉ really like it.  ", "register": "casual", "segments": [
            ["text": "  Ｉ ", "changed": false], ["text": "really", "changed": true], ["text": " like it.  ", "changed": false]]],
                                 draft: "I very like it", settings: settings)
        #expect(result.text == "I really like it")
        #expect(result.segments == [.init(text: "I ", changed: false), .init(text: "really", changed: true), .init(text: " like it", changed: false)])
    }
    @Test func punctuationAndSpacesAreNeverBlue() {
        #expect(AIHighlights.validate([["text": "word! next", "changed": true]], raw: "word! next", candidate: "word! next", preservePunctuation: false) == [
            .init(text: "word", changed: true), .init(text: "! ", changed: false), .init(text: "next", changed: true)])
    }
    @Test(arguments: ["e\u{301}", "👨‍👩‍👧‍👦", "🇯🇵", "가"])
    func annotationsCannotSplitComposedCharacters(_ text: String) {
        let split = text.unicodeScalars.map { ["text": String($0), "changed": true] as [String: Any] }
        #expect(AIHighlights.validate(split, raw: text, candidate: text, preservePunctuation: true) == nil)
    }
    @Test func canonicallyEqualButDifferentBytesAreRejectedWithoutIndexingPastTheEnd() {
        #expect(AIHighlights.validate([["text": "e", "changed": false], ["text": "\u{301}", "changed": true]],
                                     raw: "é", candidate: "é", preservePunctuation: false) == nil)
    }
    @Test func chinesePunctuationAndWholeGraphemesSurvive() {
        let text = "请稍等，朋友。"
        let spans = AIHighlights.validate([["text": "请稍等", "changed": true], ["text": "，朋友。", "changed": false]], raw: text, candidate: text, preservePunctuation: true)
        #expect(spans?.map(\.text).joined() == text)
        #expect(spans?.first == .init(text: "请稍等", changed: true))
    }
    @Test func disabledHighlightingOmitsAnnotationsFromThePromptAndSchema() throws {
        var settings = SuggestionSettings(); settings.highlightChanges = false
        let prompt = try PromptBuilder().make(draft: "この映画はとても恐怖", settings: settings)
        #expect(!prompt.includeHighlights && prompt.system.contains("omit segments"))
        let schema = CompatibleProvider.schema(maximumSuggestions: 5, includeHighlights: false)
        let properties = try #require(schema["properties"] as? [String: Any])
        let items = try #require((properties["suggestions"] as? [String: Any])?["items"] as? [String: Any])
        #expect(items["required"] as? [String] == ["text", "register"])
    }
    @Test func highlightsAreRequestedWithTheRewriteNotAsAnExtraRequest() throws {
        let prompt = try PromptBuilder().make(draft: "この映画はとても恐怖", settings: .init())
        #expect(prompt.reply == .suggestions && prompt.includeHighlights)
        #expect(prompt.system.contains("mark all of 怖い"))
        #expect(prompt.system.contains("Concatenating every segment.text MUST reproduce"))
        let schema = CompatibleProvider.schema(maximumSuggestions: 5)
        let properties = try #require(schema["properties"] as? [String: Any])
        let items = try #require((properties["suggestions"] as? [String: Any])?["items"] as? [String: Any])
        #expect((items["required"] as? [String])?.contains("segments") == true)
    }
    @Test func tenLongCJKCandidatesFitWithTheirAnnotations() throws {
        var settings = SuggestionSettings(); settings.language = .chinese; settings.maximumSuggestions = 10
        let rows = (0..<10).map { index -> [String: Any] in
            let text = String(repeating: "新的", count: 299) + "甲\(index)"
            return ["text": text, "register": "casual", "segments": [["text": text, "changed": true]]]
        }
        let data = try JSONSerialization.data(withJSONObject: ["assessment": "rewrite", "suggestions": rows])
        #expect(data.count > 32_768)
        let report = try ResponseValidator().inspect(data, draft: String(repeating: "原", count: 200), settings: settings)
        #expect(report.suggestions.count == 10)
        #expect(report.suggestions.allSatisfy { $0.segments?.map(\.text).joined() == $0.text })
    }
}

struct IndependentExplanationLanguageTests {
    @Test func legacyLanguageIsPreservedThenCanChangeIndependently() throws {
        var settings = try JSONDecoder().decode(SuggestionSettings.self, from: Data(#"{"interfaceLanguage":"japanese","language":"english"}"#.utf8))
        #expect(settings.explanationLanguage == .japanese)
        settings.interfaceLanguage = .english
        settings.explanationLanguage = .chinese
        let restored = try JSONDecoder().decode(SuggestionSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored.interfaceLanguage == .english && restored.explanationLanguage == .chinese && restored.language == .english)
        let unknown = try JSONDecoder().decode(SuggestionSettings.self, from: Data(#"{"interfaceLanguage":"japanese","explanationLanguage":"future"}"#.utf8))
        #expect(unknown.explanationLanguage == .japanese)
    }
    @Test(arguments: [InterfaceLanguage.chinese, .english, .japanese])
    func interfaceChangesNeverChangeTheAIExplanation(_ interface: InterfaceLanguage) throws {
        var settings = SuggestionSettings(); settings.interfaceLanguage = interface; settings.explanationLanguage = .chinese
        let prompt = try PromptBuilder().explanation(draft: "a b", suggestion: .init(text: "c d", register: .polite), settings: settings)
        #expect(prompt.system.contains("in Simplified Chinese"))
        #expect(prompt.user.contains(#""explanation_language":"Simplified Chinese""#))
        #expect(settings.language == .japanese)
    }
}
