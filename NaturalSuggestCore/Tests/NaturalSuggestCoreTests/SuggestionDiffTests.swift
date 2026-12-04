import Foundation
import Testing
@testable import NaturalSuggestCore

struct SuggestionDiffTests {
    private func checkWord(_ word: String, changed: Bool, spans: [SuggestionSpan]) {
        #expect(spans.contains { $0.changed == changed && $0.text.range(of: word, options: .literal) != nil })
    }

    @Test func screenshotCandidatesHighlightChangedWordsWhole() {
        let original = "I very like this idea."
        let examples: [(String, [String], [String])] = [
            ("I really like this idea.", ["really"], ["I", "like", "this", "idea"]),
            ("I like this idea a lot.", ["a", "lot"], ["I", "like", "this", "idea"]),
            ("I'm really into this idea.", ["I'm", "really", "into"], ["this", "idea"]),
            ("I like this idea very much.", ["very", "much"], ["I", "like", "this", "idea"]),
            ("I think this idea is great.", ["think", "is", "great"], ["I", "this", "idea"])
        ]
        for (candidate, changed, unchanged) in examples {
            let spans = SuggestionDiff.spans(original: original, candidate: candidate)
            #expect(spans.map(\.text).joined().utf8.elementsEqual(candidate.utf8))
            for word in changed { checkWord(word, changed: true, spans: spans) }
            for word in unchanged { checkWord(word, changed: false, spans: spans) }
        }
    }

    @Test func caseContractionsAndInflectionsChangeAsWholeWords() {
        for (original, candidate, word) in [
            ("I like it.", "I liked it.", "liked"),
            ("hello world", "Hello world", "Hello"),
            ("I am happy.", "I'm happy.", "I'm"),
            ("It is fine.", "It's fine.", "It's"),
            ("It’s fine.", "It's fine.", "It's"),
            ("I don't know.", "I don’t know.", "don’t"),
            ("We can work.", "We can't work.", "can't")
        ] {
            let spans = SuggestionDiff.spans(original: original, candidate: candidate)
            #expect(spans.map(\.text).joined().utf8.elementsEqual(candidate.utf8))
            checkWord(word, changed: true, spans: spans)
        }
    }

    @Test func repeatedWordsAreComparedAsWords() {
        let spans = SuggestionDiff.spans(original: "I like like this idea.", candidate: "I like love this idea.")
        checkWord("love", changed: true, spans: spans)
        checkWord("I like ", changed: false, spans: spans)
        checkWord("this idea.", changed: false, spans: spans)
        let reordered = SuggestionDiff.spans(original: "very really very", candidate: "really very really")
        #expect(reordered.map(\.text).joined() == "really very really")
        #expect(reordered.contains { $0.changed && $0.text.contains("really") })
        #expect(reordered.contains { !$0.changed && $0.text.contains("very") })
    }

    @Test func japaneseKeepsFineGrainedChangesAlongsideWholeLatinWords() {
        let spans = SuggestionDiff.spans(original: "昨日、映画を見る", candidate: "昨日、映画を見た")
        #expect(spans == [SuggestionSpan(text: "昨日、映画を見", changed: false), SuggestionSpan(text: "た", changed: true)])
        let mixed = SuggestionDiff.spans(original: "これはvery便利です。", candidate: "これはreally便利でした。")
        checkWord("really", changed: true, spans: mixed)
        checkWord("これは", changed: false, spans: mixed)
        checkWord("便利で", changed: false, spans: mixed)
        #expect(mixed.map(\.text).joined() == "これはreally便利でした。")
    }

    @Test func unicodeAndWhitespaceStayIntact() {
        for (original, candidate, changedWord) in [
            ("I like cafe\u{301}.", "I love cafe\u{301}.", "love"),
            ("The cafe\u{301} is good.", "The cafés are good.", "cafés"),
            ("This is very 👨‍👩‍👧‍👦 friendly.", "This is really 👨‍👩‍👧‍👦 friendly.", "really"),
            ("very\tgood!", "really\tgood!", "really"),
            ("ＶＥＲＹ good.", "ＲＥＡＬＬＹ good.", "ＲＥＡＬＬＹ")
        ] {
            let spans = SuggestionDiff.spans(original: original, candidate: candidate)
            #expect(spans.map(\.text).joined().utf8.elementsEqual(candidate.utf8))
            checkWord(changedWord, changed: true, spans: spans)
            let boundaries = Set(candidate.indices)
            var offset = candidate.startIndex
            for span in spans {
                #expect(offset == candidate.endIndex || boundaries.contains(offset))
                offset = candidate.index(offset, offsetBy: span.text.count)
            }
            #expect(offset == candidate.endIndex)
        }
    }

