import Foundation
import Testing
@testable import NaturalSuggestCore

struct FieldDraftTests {
    private func draft(_ value: String, _ location: Int, _ length: Int = 0) -> Result<FieldDraft, FieldDraft.Problem> {
        FieldDraft.make(value: value, selection: NSRange(location: location, length: length))
    }
    @Test func caretChecksItsSentenceWithinTheLine() throws {
        let value = "第一行\n  我明天有工作，所以请等一点我  \n第三行"
        let caret = (value as NSString).range(of: "等一点").location
        let result = try draft(value, caret).get()
        #expect(result.text == "我明天有工作，所以请等一点我")
        #expect((value as NSString).substring(with: result.range) == result.text)
    }
    @Test func caretAtEndOfFieldAndEmojiStayInTheLine() throws {
        let value = "今日は👨‍👩‍👧‍👦と遊んだ"
        #expect(try draft(value, value.utf16.count).get().text == value)
        #expect(try draft(value, 4).get().range == NSRange(location: 0, length: value.utf16.count))
    }
    @Test func englishSentenceAtBeginningMiddleAndEnd() throws {
        let value = "  First sentence.  I has a question.  Last sentence.  "
        let middle = (value as NSString).range(of: "I has a question.")
        #expect(try draft(value, 0).get().text == "First sentence.")
        #expect(try draft(value, middle.location).get().range == middle)
        #expect(try draft(value, middle.location + 5).get().range == middle)
        #expect(try draft(value, NSMaxRange(middle)).get().range == middle)
        #expect(try draft(value, value.utf16.count).get().text == "Last sentence.")
    }
    @Test func japaneseSentencesNeedNoSpacesAndMayBeUnfinished() throws {
        let value = "最初の文です。今日は👨‍👩‍👧‍👦と遊んだ！次は途中"
        let middle = (value as NSString).range(of: "今日は👨‍👩‍👧‍👦と遊んだ！")
        #expect(try draft(value, 0).get().text == "最初の文です。")
        #expect(try draft(value, middle.location).get().range == middle)
        // An Accessibility caret inside an emoji still produces an intact sentence range.
        #expect(try draft(value, middle.location + 4).get().range == middle)
        #expect(try draft(value, value.utf16.count).get().text == "次は途中")
    }
    @Test func sentenceKeepsPunctuationAndClosingQuotes() throws {
        let english = "He said “Hello!”  Then he left."
        let quote = (english as NSString).range(of: "He said “Hello!”")
        #expect(try draft(english, NSMaxRange(quote)).get().range == quote)
        let japanese = "「今日は休みです。」次の文です。"
        #expect(try draft(japanese, 3).get().text == "「今日は休みです。」")
        #expect(try draft(japanese, japanese.utf16.count).get().text == "次の文です。")
    }
    @Test func englishAbbreviationsAndDecimalsStayInTheirSentence() throws {
        let value = "I met Dr. Smith at 3.14 p.m. today. He has a question."
        let first = (value as NSString).range(of: "I met Dr. Smith at 3.14 p.m. today.")
        #expect(try draft(value, 12).get().range == first)
        #expect(try draft(value, 23).get().range == first)
        #expect(try draft(value, value.utf16.count).get().text == "He has a question.")
    }
    @Test func aLongParagraphCanEndWithAShortSentence() throws {
        let first = String(repeating: "long ", count: 50) + "sentence."
        let value = first + " This is fine.   "
        #expect(try draft(value, value.utf16.count).get().text == "This is fine.")
        #expect(draft(value, 10) == .failure(.tooLong))
    }
    @Test func replacementPreservesAllOtherTextAndWhitespace() throws {
        let value = "Earlier line.\r\n  First sentence.  I has a question.  最後の文です。  \r\nNext line."
        let caret = (value as NSString).range(of: "has").location
        let result = try draft(value, caret).get()
        #expect(result.text == "I has a question.")
        #expect((value as NSString).substring(with: result.range) == result.text)
        #expect((value as NSString).replacingCharacters(in: result.range, with: "I have a question.") ==
                "Earlier line.\r\n  First sentence.  I have a question.  最後の文です。  \r\nNext line.")
    }
    @Test func selectionIsCheckedAsIs() throws {
        let value = "前半。我明天有工作。后半"
        let range = (value as NSString).range(of: "我明天有工作。")
        #expect(try draft(value, range.location, range.length).get() == FieldDraft(text: "我明天有工作。", range: range))
        let several = "  First sentence. Second sentence.  "
        let selected = try draft(several, 0, several.utf16.count).get()
        #expect(selected.text == "First sentence. Second sentence.")
        #expect(selected.range == NSRange(location: 2, length: several.utf16.count - 4))
    }
    @Test func problemsAreReported() {
        #expect(draft("一行\n两行", 0, 5) == .failure(.multiline))
        #expect(draft("abc\n   \nxyz", 5) == .failure(.empty))
        #expect(draft("", 0) == .failure(.empty))
        #expect(draft("短い", 10) == .failure(.empty))
        #expect(draft(String(repeating: "あ", count: 201), 0) == .failure(.tooLong))
        #expect((try? draft(String(repeating: "あ", count: 200), 0).get())?.text.count == 200)
    }
    @Test func emptyLinesAndNewlinesAreNeverCrossed() throws {
        let value = "First. Second.\r\n   \r\nThird. Fourth."
        #expect(draft(value, 17) == .failure(.empty))
        #expect(try draft(value, value.utf16.count).get().text == "Fourth.")
        #expect(draft(value, 0, value.utf16.count) == .failure(.multiline))
    }
    @Test func invalidRangesAreRejectedWithoutOverflow() {
        #expect(draft("text", -1) == .failure(.empty))
        #expect(draft("text", 1, -1) == .failure(.empty))
        #expect(draft("text", NSNotFound) == .failure(.empty))
        #expect(draft("text", 1, Int.max) == .failure(.empty))
        #expect(draft("text", 5, 0) == .failure(.empty))
    }
    @Test func explicitSelectionCannotSplitASurrogatePair() throws {
        let value = "a😀b"
        #expect(draft(value, 1, 1) == .failure(.empty))
        #expect(draft(value, 2, 1) == .failure(.empty))
        let result = try draft(value, 1, 2).get()
        #expect(result == FieldDraft(text: "😀", range: NSRange(location: 1, length: 2)))
        #expect((value as NSString).replacingCharacters(in: result.range, with: "new") == "anewb")
    }
    @Test func explicitSelectionPreservesJoinedEmojiAndCombiningSequences() throws {
        let family = "👨‍👩‍👧‍👦", value = "前" + family + "後"
        let familyRange = (value as NSString).range(of: family)
        #expect(draft(value, familyRange.location, 2) == .failure(.empty))
        #expect(draft(value, familyRange.location + 3, 2) == .failure(.empty))
        let selectedFamily = try draft(value, familyRange.location, familyRange.length).get()
        #expect(selectedFamily.text == family)
        #expect((value as NSString).replacingCharacters(in: selectedFamily.range, with: "友達") == "前友達後")

        let accent = "  cafe\u{301}. Next sentence.  "
        let accentRange = (accent as NSString).range(of: "e\u{301}")
        #expect(draft(accent, accentRange.location, 1) == .failure(.empty))
        #expect(draft(accent, accentRange.location + 1, 1) == .failure(.empty))
        let selectedAccent = try draft(accent, accentRange.location, accentRange.length).get()
        #expect(selectedAccent.text == "e\u{301}")
        #expect((accent as NSString).replacingCharacters(in: selectedAccent.range, with: "é") == "  café. Next sentence.  ")
    }
}

