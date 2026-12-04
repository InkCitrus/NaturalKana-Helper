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
    @Test func softBreakBoundaryRecoveryHandlesSkippedFirstAndLastCharactersSafely() {
        // Typora `<span>\n</span>` soft-break off-by-one: single skipped character in the same AX element.
        #expect(NativeParagraphDraft.shouldRecoverLeadingBoundary(
            paragraphText: "iving the control group a placebo can even out the difference.",
            skipped: "G", sameElement: true
        ))
        #expect(NativeParagraphDraft.shouldRecoverLeadingBoundary(
            paragraphText: "日は雨が降る気がする。", skipped: "今", sameElement: true
        ))
        #expect(NativeParagraphDraft.shouldRecoverLeadingBoundary(
            paragraphText: "\u{FFFD}\u{200D}👩‍👧‍👦 Family waits here.", skipped: "\u{FFFD}", sameElement: true
        ))
        // Do not cross into a different element (such as inline rendered math) or expand past a newline/multi-char run.
        #expect(!NativeParagraphDraft.shouldRecoverLeadingBoundary(paragraphText: " is positive.", skipped: "x", sameElement: false))
        #expect(!NativeParagraphDraft.shouldRecoverLeadingBoundary(paragraphText: " After math.", skipped: "[MATH]", sameElement: true))
        #expect(!NativeParagraphDraft.shouldRecoverLeadingBoundary(paragraphText: "\nGiving...", skipped: "G", sameElement: true))
        #expect(!NativeParagraphDraft.shouldRecoverLeadingBoundary(paragraphText: "Giving...", skipped: "\n", sameElement: true))

        // Trailing single character before a soft break (`.\n`, `す\n`), without crossing into inline math (`""`) or normal paragraph end (`"\n"`).
        #expect(NativeParagraphDraft.shouldRecoverTrailingBoundary(
            paragraphText: "First line ends with period", trailingLineText: ".\n", nextStepText: ".", sameElement: true
        ))
        #expect(NativeParagraphDraft.shouldRecoverTrailingBoundary(
            paragraphText: "最初の行は日本語で", trailingLineText: "す\n", nextStepText: "す", sameElement: true
        ))
        #expect(!NativeParagraphDraft.shouldRecoverTrailingBoundary(
            paragraphText: "Before inline math ", trailingLineText: "", nextStepText: "x", sameElement: true
        ))
        #expect(!NativeParagraphDraft.shouldRecoverTrailingBoundary(
            paragraphText: "Normal paragraph end.", trailingLineText: "\n", nextStepText: "\n", sameElement: false
        ))
    }
}
