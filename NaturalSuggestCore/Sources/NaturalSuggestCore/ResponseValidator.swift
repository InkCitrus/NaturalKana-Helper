import Foundation

public struct ResponseValidator: Sendable {
    public init() {}
    /// Punctuation is not checked: a candidate never adds a final mark the draft lacks,
    /// and one that differs from the draft only in punctuation is not a suggestion.
    static let sentenceFinalMarks: Set<Character> = ["。", "．", ".", "！", "!", "？", "?", "…", "‥"]
    static func keepingDraftEnding(_ candidate: String, draft: String) -> String {
        guard let last = draft.trimmingCharacters(in: .whitespaces).last, !sentenceFinalMarks.contains(last) else { return candidate }
        var text = Substring(candidate.trimmingCharacters(in: .whitespaces))
        while let end = text.last, sentenceFinalMarks.contains(end) { text = text.dropLast() }
        return text.trimmingCharacters(in: .whitespaces)
    }
    static func ignoringPunctuation(_ text: String) -> String { String(text.filter { !$0.isPunctuation }) }
    public enum Assessment: String, Sendable { case natural, rewrite, unsupported }
    public struct Report: Sendable {
        public let suggestions: [Suggestion]
        public let receivedCount: Int
        public let assessment: Assessment?
        public var diagnostics: Diagnostics {
            if !suggestions.isEmpty { return .ready }
            // A correct draft stays natural even if all of its optional other-register versions were rejected.
            if assessment == .natural { return .natural }
            if receivedCount > 0 { return .rejectedSuggestions(receivedCount) }
            if assessment == .unsupported { return .unsupportedDraft }
            return .noSuggestions
        }
    }
    public func validate(_ data: Data, draft: String, settings: SuggestionSettings) throws -> [Suggestion] {
        try inspect(data, draft: draft, settings: settings).suggestions
    }
    public func inspect(_ data: Data, draft: String, settings: SuggestionSettings) throws -> Report {
        guard data.count <= 65_536,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              Set(object.keys).isSubset(of: ["suggestions", "assessment"]),
              let rows = object["suggestions"] as? [[String: Any]], rows.count <= SuggestionSettings.suggestionCountRange.upperBound else { throw SuggestionError.invalidResponse }
        let assessment: Assessment?
        if let value = object["assessment"] {
            // natural may list polite or dialect versions of a correct draft; unsupported never lists candidates.
            guard let raw = value as? String, let known = Assessment(rawValue: raw),
                  known == .rewrite ? !rows.isEmpty : known == .natural || rows.isEmpty else { throw SuggestionError.invalidResponse }
            assessment = known
        } else { assessment = nil } // Legacy empty replies are unknown, never a green check.
        let original = TextNormalization.nfkc(draft)
        var seen = Set<String>()
        var punctuationOnly = 0, echoes = 0
        let suggestions = rows.compactMap { row -> Suggestion? in
            guard Set(row.keys).isSubset(of: ["text", "register", "segments"]), let raw = row["text"] as? String,
                  let registerName = row["register"] as? String, let register = Register(rawValue: registerName) else { return nil }
            let text = Self.keepingDraftEnding(TextNormalization.nfkc(raw), draft: original)
            guard Self.ignoringPunctuation(text) != Self.ignoringPunctuation(original) else {
                if text == original { echoes += 1 } else { punctuationOnly += 1 }
                return nil
            }
            guard !text.isEmpty, !text.contains(where: { $0.isNewline }),
                  !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.illegalCharacters.contains($0) }),
                  text != original, text.count <= 3 * original.count,
                  // Casual versions of a correct draft are shown only when asked for.
                  assessment != .natural || register != .casual || settings.casualForCorrectDrafts,
                  settings.language.acceptsCandidate(text, original: original),
                  // Dialect rows are their own group: only the selected dialect, never filtered by casual/polite preference.
                  register.isDialect ? register == settings.activeDialect.register :
                    (settings.registerPreference != .friendsCasual || register == .casual) &&
                    (settings.registerPreference != .politeCasual || register == .polite) else { return nil }
            // Reject newly introduced emoji/symbols. Numeric emoji properties alone are not sufficient.
            let emoji = text.unicodeScalars.filter { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
            guard emoji.allSatisfy({ original.unicodeScalars.contains($0) }), seen.insert(text).inserted else { return nil }
            // NFKC turns Chinese full-width punctuation (，：；) into ASCII; checks use it, display keeps the model's punctuation.
            let display = settings.language.pack.keepPunctuation == true ? Self.keepingDraftEnding(raw.precomposedStringWithCanonicalMapping, draft: draft) : text
            let segments = settings.highlightChanges ? AIHighlights.validate(row["segments"], raw: raw, candidate: display,
                                                                             preservePunctuation: settings.language.pack.keepPunctuation == true) : nil
            return Suggestion(text: display, register: register, segments: segments)
        }.prefix(settings.suggestionLimit).map { $0 }
        // Keep model ranking within each register and use the same order for display, cache and acceptance.
        let grouped = Register.allCases.flatMap { register in suggestions.filter { $0.register == register } }
        // A rewrite that only touched punctuation means the draft needed nothing. Echoes of the draft prove nothing.
        let onlyPunctuation = assessment == .rewrite && punctuationOnly > 0 && punctuationOnly + echoes == rows.count
        return Report(suggestions: grouped, receivedCount: rows.count, assessment: onlyPunctuation ? .natural : assessment)
    }
    /// Plain text of an on-demand explanation: one string field, control characters removed, at most 600 characters.
    public func explanation(_ data: Data) throws -> String {
        guard data.count <= 8_192,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              Set(object.keys) == ["explanation"], let raw = object["explanation"] as? String else { throw SuggestionError.invalidResponse }
        let text = raw.components(separatedBy: .newlines)
            .map { String(String.UnicodeScalarView($0.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
        guard !text.isEmpty else { throw SuggestionError.invalidResponse }
        return text.count <= 600 ? text : String(text.prefix(599)) + "…"
    }
}
