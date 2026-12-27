import Foundation
import CoreFoundation
#if canImport(OSLog)
import OSLog
#endif

public struct ResponseValidator: Sendable {
    private static func fail(_ reason: StaticString) -> SuggestionError {
        #if canImport(OSLog)
        Logger(subsystem: "NaturalKana.NaturalSuggestCore", category: "ResponseValidation")
            .notice("Validation failed: \(reason, privacy: .public)")
        #endif
        return .invalidResponse
    }
    public init() {}
    /// Punctuation is not checked: a candidate never adds a final mark the draft lacks,
    /// and one that differs from the draft only in punctuation is not a suggestion.
    static let sentenceFinalMarks: Set<Character> = ["。", "．", ".", "！", "!", "？", "?", "…", "‥"]
    static func strippingSentenceFinalMarks(_ text: String) -> String {
        var slice = Substring(text.trimmingCharacters(in: .whitespaces))
        while let end = slice.last, sentenceFinalMarks.contains(end) { slice = slice.dropLast() }
        return slice.trimmingCharacters(in: .whitespaces)
    }
    static func keepingDraftEnding(_ candidate: String, draft: String) -> String {
        guard let last = draft.trimmingCharacters(in: .whitespaces).last, !sentenceFinalMarks.contains(last) else { return candidate }
        return strippingSentenceFinalMarks(candidate)
    }
    static func ignoringPunctuation(_ text: String) -> String { String(text.filter { !$0.isPunctuation }) }
    static func japanesePhoneticReading(_ text: String) -> String {
        let compact = String(ignoringPunctuation(text).filter { !$0.isWhitespace })
        guard !compact.isEmpty else { return "" }
        let cf = compact as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(cf))
        let locale = Locale(identifier: "ja") as CFLocale
        guard let tokenizer = CFStringTokenizerCreate(kCFAllocatorDefault, cf, range, kCFStringTokenizerUnitWordBoundary, locale) else {
            return compact
        }
        let ns = compact as NSString
        var out = ""
        var index = 0
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if tokenRange.location > index {
                out += ns.substring(with: NSRange(location: index, length: tokenRange.location - index))
            }
            if let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String {
                out += latin.lowercased()
            } else {
                out += ns.substring(with: NSRange(location: tokenRange.location, length: tokenRange.length))
            }
            index = tokenRange.location + tokenRange.length
        }
        if index < ns.length {
            out += ns.substring(from: index)
        }
        return out
    }
    static func strippingJapanesePoliteCopula(_ text: String) -> String {
        let compact = String(ignoringPunctuation(text).filter { !$0.isWhitespace })
        for suffix in ["ですね", "ですよ", "ですか", "ですよね"] {
            if compact.hasSuffix(suffix) {
                let particle = String(suffix.dropFirst(2))
                return String(compact.dropLast(suffix.count)) + particle
            }
        }
        if compact.hasSuffix("です") {
            return String(compact.dropLast(2))
        }
        return compact
    }
    /// A pure kanji/katakana↔kana spelling echo has the same reading and no new kanji or alphanumerics.
    static func isPureJapaneseScriptEcho(_ suggestion: Suggestion, of original: String) -> Bool {
        let candidate = suggestion.text
        // A learner's Latin placeholder may sound just like the Japanese loanword.
        // Replacing it is a real correction even if a second candidate adds keigo.
        guard JapaneseProfile.latinWords(candidate) == JapaneseProfile.latinWords(original) else { return false }
        func distinctIdeographsAndAlnum(_ s: String) -> Set<Unicode.Scalar> {
            Set(s.unicodeScalars.filter {
                $0.properties.isIdeographic || ($0.properties.isAlphabetic && $0.isASCII) || ($0.value >= 0x30 && $0.value <= 0x39)
            })
        }
        guard distinctIdeographsAndAlnum(candidate).isSubset(of: distinctIdeographsAndAlnum(original)) else {
            return false
        }
        let origFull = japanesePhoneticReading(original)
        let candFull = japanesePhoneticReading(candidate)
        if !origFull.isEmpty && candFull == origFull {
            return true
        }
        // Adding a copula alone isn't a correction. Allow its removal from
        // a still-polite rewrite: the draft may have a redundant ending.
        let origPlain = suggestion.register == .casual ? japanesePhoneticReading(strippingJapanesePoliteCopula(original)) : origFull
        let candPlain = japanesePhoneticReading(strippingJapanesePoliteCopula(candidate))
        return !origPlain.isEmpty && candPlain == origPlain
    }
    public enum Assessment: String, Sendable { case natural, rewrite, unsupported }
    public struct Report: Sendable {
        public let suggestions: [Suggestion]
        public let receivedCount: Int
        public let assessment: Assessment?
        /// One-sentence common reading of the original draft as written, in the AI explanation language.
        public let reading: String?
        public init(suggestions: [Suggestion], receivedCount: Int, assessment: Assessment?, reading: String? = nil) {
            self.suggestions = suggestions; self.receivedCount = receivedCount; self.assessment = assessment; self.reading = reading
        }
        public var diagnostics: Diagnostics {
            if !suggestions.isEmpty { return .ready }
            // A correct draft stays natural even if all of its optional other-register versions were rejected.
            if assessment == .natural { return .natural }
            if receivedCount > 0 { return .rejectedSuggestions(receivedCount) }
            if assessment == .unsupported { return .unsupportedDraft }
            return .noSuggestions
        }
    }
    public enum IntentMatch: String, Equatable, Sendable { case match, mismatch, unsupported }
    public struct IntentReport: Equatable, Sendable {
        public let match: IntentMatch
        public let difference: String
        public let suggestions: [Suggestion]
        public let receivedCount: Int
        public init(match: IntentMatch, difference: String, suggestions: [Suggestion], receivedCount: Int) {
            self.match = match; self.difference = difference; self.suggestions = suggestions; self.receivedCount = receivedCount
        }
    }
    public func validate(_ data: Data, draft: String, settings: SuggestionSettings) throws -> [Suggestion] {
        try inspect(data, draft: draft, settings: settings).suggestions
    }
    public func inspect(_ data: Data, draft: String, settings: SuggestionSettings) throws -> Report {
        guard data.count <= 65_536,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Self.fail("json_decode") }
        guard Set(object.keys).isSubset(of: ["suggestions", "assessment", "reading"]) else { throw Self.fail("root_keys") }
        let assessment: Assessment?
        if let value = object["assessment"] {
            guard let raw = value as? String, let known = Assessment(rawValue: raw.trimmingCharacters(in: .whitespaces).lowercased()) else {
                throw Self.fail("assessment_value")
            }
            assessment = known
        } else { assessment = nil } // Legacy empty replies are unknown, never a green check.
        let rows: [[String: Any]]
        if let rawRows = object["suggestions"] {
            guard let list = rawRows as? [[String: Any]] else { throw Self.fail("suggestions_type") }
            guard list.count <= SuggestionSettings.suggestionCountRange.upperBound else { throw Self.fail("rows_overflow") }
            rows = list
        } else if assessment == .natural || assessment == .unsupported {
            rows = []
        } else {
            throw Self.fail("missing_suggestions")
        }
        if let known = assessment {
            // natural may list polite or dialect versions of a correct draft; unsupported never lists candidates.
            guard known == .rewrite ? !rows.isEmpty : known == .natural || rows.isEmpty else { throw Self.fail("assessment_mismatch") }
        }
        let reading = assessment == .unsupported ? nil : Self.cleanReading(object["reading"])
        let validated = validateRows(rows, draft: draft, extraContext: nil, settings: settings, assessment: assessment, isIntentRewrite: false)
        // A rewrite that only touched punctuation means the draft needed nothing. Echoes of the draft prove nothing.
        let onlyPunctuation = assessment == .rewrite && validated.punctuationOnly > 0 && validated.punctuationOnly + validated.echoes == rows.count
        return Report(suggestions: validated.suggestions, receivedCount: rows.count, assessment: onlyPunctuation ? .natural : assessment, reading: reading)
    }
    /// Validates an intent-clarification response: compares the draft against the user's stated intent and
    /// validates any target-language rewrites with the same safety and language checks.
    public func intentCheck(_ data: Data, draft: String, intent: String, settings: SuggestionSettings) throws -> IntentReport {
        guard data.count <= 65_536,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Self.fail("intent_json_decode") }
        guard Set(object.keys).isSubset(of: ["match", "difference", "suggestions"]),
              let rawMatch = object["match"] as? String,
              let match = IntentMatch(rawValue: rawMatch.trimmingCharacters(in: .whitespaces).lowercased()) else { throw Self.fail("intent_root_or_match") }
        let rows: [[String: Any]]
        if let rawRows = object["suggestions"] {
            guard let list = rawRows as? [[String: Any]] else { throw Self.fail("intent_suggestions_type") }
            guard list.count <= SuggestionSettings.suggestionCountRange.upperBound else { throw Self.fail("intent_rows_overflow") }
            rows = list
        } else if match == .match || match == .unsupported {
            rows = []
        } else {
            throw Self.fail("intent_missing_suggestions")
        }
        if match == .unsupported {
            guard rows.isEmpty else { throw Self.fail("intent_unsupported_rows") }
            return IntentReport(match: .unsupported, difference: "", suggestions: [], receivedCount: 0)
        }
        guard let rawDifference = object["difference"] as? String, let difference = Self.cleanNote(rawDifference, limit: 600) else { throw Self.fail("intent_difference") }
        if match == .mismatch, rows.isEmpty { throw Self.fail("intent_mismatch_empty") }
        let validated = validateRows(rows, draft: draft, extraContext: intent, settings: settings,
                                     assessment: match == .match ? .natural : .rewrite, isIntentRewrite: true)
        return IntentReport(match: match, difference: difference, suggestions: validated.suggestions, receivedCount: rows.count)
    }
    private func validateRows(_ rows: [[String: Any]], draft: String, extraContext: String?, settings: SuggestionSettings,
                              assessment: Assessment?, isIntentRewrite: Bool) -> (suggestions: [Suggestion], punctuationOnly: Int, echoes: Int) {
        let original = TextNormalization.nfkc(draft)
        let extra = extraContext.map(TextNormalization.nfkc) ?? ""
        let maxLength = isIntentRewrite ? min(300, max(80, max(3 * original.count, 3 * extra.count))) : max(3 * original.count, original.count + 16)
        let contextForCandidate = extra.isEmpty ? original : original + " " + extra
        var seen = Set<String>()
        var punctuationOnly = 0, echoes = 0
        let allValid = rows.compactMap { row -> Suggestion? in
            guard Set(row.keys).isSubset(of: ["text", "register", "segments"]), let raw = row["text"] as? String,
                  let registerName = row["register"] as? String, let register = Register(rawValue: registerName) else { return nil }
            let text = Self.keepingDraftEnding(TextNormalization.nfkc(raw), draft: original)
            guard Self.ignoringPunctuation(text) != Self.ignoringPunctuation(original) else {
                if text == original { echoes += 1 } else { punctuationOnly += 1 }
                return nil
            }
            guard !text.isEmpty, !text.contains(where: { $0.isNewline }),
                  !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.illegalCharacters.contains($0) }),
                  text != original, text.count <= maxLength,
                  // Casual versions of a correct draft are shown only when asked for; intent rewrites follow register preference directly.
                  isIntentRewrite || assessment != .natural || register != .casual || settings.casualForCorrectDrafts,
                  settings.language.acceptsCandidate(text, original: contextForCandidate),
                  // Dialect rows are their own group: only the selected dialect, never filtered by casual/polite preference.
                  register.isDialect ? register == settings.activeDialect.register :
                    (settings.registerPreference != .friendsCasual || register == .casual) &&
                    (settings.registerPreference != .politeCasual || register == .polite) else { return nil }
            // Reject newly introduced emoji/symbols. Numeric emoji properties alone are not sufficient.
            let emoji = text.unicodeScalars.filter { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
            // Apply the same punctuation equivalence as the draft check to
            // Japanese alternatives, including optional pauses within a clause.
            let dedupKey = settings.language == .japanese ? Self.ignoringPunctuation(text) : Self.strippingSentenceFinalMarks(text)
            guard emoji.allSatisfy({ contextForCandidate.unicodeScalars.contains($0) }), seen.insert(dedupKey).inserted else { return nil }
            // NFKC turns Chinese full-width punctuation (，：；) into ASCII; checks use it, display keeps the model's punctuation.
            let display = settings.language.pack.keepPunctuation == true ? Self.keepingDraftEnding(raw.precomposedStringWithCanonicalMapping, draft: draft) : text
            let segments = settings.highlightChanges ? AIHighlights.validate(row["segments"], raw: raw, candidate: display,
                                                                             preservePunctuation: settings.language.pack.keepPunctuation == true) : nil
            return Suggestion(text: display, register: register, segments: segments)
        }
        let deduplicated: [Suggestion]
        if !isIntentRewrite && assessment == .rewrite && settings.language == .japanese {
            let nonEchoes = allValid.filter { !Self.isPureJapaneseScriptEcho($0, of: original) }
            deduplicated = nonEchoes.isEmpty ? allValid : nonEchoes
        } else {
            deduplicated = allValid
        }
        let suggestions = Array(deduplicated.prefix(settings.suggestionLimit))
        // Keep model ranking within each register and use the same order for display, cache and acceptance.
        let grouped = Register.allCases.flatMap { register in suggestions.filter { $0.register == register } }
        return (grouped, punctuationOnly, echoes)
    }
    /// One-line reader interpretation: invalid or empty values degrade cleanly to nil without dropping valid suggestions.
    static func cleanReading(_ value: Any?, limit: Int = 240) -> String? {
        guard let raw = value as? String else { return nil }
        let cleaned = raw.components(separatedBy: .newlines)
            .map { String(String.UnicodeScalarView($0.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        guard !cleaned.isEmpty else { return nil }
        return cleaned.count <= limit ? cleaned : String(cleaned.prefix(limit - 1)) + "…"
    }
    static func cleanNote(_ raw: String, limit: Int = 600) -> String? {
        let text = raw.components(separatedBy: .newlines)
            .map { String(String.UnicodeScalarView($0.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
        guard !text.isEmpty else { return nil }
        return text.count <= limit ? text : String(text.prefix(limit - 1)) + "…"
    }
    /// Plain text of an on-demand explanation: one string field, control characters removed, at most 600 characters.
    public func explanation(_ data: Data) throws -> String {
        guard data.count <= 8_192,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              Set(object.keys) == ["explanation"], let raw = object["explanation"] as? String,
              let text = Self.cleanNote(raw, limit: 600) else { throw SuggestionError.invalidResponse }
        return text
    }
}
