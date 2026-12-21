import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

public struct SuggestionSpan: Codable, Equatable, Hashable, Sendable {
    public let text: String
    public let changed: Bool
    public init(text: String, changed: Bool) { self.text = text; self.changed = changed }
}
/// Compare spaced-script words and other graphemes locally. No draft storage or additional model request.
public enum SuggestionDiff {
    public static func spans(original: String, candidate: String) -> [SuggestionSpan] {
        if original == candidate { return [SuggestionSpan(text: candidate, changed: false)] }
        let oldCharacters = Array(TextNormalization.nfkc(original)), newCharacters = Array(candidate)
        guard !oldCharacters.isEmpty, oldCharacters.count <= 200, newCharacters.count <= 600 else {
            return [SuggestionSpan(text: candidate, changed: false)]
        }
        let old = tokens(oldCharacters), new = tokens(newCharacters)
        let width = new.count + 1
        var lengths = [Int](repeating: 0, count: (old.count + 1) * width)
        for i in old.indices.reversed() {
            for j in new.indices.reversed() {
                lengths[i * width + j] = old[i] == new[j] ? 1 + lengths[(i + 1) * width + j + 1] :
                    max(lengths[(i + 1) * width + j], lengths[i * width + j + 1])
            }
        }
        var changed = [Bool](repeating: true, count: new.count)
        var i = 0, j = 0
        while i < old.count && j < new.count {
            if old[i] == new[j] { changed[j] = false; i += 1; j += 1 }
            else if lengths[(i + 1) * width + j] >= lengths[i * width + j + 1] { i += 1 }
            else { j += 1 }
        }
        // Punctuation is not checked: added, removed or replaced marks are never colored.
        for index in new.indices where isPunctuation(new[index]) { changed[index] = false }
        // A deletion has no inserted text to color; mark its surviving boundary word.
        let words = new.indices.filter { !isPunctuation(new[$0]) }
        let oldWords = old.filter { !isPunctuation($0) }, newWords = words.map { new[$0] }
        if !changed.contains(true), oldWords != newWords, !words.isEmpty {
            let firstDifference = zip(oldWords, newWords).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? words.count - 1
            changed[words[min(firstDifference, words.count - 1)]] = true
        }
        var result: [SuggestionSpan] = []
        for index in new.indices {
            if let last = result.last, last.changed == changed[index] {
                result[result.count - 1] = SuggestionSpan(text: last.text + new[index], changed: last.changed)
            } else { result.append(SuggestionSpan(text: new[index], changed: changed[index])) }
        }
        return result
    }

    private static func isPunctuation(_ token: String) -> Bool { !token.isEmpty && token.allSatisfy(\.isPunctuation) }

