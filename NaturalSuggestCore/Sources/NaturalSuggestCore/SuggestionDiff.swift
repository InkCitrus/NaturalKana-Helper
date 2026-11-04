import Foundation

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
}
