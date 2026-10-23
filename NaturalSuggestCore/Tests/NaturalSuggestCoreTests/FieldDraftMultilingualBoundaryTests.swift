import Foundation
import Testing
@testable import NaturalSuggestCore

struct FieldDraftMultilingualBoundaryTests {
    private func draft(_ value: String, at caret: Int) throws -> FieldDraft {
        try FieldDraft.make(value: value, selection: NSRange(location: caret, length: 0)).get()
    }

    @Test(arguments: [" ", "\u{00A0}", "\u{202F}"])
    func frenchClosingGuillemetBelongsToItsQuotedSentence(_ space: String) throws {
        let first = "«" + space + "C’est une bonne idée" + space + "!" + space + "»"
        let second = "La réunion commence à 15 h 30."
        let value = first + " " + second, secondRange = (value as NSString).range(of: second)
        let expected = FieldDraft(text: first, range: NSRange(location: 0, length: first.utf16.count))
        for caret in 0..<secondRange.location { #expect(try draft(value, at: caret) == expected) }
        #expect(try draft(value, at: secondRange.location) == FieldDraft(text: second, range: secondRange))
        #expect(try draft(value, at: value.utf16.count) == FieldDraft(text: second, range: secondRange))
        #expect((value as NSString).replacingCharacters(in: expected.range, with: "Nouvelle phrase.") == "Nouvelle phrase. " + second)
    }

    @Test func aClosingQuoteWithoutAMatchingOpenerStaysInItsOwnToken() throws {
        let value = "First sentence. » Second sentence."
        #expect(try draft(value, at: 2).text == "First sentence.")
        #expect(try draft(value, at: value.utf16.count).text == "» Second sentence.")
        let independent = "First sentence. « Second sentence. »"
        #expect(try draft(independent, at: 2).text == "First sentence.")
        #expect(try draft(independent, at: independent.utf16.count).text == "« Second sentence. »")
    }

    @Test func frenchWordApostrophesDoNotCloseSingleQuotationMarks() throws {
        let first = "‘C’est une bonne idée ! ’", second = "La réunion commence."
        let value = first + " " + second, range = (value as NSString).range(of: first)
        #expect(try draft(value, at: 3) == FieldDraft(text: first, range: range))
        #expect(try draft(value, at: NSMaxRange(range) - 1) == FieldDraft(text: first, range: range))
        #expect(try draft(value, at: value.utf16.count).text == second)
    }

    @Test func englishContractionsAndRussianAccentsKeepTheirSingleQuotePair() throws {
        for (first, second) in [
            ("‘I’m ready. ’", "He has a question."),
            ("‘У меня подъём в семь. ’", "Потом я завтракаю.")
        ] {
            let value = first + " " + second, range = (value as NSString).range(of: first)
            #expect(try draft(value, at: 3) == FieldDraft(text: first, range: range))
            #expect(try draft(value, at: NSMaxRange(range) - 1) == FieldDraft(text: first, range: range))
            #expect(try draft(value, at: value.utf16.count).text == second)
        }
    }

    @Test(arguments: ["\n", "\r\n", "\u{2028}", "\u{2029}"])
    func closingQuotesNeverJoinAcrossLines(_ separator: String) throws {
        let first = "« Première phrase !", second = "» Deuxième phrase."
        let value = first + separator + second
        #expect(try draft(value, at: first.utf16.count).text == first)
        #expect(try draft(value, at: value.utf16.count).text == second)
    }

    @Test func russianStreetAbbreviationUsesTheRussianTokenizerRules() throws {
        let first = "Я живу на ул. Ленина.", second = "Завтра еду в Санкт-Петербург."
        let value = first + " " + second
        let expected = FieldDraft(text: first, range: NSRange(location: 0, length: first.utf16.count))
        for part in ["Я", "ул.", "Ленина"] {
            #expect(try draft(value, at: (value as NSString).range(of: part).location) == expected)
        }
        #expect(try draft(value, at: value.utf16.count).text == second)
    }

    @Test func russianYearAndWeightAbbreviationsDoNotMergeDistinctSentences() throws {
        for (first, second) in [
            ("Это произошло в 2026 г.", "Потом всё изменилось."),
            ("Вес указан в г.", "Масса нетто — 200 г.")
        ] {
            let value = first + " " + second
            let secondRange = (value as NSString).range(of: second)
            #expect(try draft(value, at: 1).text == first)
            #expect(try draft(value, at: secondRange.location) == FieldDraft(text: second, range: secondRange))
        }
    }

    @Test func anAmbiguousRussianCityAbbreviationCanBeSelectedExplicitly() throws {
        let first = "Я живу в г. Москве.", value = first + " Завтра еду в Санкт-Петербург."
        let range = NSRange(location: 0, length: first.utf16.count)
        let selected = try FieldDraft.make(value: value, selection: range).get()
        #expect(selected == FieldDraft(text: first, range: range))
        #expect((value as NSString).replacingCharacters(in: selected.range, with: "Я живу в Казани.") ==
                "Я живу в Казани. Завтра еду в Санкт-Петербург.")
    }

    @Test func anEmojiPrefixDoesNotChangeClosingQuoteUTF16Ranges() throws {
        let prefix = "👨‍👩‍👧‍👦 Earlier sentence. ", first = "« Cafe\u{301}, quelle bonne idée ! »", second = "La réunion commence."
        let value = prefix + first + " " + second, range = (value as NSString).range(of: first)
        let selected = try draft(value, at: NSMaxRange(range) - 1)
        #expect(selected == FieldDraft(text: first, range: range))
        #expect((value as NSString).replacingCharacters(in: selected.range, with: "Bravo !") == prefix + "Bravo ! " + second)
    }
}
