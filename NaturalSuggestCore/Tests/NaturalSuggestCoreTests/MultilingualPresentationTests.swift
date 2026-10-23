import Foundation
import Testing
@testable import NaturalSuggestCore

struct MultilingualPresentationTests {
    private func checkIntegrity(_ spans: [SuggestionSpan], candidate: String) {
        #expect(spans.map(\.text).joined().utf8.elementsEqual(candidate.utf8))
        let boundaries = Set(candidate.indices.map { $0.utf16Offset(in: candidate) }).union([candidate.utf16.count])
        var offset = 0
        for span in spans {
            #expect(boundaries.contains(offset))
            offset += span.text.utf16.count
            #expect(boundaries.contains(offset))
        }
        #expect(offset == candidate.utf16.count)
    }

    private func checkWord(_ word: String, changed: Bool, spans: [SuggestionSpan], candidate: String) {
        let target = (candidate as NSString).range(of: word)
        #expect(target.location != NSNotFound)
        var offset = 0
        let flags = spans.compactMap { span -> Bool? in
            let range = NSRange(location: offset, length: span.text.utf16.count)
            offset += range.length
            return NSIntersectionRange(range, target).length > 0 ? span.changed : nil
        }
        #expect(Set(flags) == Set([changed]))
    }

    @Test func presentationFixturesCoverEveryCurrentlySupportedLanguage() {
        let expected = Set(["english", "french", "russian", "korean", "chinese", "japanese"])
        #expect(expected.isSubset(of: Set(SuggestionLanguage.allCases.map(\.rawValue))))
    }

    @Test func englishAndFrenchChangesKeepWholeWordsAndContractions() {
        let fixtures: [(String, String, [String], [String])] = [
            ("I very like this idea.", "I really like this idea.", ["really"], ["I", "like", "this", "idea"]),
            ("Je voudrais un cafe.", "Je voudrais un café.", ["café"], ["Je", "voudrais", "un"]),
            ("Je aime cette idée.", "J’aime cette idée.", ["J’aime"], ["cette", "idée"]),
            ("Cette idée est intéressant.", "Cette idée est intéressante.", ["intéressante"], ["Cette", "idée", "est"]),
            ("J'aime le cafe\u{301}.", "J’aime le café.", ["J’aime"], ["le", "café"])
        ]
        for (original, candidate, changed, unchanged) in fixtures {
            let spans = SuggestionDiff.spans(original: original, candidate: candidate)
            checkIntegrity(spans, candidate: candidate)
            for word in changed { checkWord(word, changed: true, spans: spans, candidate: candidate) }
            for word in unchanged { checkWord(word, changed: false, spans: spans, candidate: candidate) }
        }
    }

    @Test func russianCorrectionsHighlightWholeWords() {
        let fixtures: [(String, String, String, String)] = [
            ("Я завтра работать.", "Я завтра работаю.", "работаю", "Я завтра"),
            ("Все хорошо.", "Всё хорошо.", "Всё", "хорошо"),
            ("Я люблю эта идея.", "Я люблю эту идею.", "эту", "Я люблю"),
            ("Сегодня у меня meeting.", "Сегодня у меня встреча.", "встреча", "Сегодня у меня")
        ]
        for (original, candidate, changed, unchanged) in fixtures {
            let spans = SuggestionDiff.spans(original: original, candidate: candidate)
            checkIntegrity(spans, candidate: candidate)
            checkWord(changed, changed: true, spans: spans, candidate: candidate)
            checkWord(unchanged, changed: false, spans: spans, candidate: candidate)
        }
    }

    @Test func eastAsianCorrectionsKeepUsefulLocalChanges() {
        let fixtures: [(String, String, String, String)] = [
            ("어제 영화를 봐요.", "어제 영화를 봤어요.", "봤어요", "어제 영화를"),
            ("昨天我去公园。", "昨天我去了公园。", "了", "昨天我去"),
            ("昨日、映画を見る。", "昨日、映画を見た。", "た", "昨日、映画を見"),
            ("今日はmeetingです。", "今日はmeetingsです。", "meetings", "今日は"),
            ("今天和👨‍👩‍👧‍👦去公园。", "今天和👨‍👩‍👧‍👦一起去公园。", "一起", "👨‍👩‍👧‍👦")
        ]
        for (original, candidate, changed, unchanged) in fixtures {
            let spans = SuggestionDiff.spans(original: original, candidate: candidate)
            checkIntegrity(spans, candidate: candidate)
            checkWord(changed, changed: true, spans: spans, candidate: candidate)
            checkWord(unchanged, changed: false, spans: spans, candidate: candidate)
        }
    }

