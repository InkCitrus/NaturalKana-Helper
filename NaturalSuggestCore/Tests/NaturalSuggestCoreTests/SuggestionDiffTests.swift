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
}