    @Test func deletionsStillMarkASurvivingBoundaryAndLimitsStillApply() {
        for (original, candidate) in [("I very like it.", "I like it."), ("ご飯をを食べる", "ご飯を食べる"), ("Hello world", "Hello")] {
            let spans = SuggestionDiff.spans(original: original, candidate: candidate)
            #expect(spans.map(\.text).joined() == candidate)
            #expect(spans.contains { $0.changed })
        }
        let deletion = SuggestionDiff.spans(original: "I very like it.", candidate: "I like it.")
        checkWord("like", changed: true, spans: deletion)
        for (original, candidate) in [("", "hello"), (String(repeating: "a", count: 201), "hello"), ("hello", String(repeating: "a", count: 601))] {
            #expect(SuggestionDiff.spans(original: original, candidate: candidate) == [SuggestionSpan(text: candidate, changed: false)])
        }
        #expect(SuggestionDiff.spans(original: "same", candidate: "same") == [SuggestionSpan(text: "same", changed: false)])
        #expect(SuggestionDiff.spans(original: "hello", candidate: "").isEmpty)
    }

    @Test func semanticFallbackKeepsJapaneseInflectionsAndEnglishWordMatchesWhole() {
        let jp = SuggestionDiff.semanticSpans(original: "今日は雨が降るがする", candidate: "今日は雨が降りそうな気がする", language: .japanese)
        #expect(jp == [
            SuggestionSpan(text: "今日は雨が", changed: false),
            SuggestionSpan(text: "降りそうな気", changed: true),
            SuggestionSpan(text: "がする", changed: false)
        ])

        for word in ["怖い", "恐ろしい"] {
            let spans = SuggestionDiff.semanticSpans(original: "この映画はとても恐怖", candidate: "この映画はとても" + word, language: .japanese)
            #expect(spans == [SuggestionSpan(text: "この映画はとても", changed: false), SuggestionSpan(text: word, changed: true)])
        }

        let en = SuggestionDiff.semanticSpans(
            original: "The reliability is high, while there is a bias towards positivity.",
            candidate: "The reliability is high, while there is a positive bias.",
            language: .english
        )
        #expect(en.map(\.text).joined() == "The reliability is high, while there is a positive bias.")
        #expect(en.filter(\.changed).map(\.text) == ["positive"])
        #expect(en.contains { !$0.changed && $0.text.contains("bias") })
    }
}

struct PunctuationIsNotCheckedTests {
    private func report(_ json: String, draft: String) throws -> ResponseValidator.Report {
        var settings = SuggestionSettings(); settings.enabled = true; settings.consent = true
        return try ResponseValidator().inspect(Data(json.utf8), draft: draft, settings: settings)
    }
    @Test func punctuationIsNeverHighlighted() {
        let spans = SuggestionDiff.spans(original: "財布にはたった1000円しかありません", candidate: "財布にはたった1000円しか残っていません。")
        #expect(spans.filter(\.changed).map(\.text).joined() == "残ってい")
        #expect(!SuggestionDiff.spans(original: "今何してる", candidate: "今、何してる？").contains { $0.changed })
        // A deleted word is still marked on a surviving word, never on a mark.
        #expect(SuggestionDiff.spans(original: "財布にはたった1000円しかありません", candidate: "財布には1000円しかありません。").filter(\.changed).allSatisfy { !$0.text.contains("。") })
    }
    @Test func candidatesKeepTheDraftsMissingFinalMark() throws {
        let json = #"{"assessment":"natural","suggestions":[{"text":"財布にはたった1000円しか残っていません。","register":"polite"}]}"#
        #expect(try report(json, draft: "財布にはたった1000円しかありません").suggestions.map(\.text) == ["財布にはたった1000円しか残っていません"])
        #expect(try report(json, draft: "財布にはたった1000円しかありません。").suggestions.map(\.text) == ["財布にはたった1000円しか残っていません。"])
    }
    @Test func punctuationOnlyRewritesMeanNoChange() throws {
        let marks = try report(#"{"assessment":"rewrite","suggestions":[{"text":"今、何してる？","register":"casual"},{"text":"今何してる。","register":"casual"}]}"#, draft: "今何してる")
        #expect(marks.suggestions.isEmpty && marks.assessment == .natural && marks.diagnostics == .natural)
        // Repeating the draft is not evidence that it is correct.
        let echo = try report(#"{"assessment":"rewrite","suggestions":[{"text":"私の名前わなんですか","register":"polite"}]}"#, draft: "私の名前わなんですか")
        #expect(echo.diagnostics == .rejectedSuggestions(1))
    }
}