    @Test func adjacentLatinCyrillicAndHangulWordsRemainSeparate() {
        let original = "今日はmeetingвстреча갑니다。"
        for (candidate, changed, unchanged) in [
            ("今日はmeetingsвстреча갑니다。", "meetings", ["今日は", "встреча", "갑니다"]),
            ("今日はmeetingвстречи갑니다。", "встречи", ["今日は", "meeting", "갑니다"]),
            ("今日はmeetingвстреча갔습니다。", "갔습니다", ["今日は", "meeting", "встреча"]),
            ("今日はmeeting'встречи갑니다。", "встречи", ["今日は", "meeting", "갑니다"])
        ] {
            let spans = SuggestionDiff.spans(original: original, candidate: candidate)
            checkIntegrity(spans, candidate: candidate)
            checkWord(changed, changed: true, spans: spans, candidate: candidate)
            for word in unchanged { checkWord(word, changed: false, spans: spans, candidate: candidate) }
        }
        let candidate = "I'обожаю한국어"
        let spans = SuggestionDiff.spans(original: "I'люблю한국어", candidate: candidate)
        checkIntegrity(spans, candidate: candidate)
        checkWord("обожаю", changed: true, spans: spans, candidate: candidate)
        checkWord("I", changed: false, spans: spans, candidate: candidate)
        checkWord("한국어", changed: false, spans: spans, candidate: candidate)
    }

    @Test func russianAccentsAndDecomposedHangulStayWhole() {
        for (original, candidate, word) in [
            ("Все хорошо.", "Все\u{308} хорошо.", "Все\u{308}"),
            ("Д'Артаньян пришел.", "Д’Артаньян пришёл.", "Д’Артаньян"),
            ("Д'Артаньян пришел.", "Д’Артаньян пришёл.", "пришёл"),
            ("저는 학교에 갑니다.", "저는 학교에 \u{1100}\u{1161}\u{11bb}습니다.", "\u{1100}\u{1161}\u{11bb}습니다")
        ] {
            let spans = SuggestionDiff.spans(original: original, candidate: candidate)
            checkIntegrity(spans, candidate: candidate)
            checkWord(word, changed: true, spans: spans, candidate: candidate)
        }
        let canonical = "Все\u{308} хорошо."
        let spans = SuggestionDiff.spans(original: "Всё хорошо.", candidate: canonical)
        checkIntegrity(spans, candidate: canonical)
        #expect(!spans.contains { $0.changed })
    }

    @Test func allSixLanguagesChooseTheSentenceAtTheCaret() throws {
        let fixtures = [
            ("I met Dr. Smith today.", "Tomorrow I will call him."),
            ("J’ai rencontré M. Dupont hier.", "Demain, nous irons au café."),
            ("Сегодня хорошая погода.", "Завтра мы пойдём в парк."),
            ("오늘은 날씨가 좋아요.", "내일 같이 산책해요!"),
            ("今天我去公园。", "明天我们一起喝咖啡！"),
            ("「今日は休みです。」", "明日は仕事です。")
        ]
        for (first, second) in fixtures {
            // Whitespace surrounds the field but remains outside the replacement range.
            let separator = first.hasSuffix("。") || first.hasSuffix("」") ? "" : " "
            let value = "  " + first + separator + second + "  "
            let source = value as NSString
            for sentence in [first, second] {
                let expected = source.range(of: sentence)
                for caret in [expected.location, expected.location + expected.length / 2] {
                    let result = try FieldDraft.make(value: value, selection: NSRange(location: caret, length: 0)).get()
                    #expect(result == FieldDraft(text: sentence, range: expected))
                    #expect(source.substring(with: result.range) == sentence)
                    #expect(source.replacingCharacters(in: result.range, with: "REPLACED") ==
                            value.replacingOccurrences(of: sentence, with: "REPLACED"))
                }
            }
            #expect(try FieldDraft.make(value: value, selection: NSRange(location: source.length, length: 0)).get().text == second)
        }
    }

    @Test func frenchSpacedClosingQuotesBelongToTheFirstSentence() throws {
        for space in [" ", "\u{00a0}", "\u{202f}"] {
            let first = "«" + space + "C’est une bonne idée" + space + "!" + space + "»"
            let second = "La réunion commence à 15 h 30."
            let value = first + " " + second
            for caret in [0, first.utf16.count / 2, first.utf16.count - 1] {
                let result = try FieldDraft.make(value: value, selection: NSRange(location: caret, length: 0)).get()
                #expect(result == FieldDraft(text: first, range: NSRange(location: 0, length: first.utf16.count)))
            }
            let next = try FieldDraft.make(value: value, selection: NSRange(location: first.utf16.count + 1, length: 0)).get()
            #expect(next.text == second)
        }
    }

    @Test func russianStreetAbbreviationsDoNotSplitTheSentence() throws {
        let first = "Я живу на ул. Ленина.", second = "Завтра еду в Санкт-Петербург."
        let value = first + " " + second
        for fragment in ["Я", "ул.", "Ленина"] {
            let caret = (value as NSString).range(of: fragment).location
            let result = try FieldDraft.make(value: value, selection: NSRange(location: caret, length: 0)).get()
            #expect(result == FieldDraft(text: first, range: NSRange(location: 0, length: first.utf16.count)))
        }
        #expect(try FieldDraft.make(value: value, selection: NSRange(location: value.utf16.count, length: 0)).get().text == second)
    }

    @Test func anAmbiguousRussianAbbreviationCanBeSelectedExplicitly() throws {
        // An explicit selection determines the intended scope when an abbreviation has
        // more than one meaning and the system tokenizer may infer another sentence end.
        let first = "Я живу в г. Москве.", second = "Завтра еду в Санкт-Петербург."
        let value = first + " " + second
        let range = NSRange(location: 0, length: first.utf16.count)
        #expect(try FieldDraft.make(value: value, selection: range).get() == FieldDraft(text: first, range: range))
    }
}
