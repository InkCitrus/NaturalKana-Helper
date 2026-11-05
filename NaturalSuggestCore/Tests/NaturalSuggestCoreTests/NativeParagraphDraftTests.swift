import Foundation
import Testing
@testable import NaturalSuggestCore

struct NativeParagraphDraftTests {
    @Test func caretInParagraphAfterRenderedMath() throws {
        let text = "Distinguishing an outlier (unusual data): requires background information"
        let plan = try #require(NativeParagraphDraft.make(paragraph: "\n\n" + text + "\n", prefix: "\n\n" + text))
        #expect(plan.draft.text == text)
        #expect(plan.draft.range == NSRange(location: 2, length: text.utf16.count))
    }
    @Test(arguments: ["The first sentence stays unchanged. I very like this idea.", "最初の文はそのままです。この映画はとても恐怖"])
    func onlyLastSentence(_ paragraph: String) throws {
        let plan = try #require(NativeParagraphDraft.make(paragraph: paragraph + "\n", prefix: paragraph))
        let expected = paragraph.contains("I very") ? "I very like this idea." : "この映画はとても恐怖"
        #expect(plan.draft.text == expected)
        #expect((paragraph as NSString).substring(with: plan.draft.range) == expected)
    }
    @Test func explicitParagraphNewlineIsNotMultipleLines() throws {
        let text = "  A selected paragraph.\r\n"
        let draft = try FieldDraft.make(value: text, selection: NSRange(location: 0, length: text.utf16.count)).get()
        #expect(draft.text == "A selected paragraph.")
        #expect(FieldDraft.make(value: "One.\nTwo.", selection: NSRange(location: 0, length: 9)) == .failure(.multiline))
    }
    @Test func parentheticalPostscriptStaysWithSentence() throws {
        for note in ["Simpson's Paradox: Don't forget the confounding variable.(Non-randomness)", "Keep this note. (Non-randomness)", "Keep this note.（補足）", "Keep this note.[a nested (note)]"] {
            for caret in [2, note.utf16.count - 2, note.utf16.count] {
                #expect(try FieldDraft.make(value: note, selection: NSRange(location: caret, length: 0)).get().text == note)
            }
            let value = note + " Next sentence."
            #expect(try FieldDraft.make(value: value, selection: NSRange(location: note.utf16.count, length: 0)).get().text == note)
            #expect(try FieldDraft.make(value: value, selection: NSRange(location: value.utf16.count, length: 0)).get().text == "Next sentence.")
        }
    }
    @Test func mismatchingCopiesAndTableRowsAreRejected() {
        #expect(NativeParagraphDraft.make(paragraph: "Actual paragraph.", prefix: "A different paragraph") == nil)
        #expect(NativeParagraphDraft.make(paragraph: "First cell\nSecond cell", prefix: "First cell\nSecond cell") == nil)
        #expect(NativeParagraphDraft.make(paragraph: "a", prefix: "aa") == nil)
    }
    @Test(arguments: [
        "Data points outside the interval will be marked as outliers",
        "Distinguishing an outlier (unusual data): requires background information",
        "Simpson’s Paradox: Don’t forget the confounding varible.(Non-randomness)"
    ])
    func userReportedEnglishNotesPassLanguageGate(_ text: String) {
        #expect(SuggestionLanguage.detect(text, primary: .japanese, among: SuggestionLanguage.allCases) == .english)
    }
    @Test func graphemeOffsetsRemainExact() throws {
        #expect(NativeParagraphDraft.make(paragraph: "cafe\u{301}.", prefix: "café") == nil)
        let first = "A family 👨‍👩‍👧‍👦 waits. ", last = "A cafe\u{301} is good."
        let plan = try #require(NativeParagraphDraft.make(paragraph: first + last, prefix: first + last))
        #expect(plan.draft.range.location == first.utf16.count)
        #expect(plan.draft.range.length == last.utf16.count)
        #expect(plan.draft.text == last)
    }
}
