import Foundation

/// Model-supplied semantic changes, carried in the same response as the replacement.
/// Malformed annotations never alter or discard a valid replacement: it is shown without color.
public enum AIHighlights {
    public static func validate(_ value: Any?, raw: String, candidate: String, preservePunctuation: Bool) -> [SuggestionSpan]? {
        guard let rows = value as? [[String: Any]], !rows.isEmpty, rows.count <= 256,
              rows.allSatisfy({ Set($0.keys) == ["text", "changed"] }),
              let data = try? JSONSerialization.data(withJSONObject: rows),
              let segments = try? JSONDecoder().decode([SuggestionSpan].self, from: data),
              segments.allSatisfy({ !$0.text.isEmpty }), segments.map(\.text).joined().utf8.elementsEqual(raw.utf8) else { return nil }
        // Never allow an annotation boundary inside a composed character or joined emoji.
        let source = raw as NSString
        var cursor = 0
        for segment in segments {
            cursor += segment.text.utf16.count
            guard cursor == source.length || source.rangeOfComposedCharacterSequence(at: cursor).location == cursor else { return nil }
        }
        func normalize(_ text: String) -> String {
            preservePunctuation ? text.precomposedStringWithCanonicalMapping : TextNormalization.nfkc(text)
        }
        let mapped = segments.map { SuggestionSpan(text: normalize($0.text), changed: $0.changed) }
        guard mapped.map(\.text).joined() == normalize(raw) else { return nil }
        let characters = mapped.flatMap { span in span.text.map { (text: $0, changed: span.changed) } }
        let start = characters.prefix { $0.text.isWhitespace }.count
        let length = candidate.count
        guard start + length <= characters.count,
              String(characters[start..<(start + length)].map(\.text)) == candidate else { return nil }
        var result: [SuggestionSpan] = []
        for character in characters[start..<(start + length)] {
            let changed = character.changed && !character.text.isPunctuation && !character.text.isWhitespace
            if let last = result.last, last.changed == changed {
                result[result.count - 1] = SuggestionSpan(text: last.text + String(character.text), changed: changed)
            } else { result.append(SuggestionSpan(text: String(character.text), changed: changed)) }
        }
        return result
    }
}