#if os(macOS)
@testable import NaturalSuggestUI

@MainActor struct SettingsMigrationTests {
    @Test func legacySettingsMoveToTheSharedGroupOnce() throws {
        let legacyName = "NaturalKana.tests.legacy." + UUID().uuidString, groupName = "NaturalKana.tests.group." + UUID().uuidString
        let legacy = try #require(UserDefaults(suiteName: legacyName)), group = try #require(UserDefaults(suiteName: groupName))
        defer { legacy.removePersistentDomain(forName: legacyName); group.removePersistentDomain(forName: groupName) }
        legacy.set(Data("old".utf8), forKey: "nk.settings"); legacy.set(Data("words".utf8), forKey: "nk.personalLexicon"); legacy.set(7, forKey: "nk.budget.used")
        SuggestionModel.migrateLegacyDefaults(from: legacy, to: group)
        #expect(group.data(forKey: "nk.settings") == Data("old".utf8))
        #expect(group.data(forKey: "nk.personalLexicon") == Data("words".utf8))
        #expect(group.integer(forKey: "nk.budget.used") == 7)
        // Settings already in the group (for example saved by the helper) are never overwritten.
        legacy.set(Data("older".utf8), forKey: "nk.settings")
        SuggestionModel.migrateLegacyDefaults(from: legacy, to: group)
        #expect(group.data(forKey: "nk.settings") == Data("old".utf8))
    }
}
#endif
