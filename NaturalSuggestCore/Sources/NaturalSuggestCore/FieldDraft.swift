import Foundation
import NaturalLanguage

/// The sentence to check in another app's text field (Mac helper), and the UTF-16 range it occupies there.
public struct FieldDraft: Equatable, Sendable {
    public enum Problem: Error, Equatable, Sendable { case empty, multiline, tooLong }
    public let text: String
    /// UTF-16 range in the field's value, as Accessibility reports and replaces text.
    public let range: NSRange

    public init(text: String, range: NSRange) { self.text = text; self.range = range }

    /// A non-empty selection is checked as is (one line only); otherwise the sentence around the caret.
    /// Surrounding spaces stay out of the range so a replacement keeps the indentation.
    public static func make(value: String, selection: NSRange) -> Result<FieldDraft, Problem> {
        let source = value as NSString
        guard selection.location != NSNotFound, selection.location >= 0, selection.length >= 0,
              selection.location <= source.length, selection.length <= source.length - selection.location else { return .failure(.empty) }
        if selection.length > 0 {
            // Accessibility uses UTF-16 offsets. Never replace half an emoji, a combining
            // sequence, or part of a joined emoji even if the reported range is in bounds.
            func isCharacterBoundary(_ offset: Int) -> Bool {
                offset == source.length || source.rangeOfComposedCharacterSequence(at: offset).location == offset
            }
            guard isCharacterBoundary(selection.location), isCharacterBoundary(NSMaxRange(selection)) else { return .failure(.empty) }
        }
        var range = selection
        if selection.length == 0 {
            // Surrogate halves (emoji) are never line breaks.
            func isNewline(_ index: Int) -> Bool { Unicode.Scalar(source.character(at: index)).map(CharacterSet.newlines.contains) ?? false }
            var start = selection.location, end = selection.location
            while start > 0, !isNewline(start - 1) { start -= 1 }
            while end < source.length, !isNewline(end) { end += 1 }
            let line = source.substring(with: NSRange(location: start, length: end - start))
            let tokenizer = NLTokenizer(unit: .sentence)
            tokenizer.string = line
            // The system's Russian abbreviation rules handle e.g. “ул.” only with a language hint.
            // Leave other languages on the existing automatic path (a Russian hint splits English “Dr.”).
            if NLLanguageRecognizer.dominantLanguage(for: line) == .russian { tokenizer.setLanguage(.russian) }
            var sentences: [NSRange] = []
            tokenizer.enumerateTokens(in: line.startIndex..<line.endIndex) { token, _ in
                sentences.append(NSRange(token, in: line)); return true
            }
            sentences = attachingClosingDelimiters(in: line, to: sentences)
            let caret = selection.location - start
            var sentence: NSRange?
            for tokenRange in sentences {
                sentence = tokenRange
                // Tokens include trailing spaces. At the next sentence's first character,
                // use that sentence; at the end of the line, keep the last sentence.
                if caret < NSMaxRange(tokenRange) { break }
            }
            guard let sentence else { return .failure(.empty) }
            range = NSRange(location: start + sentence.location, length: sentence.length)
        }
        let raw = source.substring(with: range)
        guard !raw.contains(where: \.isNewline) else { return .failure(.multiline) }
        let leading = raw.prefix(while: \.isWhitespace).utf16.count
        let trailing = raw.reversed().prefix(while: \.isWhitespace).reduce(0) { $0 + $1.utf16.count }
        guard leading + trailing < range.length else { return .failure(.empty) }
        let trimmed = NSRange(location: range.location + leading, length: range.length - leading - trailing)
        let text = source.substring(with: trimmed)
        // DraftSnapshot keeps the last 200 characters; replacing a longer sentence would drop its beginning.
        guard text.count <= 200 else { return .failure(.tooLong) }
        return .success(FieldDraft(text: text, range: trimmed))
    }

    /// Sentence tokenization can put a spaced closing guillemet at the start of the next sentence.
    /// Move it only when a matching opener is still unmatched on this same line.
    private static func attachingClosingDelimiters(in line: String, to tokens: [NSRange]) -> [NSRange] {
        let source = line as NSString
        let pairs: [UInt16: UInt16] = [
            0x00BB: 0x00AB, 0x203A: 0x2039, 0x201D: 0x201C, 0x2019: 0x2018,
            0x300D: 0x300C, 0x300F: 0x300E, 0x3009: 0x3008, 0x300B: 0x300A,
            0x3011: 0x3010, 0x3015: 0x3014, 0x0029: 0x0028, 0x005D: 0x005B,
            0x007D: 0x007B, 0xFF09: 0xFF08, 0xFF3D: 0xFF3B, 0xFF5D: 0xFF5B
        ]
        let openers = Set(pairs.values)
        var unmatched: [UInt16] = []
        var result = tokens, scanned = 0, index = 0
        func isSpace(_ offset: Int) -> Bool {
            Unicode.Scalar(source.character(at: offset)).map(CharacterSet.whitespaces.contains) ?? false
        }
        func isWordApostrophe(_ offset: Int) -> Bool {
            guard source.character(at: offset) == 0x2019, offset > 0, offset + 1 < source.length else { return false }
            func isWordPart(_ index: Int) -> Bool {
                Unicode.Scalar(source.character(at: index)).map {
                    CharacterSet.letters.contains($0) || CharacterSet.nonBaseCharacters.contains($0)
                } ?? false
            }
            return isWordPart(offset - 1) && isWordPart(offset + 1)
        }
        while index + 1 < result.count {
            let end = NSMaxRange(result[index])
            while scanned < end {
                let character = source.character(at: scanned)
                if openers.contains(character) { unmatched.append(character) }
                else if let opener = pairs[character], unmatched.last == opener, !isWordApostrophe(scanned) { unmatched.removeLast() }
                scanned += 1
            }
            let next = result[index + 1], nextEnd = NSMaxRange(next)
            var cursor = next.location
            while cursor < nextEnd, isSpace(cursor) { cursor += 1 }
            var foundCloser = false
            while cursor < nextEnd, let opener = pairs[source.character(at: cursor)], unmatched.last == opener, !isWordApostrophe(cursor) {
                unmatched.removeLast(); foundCloser = true; cursor += 1
                // Includes French NBSP and narrow NBSP, but never consumes a line break.
                while cursor < nextEnd, isSpace(cursor) { cursor += 1 }
            }
            if foundCloser {
                result[index].length = cursor - result[index].location
                result[index + 1] = NSRange(location: cursor, length: nextEnd - cursor)
                scanned = cursor
                if cursor == nextEnd { result.remove(at: index + 1); continue }
            }
            index += 1
        }
        return result
    }
}