    private enum WordScript: Sendable { case latin, cyrillic, hangul }
    private static let wordGraphemes: [(WordScript, NSRegularExpression)] = [
        (.latin, try! NSRegularExpression(pattern: #"\A\p{Latin}[\p{Latin}\p{M}]*\z"#)),
        (.cyrillic, try! NSRegularExpression(pattern: #"\A\p{Cyrillic}[\p{Cyrillic}\p{M}]*\z"#)),
        (.hangul, try! NSRegularExpression(pattern: #"\A\p{Hangul}[\p{Hangul}\p{M}]*\z"#))
    ]

    /// Keep each Latin, Cyrillic, or Hangul word together before comparison, so shared
    /// letters cannot split a changed word's color. Script changes remain word boundaries;
    /// apostrophes join letters of the same script inside contractions. Other scripts,
    /// punctuation, and digits stay granular. Matching whole graphemes preserves accents,
    /// decomposed Hangul syllables, and emoji in the candidate exactly as supplied.
    private static func tokens(_ characters: [Character]) -> [String] {
        let scripts = characters.map { character -> WordScript? in
            let text = String(character)
            let range = NSRange(location: 0, length: text.utf16.count)
            return wordGraphemes.first { $0.1.firstMatch(in: text, range: range) != nil }?.0
        }
        var result: [String] = []
        var index = 0
        while index < characters.count {
            let start = index
            index += 1
            if let script = scripts[start] {
                while index < characters.count {
                    if scripts[index] == script {
                        index += 1
                    } else if (characters[index] == "'" || characters[index] == "’"),
                              index + 1 < characters.count, scripts[index + 1] == script {
                        index += 2
                    } else {
                        break
                    }
                }
            }
            result.append(String(characters[start..<index]))
        }
        return result
    }

    /// Word-aware local diff used when AI-supplied segments are missing, malformed, or degenerate.
    /// Runs LCS strictly over non-whitespace, non-punctuation words (via NLTokenizer on Apple platforms)
    /// so spaces or punctuation never steal matches from real words and CJK inflections stay whole.
    public static func semanticSpans(original: String, candidate: String, language: SuggestionLanguage? = nil) -> [SuggestionSpan] {
        if candidate.isEmpty { return [] }
        let trimmedOriginal = original.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedOriginal == candidate { return [SuggestionSpan(text: candidate, changed: false)] }
        guard !trimmedOriginal.isEmpty, trimmedOriginal.count <= 200, candidate.count <= 600 else {
            return [SuggestionSpan(text: candidate, changed: false)]
        }
        let old = wordTokens(trimmedOriginal, language: language)
        let new = wordTokens(candidate, language: language)
        let oldWords = old.filter { !isNonWord($0) }.map(TextNormalization.nfkc)
        let newWordIndices = new.indices.filter { !isNonWord(new[$0]) }
        let newWords = newWordIndices.map { TextNormalization.nfkc(new[$0]) }
        let width = newWords.count + 1
        var lengths = [Int](repeating: 0, count: (oldWords.count + 1) * width)
        for i in oldWords.indices.reversed() {
            for j in newWords.indices.reversed() {
                lengths[i * width + j] = oldWords[i] == newWords[j] ? 1 + lengths[(i + 1) * width + j + 1] :
                    max(lengths[(i + 1) * width + j], lengths[i * width + j + 1])
            }
        }
        var changed = [Bool](repeating: false, count: new.count)
        for index in newWordIndices { changed[index] = true }
        var i = 0, j = 0
        while i < oldWords.count && j < newWords.count {
            if oldWords[i] == newWords[j] { changed[newWordIndices[j]] = false; i += 1; j += 1 }
            else if lengths[(i + 1) * width + j] >= lengths[i * width + j + 1] { i += 1 }
            else { j += 1 }
        }
        if !changed.contains(true), oldWords != newWords, !newWordIndices.isEmpty {
            let firstDifference = zip(oldWords, newWords).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? newWordIndices.count - 1
            changed[newWordIndices[min(firstDifference, newWordIndices.count - 1)]] = true
        }
        var result: [SuggestionSpan] = []
        for index in new.indices {
            if let last = result.last, last.changed == changed[index] {
                result[result.count - 1] = SuggestionSpan(text: last.text + new[index], changed: last.changed)
            } else { result.append(SuggestionSpan(text: new[index], changed: changed[index])) }
        }
        return result.map(\.text).joined().utf8.elementsEqual(candidate.utf8) ? result : spans(original: original, candidate: candidate)
    }

    private static func isNonWord(_ token: String) -> Bool {
        !token.isEmpty && token.allSatisfy { $0.isPunctuation || $0.isWhitespace }
    }

    private static func wordTokens(_ text: String, language: SuggestionLanguage?) -> [String] {
        #if canImport(NaturalLanguage)
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        if let nl = nlLanguage(for: language, text: text) { tokenizer.setLanguage(nl) }
        var result: [String] = []
        var cursor = text.startIndex
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            if range.lowerBound > cursor {
                for ch in text[cursor..<range.lowerBound] { result.append(String(ch)) }
            }
            let start = max(cursor, range.lowerBound)
            if range.upperBound > start {
                result.append(String(text[start..<range.upperBound]))
                cursor = range.upperBound
            }
            return true
        }
        if cursor < text.endIndex {
            for ch in text[cursor..<text.endIndex] { result.append(String(ch)) }
        }
        return result
        #else
        return tokens(Array(text))
        #endif
    }

    /// Highlights changed words only when there is meaningful unchanged content to contrast against;
    /// an entirely (or almost entirely) rewritten sentence stays primary text instead of turning into a wall of solid accent blue.
    public static func shouldHighlight(_ segments: [SuggestionSpan]) -> Bool {
        var changedCount = 0, unchangedCount = 0
        for span in segments {
            let count = span.text.filter { !$0.isWhitespace && !$0.isPunctuation }.count
            if span.changed { changedCount += count } else { unchangedCount += count }
        }
        return changedCount > 0 && unchangedCount > 0 && unchangedCount * 10 >= (changedCount + unchangedCount)
    }

    /// Resolves spans for display or export: prefers valid, informative AI segments, and falls back to a local word-aware diff
    /// when model annotations are missing, malformed, or degenerate (all changed / all unchanged).
    public static func resolvedSpans(_ candidate: String, original: String, enabled: Bool = true,
                                     segments: [SuggestionSpan]? = nil, language: SuggestionLanguage? = nil) -> [SuggestionSpan]? {
        guard enabled else { return nil }
        if let segments, segments.map(\.text).joined().utf8.elementsEqual(candidate.utf8), shouldHighlight(segments) {
            return segments
        }
        guard !original.isEmpty else { return nil }
        let fallback = semanticSpans(original: original, candidate: candidate, language: language)
        guard fallback.map(\.text).joined().utf8.elementsEqual(candidate.utf8), shouldHighlight(fallback) else { return nil }
        return fallback
    }

    public static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Resolves final word-level spans, deduplicated changed expressions, and HTML bold markup (`<b>...</b>`)
    /// compatible with Anki / Lapis `Sentence` fields.
    public static func highlightedHTML(_ candidate: String, original: String,
                                       segments: [SuggestionSpan]? = nil,
                                       language: SuggestionLanguage? = nil) -> (spans: [SuggestionSpan], changedSpans: [String], html: String) {
        guard let spans = resolvedSpans(candidate, original: original, enabled: true, segments: segments, language: language) else {
            return ([SuggestionSpan(text: candidate, changed: false)], [], escapeHTML(candidate))
        }
        var seen: Set<String> = []
        var changedSpans: [String] = []
        for span in spans where span.changed {
            let trimmed = span.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seen.insert(trimmed).inserted {
                changedSpans.append(trimmed)
            }
        }
        let html = spans.map { $0.changed ? "<b>\(escapeHTML($0.text))</b>" : escapeHTML($0.text) }.joined()
        return (spans, changedSpans, html)
    }

    #if canImport(NaturalLanguage)
    private static func nlLanguage(for language: SuggestionLanguage?, text: String) -> NLLanguage? {
        switch language?.rawValue {
        case "japanese": return .japanese
        case "chinese": return .simplifiedChinese
        case "english": return .english
        case "french": return .french
        case "russian": return .russian
        case "korean": return .korean
        default:
            if text.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return .japanese }
            return nil
        }
    }
    #endif
}
