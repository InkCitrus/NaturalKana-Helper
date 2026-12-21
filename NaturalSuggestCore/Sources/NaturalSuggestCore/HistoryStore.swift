import Foundation
#if os(macOS)
import Darwin
#endif

public extension Notification.Name {
    static let naturalKanaHistoryDidChange = Notification.Name("NaturalKanaHistoryDidChange")
}

public enum HistoryCardStatus: String, Codable, CaseIterable, Sendable {
    case pending, created, skipped
}

/// Official 22-field schema for the `donkuri/lapis` Anki note type, in canonical order.
public struct LapisCardFields: Codable, Equatable, Hashable, Sendable {
    public static let orderedFieldNames: [String] = [
        "Expression",
        "ExpressionFurigana",
        "ExpressionReading",
        "ExpressionAudio",
        "SelectionText",
        "MainDefinition",
        "DefinitionPicture",
        "Sentence",
        "SentenceFurigana",
        "SentenceAudio",
        "Picture",
        "Glossary",
        "Hint",
        "IsWordAndSentenceCard",
        "IsClickCard",
        "IsSentenceCard",
        "IsAudioCard",
        "PitchPosition",
        "PitchCategories",
        "Frequency",
        "FreqSort",
        "MiscInfo",
    ]
    public static let cardSelectorFields: [String] = [
        "IsWordAndSentenceCard",
        "IsClickCard",
        "IsSentenceCard",
        "IsAudioCard",
    ]

    public var Expression = ""
    public var ExpressionFurigana = ""
    public var ExpressionReading = ""
    public var ExpressionAudio = ""
    public var SelectionText = ""
    public var MainDefinition = ""
    public var DefinitionPicture = ""
    public var Sentence = ""
    public var SentenceFurigana = ""
    public var SentenceAudio = ""
    public var Picture = ""
    public var Glossary = ""
    public var Hint = ""
    public var IsWordAndSentenceCard = ""
    public var IsClickCard = ""
    public var IsSentenceCard = ""
    public var IsAudioCard = ""
    public var PitchPosition = ""
    public var PitchCategories = ""
    public var Frequency = ""
    public var FreqSort = ""
    public var MiscInfo = ""

    public init(
        Expression: String = "",
        ExpressionFurigana: String = "",
        ExpressionReading: String = "",
        ExpressionAudio: String = "",
        SelectionText: String = "",
        MainDefinition: String = "",
        DefinitionPicture: String = "",
        Sentence: String = "",
        SentenceFurigana: String = "",
        SentenceAudio: String = "",
        Picture: String = "",
        Glossary: String = "",
        Hint: String = "",
        IsWordAndSentenceCard: String = "",
        IsClickCard: String = "",
        IsSentenceCard: String = "",
        IsAudioCard: String = "",
        PitchPosition: String = "",
        PitchCategories: String = "",
        Frequency: String = "",
        FreqSort: String = "",
        MiscInfo: String = ""
    ) {
        self.Expression = Expression
        self.ExpressionFurigana = ExpressionFurigana
        self.ExpressionReading = ExpressionReading
        self.ExpressionAudio = ExpressionAudio
        self.SelectionText = SelectionText
        self.MainDefinition = MainDefinition
        self.DefinitionPicture = DefinitionPicture
        self.Sentence = Sentence
        self.SentenceFurigana = SentenceFurigana
        self.SentenceAudio = SentenceAudio
        self.Picture = Picture
        self.Glossary = Glossary
        self.Hint = Hint
        self.IsWordAndSentenceCard = IsWordAndSentenceCard
        self.IsClickCard = IsClickCard
        self.IsSentenceCard = IsSentenceCard
        self.IsAudioCard = IsAudioCard
        self.PitchPosition = PitchPosition
        self.PitchCategories = PitchCategories
        self.Frequency = Frequency
        self.FreqSort = FreqSort
        self.MiscInfo = MiscInfo
    }

    private static let rpRegex = try! NSRegularExpression(pattern: #"<rp\b[^>]*>.*?</rp>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let rubyPairRegex = try! NSRegularExpression(pattern: #"<ruby\b[^>]*>\s*([^<]+?)\s*<rt\b[^>]*>\s*([^<]+?)\s*</rt>\s*</ruby>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let strayRubyTagRegex = try! NSRegularExpression(pattern: #"</?(?:ruby|rt)\b[^>]*>"#, options: [.caseInsensitive])

    /// Converts `<ruby>` HTML tags (such as Yomitan's `{furigana}` marker) into plain Anki bracket furigana
    /// (`漢字[かんじ]`) so Lapis pitch-accent rendering never breaks.
    public static func sanitizePlainFurigana(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        let mutable = NSMutableString(string: text)
        rpRegex.replaceMatches(in: mutable, range: NSRange(location: 0, length: mutable.length), withTemplate: "")
        rubyPairRegex.replaceMatches(in: mutable, range: NSRange(location: 0, length: mutable.length), withTemplate: "$1[$2]")
        strayRubyTagRegex.replaceMatches(in: mutable, range: NSRange(location: 0, length: mutable.length), withTemplate: "")
        return (mutable as String).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns a normalized copy enforcing plain `ExpressionFurigana` and Lapis's single `Is...Card` selector rule.
    public func normalized() -> LapisCardFields {
        var copy = self
        copy.ExpressionFurigana = Self.sanitizePlainFurigana(copy.ExpressionFurigana)
        let selected = [
            !copy.IsWordAndSentenceCard.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !copy.IsClickCard.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !copy.IsSentenceCard.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !copy.IsAudioCard.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        ]
        let firstIndex = selected.firstIndex(of: true)
        copy.IsWordAndSentenceCard = firstIndex == 0 ? "x" : ""
        copy.IsClickCard = firstIndex == 1 ? "x" : ""
        copy.IsSentenceCard = firstIndex == 2 ? "x" : ""
        copy.IsAudioCard = firstIndex == 3 ? "x" : ""
        return copy
    }

    enum CodingKeys: String, CodingKey {
        case Expression, ExpressionFurigana, ExpressionReading, ExpressionAudio, SelectionText
        case MainDefinition, DefinitionPicture, Sentence, SentenceFurigana, SentenceAudio
        case Picture, Glossary, Hint, IsWordAndSentenceCard, IsClickCard, IsSentenceCard, IsAudioCard
        case PitchPosition, PitchCategories, Frequency, FreqSort, MiscInfo
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        Expression = try c.decodeIfPresent(String.self, forKey: .Expression) ?? ""
        ExpressionFurigana = try c.decodeIfPresent(String.self, forKey: .ExpressionFurigana) ?? ""
        ExpressionReading = try c.decodeIfPresent(String.self, forKey: .ExpressionReading) ?? ""
        ExpressionAudio = try c.decodeIfPresent(String.self, forKey: .ExpressionAudio) ?? ""
        SelectionText = try c.decodeIfPresent(String.self, forKey: .SelectionText) ?? ""
        MainDefinition = try c.decodeIfPresent(String.self, forKey: .MainDefinition) ?? ""
        DefinitionPicture = try c.decodeIfPresent(String.self, forKey: .DefinitionPicture) ?? ""
        Sentence = try c.decodeIfPresent(String.self, forKey: .Sentence) ?? ""
        SentenceFurigana = try c.decodeIfPresent(String.self, forKey: .SentenceFurigana) ?? ""
        SentenceAudio = try c.decodeIfPresent(String.self, forKey: .SentenceAudio) ?? ""
        Picture = try c.decodeIfPresent(String.self, forKey: .Picture) ?? ""
        Glossary = try c.decodeIfPresent(String.self, forKey: .Glossary) ?? ""
        Hint = try c.decodeIfPresent(String.self, forKey: .Hint) ?? ""
        IsWordAndSentenceCard = try c.decodeIfPresent(String.self, forKey: .IsWordAndSentenceCard) ?? ""
        IsClickCard = try c.decodeIfPresent(String.self, forKey: .IsClickCard) ?? ""
        IsSentenceCard = try c.decodeIfPresent(String.self, forKey: .IsSentenceCard) ?? ""
        IsAudioCard = try c.decodeIfPresent(String.self, forKey: .IsAudioCard) ?? ""
        PitchPosition = try c.decodeIfPresent(String.self, forKey: .PitchPosition) ?? ""
        PitchCategories = try c.decodeIfPresent(String.self, forKey: .PitchCategories) ?? ""
        Frequency = try c.decodeIfPresent(String.self, forKey: .Frequency) ?? ""
        FreqSort = try c.decodeIfPresent(String.self, forKey: .FreqSort) ?? ""
        MiscInfo = try c.decodeIfPresent(String.self, forKey: .MiscInfo) ?? ""
    }
}

public struct HistoryEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var createdAt: String
    public var language: SuggestionLanguage
    public var sourceApp: String
    public var sourceKind: HistorySourceKind
    public var originalDraft: String
    public var acceptedText: String
    public var register: Register
    public var segments: [SuggestionSpan]
    public var changedSpans: [String]
    public var highlightedSentenceHTML: String
    public var draftAssessment: String?
    public var draftReading: String?
    public var userIntent: String?
    public var intentDifference: String?
    public var explanation: String?
    public var alternatives: [HistoryAlternative]
    public var cardStatus: HistoryCardStatus
    public var ankiNoteID: Int64?
    public var ankiModel: String?
    public var ankiDeck: String?
    public var exportedAt: String?
    public var lapisFields: LapisCardFields?
    public var note: String?

    public init(
        id: String,
        createdAt: String,
        language: SuggestionLanguage,
        sourceApp: String = "",
        sourceKind: HistorySourceKind = .polish,
        originalDraft: String,
        acceptedText: String,
        register: Register,
        segments: [SuggestionSpan],
        changedSpans: [String],
        highlightedSentenceHTML: String,
        draftAssessment: String? = nil,
        draftReading: String? = nil,
        userIntent: String? = nil,
        intentDifference: String? = nil,
        explanation: String? = nil,
        alternatives: [HistoryAlternative] = [],
        cardStatus: HistoryCardStatus = .pending,
        ankiNoteID: Int64? = nil,
        ankiModel: String? = nil,
        ankiDeck: String? = nil,
        exportedAt: String? = nil,
        lapisFields: LapisCardFields? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.language = language
        self.sourceApp = sourceApp
        self.sourceKind = sourceKind
        self.originalDraft = originalDraft
        self.acceptedText = acceptedText
        self.register = register
        self.segments = segments
        self.changedSpans = changedSpans
        self.highlightedSentenceHTML = highlightedSentenceHTML
        self.draftAssessment = draftAssessment
        self.draftReading = draftReading
        self.userIntent = userIntent
        self.intentDifference = intentDifference
        self.explanation = explanation
        self.alternatives = alternatives
        self.cardStatus = cardStatus
        self.ankiNoteID = ankiNoteID
        self.ankiModel = ankiModel
        self.ankiDeck = ankiDeck
        self.exportedAt = exportedAt
        self.lapisFields = lapisFields
        self.note = note
    }

    public static func isoTimestamp(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    public static func make(from record: AcceptedSuggestionRecord,
                            id: String = UUID().uuidString.lowercased(),
                            now: Date = Date()) -> HistoryEntry {
        let resolved = SuggestionDiff.highlightedHTML(
            record.suggestion.text,
            original: record.draft,
            segments: record.suggestion.segments,
            language: record.language
        )
        return HistoryEntry(
            id: id,
            createdAt: isoTimestamp(now),
            language: record.language,
            sourceApp: record.appID,
            sourceKind: record.sourceKind,
            originalDraft: record.draft,
            acceptedText: record.suggestion.text,
            register: record.suggestion.register,
            segments: resolved.spans,
            changedSpans: resolved.changedSpans,
            highlightedSentenceHTML: resolved.html,
            draftAssessment: record.draftAssessment?.rawValue,
            draftReading: record.draftReading,
            userIntent: record.userIntent,
            intentDifference: record.intentDifference,
            explanation: record.explanation,
            alternatives: record.alternatives,
            cardStatus: .pending
        )
    }

    public func suggestedMiscInfoHTML() -> String {
        var lines: [String] = []
        if originalDraft != acceptedText {
            lines.append("原句：\(SuggestionDiff.escapeHTML(originalDraft))")
        }
        if let userIntent, !userIntent.isEmpty {
            lines.append("原意：\(SuggestionDiff.escapeHTML(userIntent))")
        }
        if let intentDifference, !intentDifference.isEmpty {
            lines.append("偏差：\(SuggestionDiff.escapeHTML(intentDifference))")
        } else if let draftReading, !draftReading.isEmpty {
            lines.append("原句理解：\(SuggestionDiff.escapeHTML(draftReading))")
        }
        if let explanation, !explanation.isEmpty {
            lines.append("说明：\(SuggestionDiff.escapeHTML(explanation))")
        }
        return lines.joined(separator: "<br>")
    }

    enum CodingKeys: String, CodingKey {
        case id, createdAt, language, sourceApp, sourceKind, originalDraft, acceptedText, register
        case segments, changedSpans, highlightedSentenceHTML, draftAssessment, draftReading
        case userIntent, intentDifference, explanation, alternatives, cardStatus
        case ankiNoteID, ankiModel, ankiDeck, exportedAt, lapisFields, note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? Self.isoTimestamp()
        language = (try? c.decodeIfPresent(SuggestionLanguage.self, forKey: .language)) ?? .japanese
        sourceApp = try c.decodeIfPresent(String.self, forKey: .sourceApp) ?? ""
        sourceKind = (try? c.decodeIfPresent(HistorySourceKind.self, forKey: .sourceKind)) ?? .polish
        originalDraft = try c.decode(String.self, forKey: .originalDraft)
        acceptedText = try c.decode(String.self, forKey: .acceptedText)
        register = (try? c.decodeIfPresent(Register.self, forKey: .register)) ?? .casual
        let decodedSegments = try c.decodeIfPresent([SuggestionSpan].self, forKey: .segments)
        let decodedChanged = try c.decodeIfPresent([String].self, forKey: .changedSpans)
        let decodedHTML = try c.decodeIfPresent(String.self, forKey: .highlightedSentenceHTML)
        if let decodedSegments, let decodedChanged, let decodedHTML {
            segments = decodedSegments
            changedSpans = decodedChanged
            highlightedSentenceHTML = decodedHTML
        } else {
            let resolved = SuggestionDiff.highlightedHTML(
                acceptedText,
                original: originalDraft,
                segments: decodedSegments,
                language: language
            )
            segments = decodedSegments ?? resolved.spans
            changedSpans = decodedChanged ?? resolved.changedSpans
            highlightedSentenceHTML = decodedHTML ?? resolved.html
        }
        draftAssessment = try c.decodeIfPresent(String.self, forKey: .draftAssessment)
        draftReading = try c.decodeIfPresent(String.self, forKey: .draftReading)
        userIntent = try c.decodeIfPresent(String.self, forKey: .userIntent)
        intentDifference = try c.decodeIfPresent(String.self, forKey: .intentDifference)
        explanation = try c.decodeIfPresent(String.self, forKey: .explanation)
        alternatives = try c.decodeIfPresent([HistoryAlternative].self, forKey: .alternatives) ?? []
        cardStatus = (try? c.decodeIfPresent(HistoryCardStatus.self, forKey: .cardStatus)) ?? .pending
        ankiNoteID = try c.decodeIfPresent(Int64.self, forKey: .ankiNoteID)
        ankiModel = try c.decodeIfPresent(String.self, forKey: .ankiModel)
        ankiDeck = try c.decodeIfPresent(String.self, forKey: .ankiDeck)
        exportedAt = try c.decodeIfPresent(String.self, forKey: .exportedAt)
        lapisFields = try c.decodeIfPresent(LapisCardFields.self, forKey: .lapisFields)
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }
}

public struct HistoryDocument: Codable, Equatable, Sendable {
    public var version: Int
    public var entries: [HistoryEntry]
    public init(version: Int = 1, entries: [HistoryEntry] = []) {
        self.version = version
        self.entries = entries
    }
}

#if os(macOS)
public enum HistoryStoreError: Error, Sendable {
    case insecurePath, ioFailed(Int32), invalidFormat
}

/// Cross-process safe JSON store for accepted rewrites (`history.json`) and Yomitan review HTML (`yomitan-review.html`).
public struct HistoryStore: Sendable {
    public static let maxEntries = 2000
    private static let lock = NSLock()

    public let directory: URL
    public var fileURL: URL { directory.appendingPathComponent("history.json") }
    public var lockURL: URL { directory.appendingPathComponent(".history.lock") }
    public var yomitanHTMLURL: URL { directory.appendingPathComponent("yomitan-review.html") }

    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.directory = support.appendingPathComponent("NaturalKana Helper", isDirectory: true)
        }
    }

    private func assertNotSymlink(_ url: URL) throws {
        var st = stat()
        if lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK {
            throw HistoryStoreError.insecurePath
        }
    }

    private func ensureSecureDirectory() throws {
        try assertNotSymlink(directory)
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } else {
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
        try assertNotSymlink(directory)
    }

    private func withFileLock<T>(exclusive: Bool, _ body: () throws -> T) throws -> T {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        try assertNotSymlink(directory)
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            guard exclusive else { return try body() }
            try ensureSecureDirectory()
        }
        try assertNotSymlink(lockURL)
        let fd = open(lockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            if errno == ELOOP { throw HistoryStoreError.insecurePath }
            throw HistoryStoreError.ioFailed(errno)
        }
        defer { close(fd) }
        guard flock(fd, exclusive ? LOCK_EX : LOCK_SH) == 0 else {
            throw HistoryStoreError.ioFailed(errno)
        }
        defer { _ = flock(fd, LOCK_UN) }
        return try body()
    }

    private func writeAtomic(_ data: Data, to destination: URL, tempPrefix: String) throws {
        try ensureSecureDirectory()
        try assertNotSymlink(destination)
        let tempURL = directory.appendingPathComponent("\(tempPrefix).\(UUID().uuidString).tmp")
        let fd = open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            if errno == ELOOP { throw HistoryStoreError.insecurePath }
            throw HistoryStoreError.ioFailed(errno)
        }
        var moved = false
        defer {
            if !moved { unlink(tempURL.path) }
        }
        do {
            try data.withUnsafeBytes { buffer in
                guard let base = buffer.baseAddress else { return }
                var written = 0
                while written < buffer.count {
                    let count = Darwin.write(fd, base.advanced(by: written), buffer.count - written)
                    if count < 0 { throw HistoryStoreError.ioFailed(errno) }
                    written += count
                }
            }
            _ = fsync(fd)
            close(fd)
        } catch {
            close(fd)
            throw error
        }
        guard rename(tempURL.path, destination.path) == 0 else { throw HistoryStoreError.ioFailed(errno) }
        moved = true
    }

    private func loadUnlocked() throws -> [HistoryEntry] {
        try assertNotSymlink(directory)
        try assertNotSymlink(fileURL)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let raw = try Data(contentsOf: fileURL)
        guard !raw.isEmpty else { return [] }
        do {
            let document = try JSONDecoder().decode(HistoryDocument.self, from: raw)
            return document.entries
        } catch {
            throw HistoryStoreError.invalidFormat
        }
    }

    private func saveUnlocked(_ entries: [HistoryEntry]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(HistoryDocument(version: 1, entries: entries))
        try writeAtomic(data, to: fileURL, tempPrefix: ".history")
    }

    public func load() throws -> [HistoryEntry] {
        try withFileLock(exclusive: false) {
            try loadUnlocked()
        }
    }

    private static func mergeMetadata(from entry: HistoryEntry, into existing: inout HistoryEntry) {
        existing.createdAt = entry.createdAt
        existing.language = entry.language
        if !entry.sourceApp.isEmpty { existing.sourceApp = entry.sourceApp }
        existing.sourceKind = entry.sourceKind
        existing.register = entry.register
        existing.segments = entry.segments
        existing.changedSpans = entry.changedSpans
        existing.highlightedSentenceHTML = entry.highlightedSentenceHTML
        if let value = entry.draftAssessment, !value.isEmpty { existing.draftAssessment = value }
        if let value = entry.draftReading, !value.isEmpty { existing.draftReading = value }
        if let value = entry.userIntent, !value.isEmpty { existing.userIntent = value }
        if let value = entry.intentDifference, !value.isEmpty { existing.intentDifference = value }
        if let value = entry.explanation, !value.isEmpty { existing.explanation = value }
        if !entry.alternatives.isEmpty { existing.alternatives = entry.alternatives }
    }

    @discardableResult
    public func record(_ entry: HistoryEntry) throws -> HistoryEntry {
        try withFileLock(exclusive: true) {
            var entries = (try? loadUnlocked()) ?? []
            var stored = entry
            if let ignoredIndex = entries.firstIndex(where: {
                $0.cardStatus == .skipped && $0.acceptedText == entry.acceptedText
            }) {
                var existing = entries.remove(at: ignoredIndex)
                existing.originalDraft = entry.originalDraft
                Self.mergeMetadata(from: entry, into: &existing)
                existing.cardStatus = .skipped
                stored = existing
            } else if let pendingIndex = entries.firstIndex(where: {
                $0.cardStatus == .pending && $0.acceptedText == entry.acceptedText
            }) {
                var existing = entries.remove(at: pendingIndex)
                existing.originalDraft = entry.originalDraft
                Self.mergeMetadata(from: entry, into: &existing)
                existing.cardStatus = .pending
                stored = existing
            } else if let createdIndex = entries.firstIndex(where: {
                $0.cardStatus == .created && $0.originalDraft == entry.originalDraft && $0.acceptedText == entry.acceptedText
            }) {
                var existing = entries.remove(at: createdIndex)
                Self.mergeMetadata(from: entry, into: &existing)
                existing.cardStatus = .created
                stored = existing
            }
            entries.insert(stored, at: 0)
            while entries.count > Self.maxEntries {
                if let dropIndex = entries.lastIndex(where: { $0.cardStatus != .pending }) {
                    entries.remove(at: dropIndex)
                } else {
                    entries.removeLast()
                }
            }
            try saveUnlocked(entries)
            return stored
        }
    }

    public func updateStatus(id: String, status: HistoryCardStatus, ankiNoteID: Int64? = nil, note: String? = nil) throws {
        try withFileLock(exclusive: true) {
            var entries = try loadUnlocked()
            guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
            entries[index].cardStatus = status
            if let ankiNoteID { entries[index].ankiNoteID = ankiNoteID }
            if let note { entries[index].note = note }
            if status == .created {
                entries[index].exportedAt = HistoryEntry.isoTimestamp()
            }
            try saveUnlocked(entries)
        }
    }

    public func updateStatus(ids: Set<String>, status: HistoryCardStatus) throws {
        guard !ids.isEmpty else { return }
        try withFileLock(exclusive: true) {
            var entries = try loadUnlocked()
            let now = HistoryEntry.isoTimestamp()
            var changed = false
            for index in entries.indices where ids.contains(entries[index].id) {
                entries[index].cardStatus = status
                if status == .created {
                    entries[index].exportedAt = now
                }
                changed = true
            }
            if changed {
                try saveUnlocked(entries)
            }
        }
    }

    public func remove(id: String) throws {
        try withFileLock(exclusive: true) {
            var entries = try loadUnlocked()
            entries.removeAll { $0.id == id }
            try saveUnlocked(entries)
        }
    }

    public func remove(ids: Set<String>) throws {
        guard !ids.isEmpty else { return }
        try withFileLock(exclusive: true) {
            var entries = try loadUnlocked()
            let before = entries.count
            entries.removeAll { ids.contains($0.id) }
            if entries.count != before {
                try saveUnlocked(entries)
            }
        }
    }

    public func clearAll() throws {
        try withFileLock(exclusive: true) {
            try saveUnlocked([])
        }
    }

    public func pendingCount() -> Int {
        (try? load().reduce(0) { $0 + ($1.cardStatus == .pending ? 1 : 0) }) ?? 0
    }

    public func replaceAll(_ entries: [HistoryEntry]) throws {
        try withFileLock(exclusive: true) {
            var bounded = entries
            if bounded.count > Self.maxEntries {
                bounded = Array(bounded.prefix(Self.maxEntries))
            }
            try saveUnlocked(bounded)
        }
    }

    public func updateAll(from sourceStatus: HistoryCardStatus, to targetStatus: HistoryCardStatus) throws {
        try withFileLock(exclusive: true) {
            var entries = try loadUnlocked()
            let now = HistoryEntry.isoTimestamp()
            var changed = false
            for idx in entries.indices where entries[idx].cardStatus == sourceStatus {
                entries[idx].cardStatus = targetStatus
                if targetStatus == .created {
                    entries[idx].exportedAt = now
                }
                changed = true
            }
            if changed {
                try saveUnlocked(entries)
            }
        }
    }

    public func clear(status: HistoryCardStatus) throws {
        try withFileLock(exclusive: true) {
            var entries = try loadUnlocked()
            let before = entries.count
            entries.removeAll { $0.cardStatus == status }
            if entries.count != before {
                try saveUnlocked(entries)
            }
        }
    }

    /// Writes a self-contained HTML page formatted for Yomitan browser mining:
    /// each target sentence lives in its own isolated `<p class="sentence" lang="...">` node so Shift-hover
    /// captures only the clean sentence (with `<b>` changed-word highlights) and never leaks metadata.
    @discardableResult
    public func writeYomitanReviewHTML(entries: [HistoryEntry]) throws -> URL {
        let html = Self.renderYomitanReviewHTML(entries: entries)
        try withFileLock(exclusive: true) {
            try writeAtomic(Data(html.utf8), to: yomitanHTMLURL, tempPrefix: ".yomitan-review")
        }
        return yomitanHTMLURL
    }

    public static func agentCardInstruction(
        for items: [HistoryEntry],
        cliPath: String,
        historyPath: String
    ) -> String {
        guard !items.isEmpty else { return "" }
        let idsCSV = items.map(\.id).joined(separator: ",")
        let previewLines = items.enumerated().map { idx, entry in
            if entry.originalDraft != entry.acceptedText {
                return "\(idx + 1). [\(entry.id)] \(entry.originalDraft) → \(entry.acceptedText)"
            }
            return "\(idx + 1). [\(entry.id)] \(entry.acceptedText)"
        }.joined(separator: "\n")

        let hasJapanese = items.contains { $0.language == .japanese }
        var strategyBullets = [
            "- 语法 / 搭配 / 介词冠词 / 助词 / 时态体态 / 表达偏差：优先使用现有的问答卡（`Basic` / `问答题`）、填空卡（`Cloze` / `填空题`）或语法/句子模板；正面用语义情境、填空或对比提示引导主动回忆（避免把错句直接放正面死记），背面放 `<b>...</b>` 高亮的地道句与简明错因/规律总结。",
            "- 值得单独记忆的词汇 / 短语 / 惯用表达：匹配我现有的词汇模板或问答/填空模板，填入目标表达、释义、`<b>...</b>` 高亮例句及原句错因对比。",
        ]
        if hasJapanese {
            strategyBullets.append(
                "- （可选 · 仅限日语词条）若某条属于值得按词条记忆的日语词汇/惯用语，且 `anki-info` 中确实装有 `Lapis` 模板，也可用 `add-lapis`（`ExpressionFurigana` 仅用 `漢字[かんじ]` 禁含 `<ruby>`，`SentenceFurigana` 留空，`Is...Card` 最多选一项，`MiscInfo` 写入原句与错因对比）；若用的是其他日语模板，直接按其字段调用 `add-note`。Yomitan API（`127.0.0.1:19633`）为完全可选配置：仅在需要时可尝试 `yomitan-lookup \"<目标词>\" --include-media --tokenize` 补充词典读音/声调/释义/音频；若未配置或未开启（返回 `yomitan_api_unreachable`），直接跳过并自行填写字段，不要中断或要求安装/配置 Yomitan。"
            )
        }
        let strategySection = strategyBullets.joined(separator: "\n   ")

        return """
        我已挑选了以下 \(items.count) 条润色历史，请帮我总结犯错的地方并制成 Anki 卡片：

        \(previewLines)

        步骤：
        1. 运行 `python3 "\(cliPath)" --file "\(historyPath)" list --ids "\(idsCSV)"` 读取完整元数据（语言、原句、原意、偏差、解释等）。
        2. 运行 `python3 "\(cliPath)" --file "\(historyPath)" anki-info` 查看当前 Anki 中已有的全部牌组、卡片模板及字段（`models` 与 `modelFields`），按我实际安装的模板制卡，不要预设固定模板。
        3. 先总结每条的错因，再按语言与复习重点匹配最合适的现有模板，调用 `add-note --id "<id>" --deck "<牌组>" --model "<模板>" --fields-json '{...}' --note "<一句话错因总结>"`：
           \(strategySection)
        4. 如果不确定目标牌组或模板，请先简短列出每条的「错因总结 + 推荐模板 + 牌组」向我确认；若 Anki 未开启，改用 `export-tsv --output "<路径.tsv>" --model "<模板>" --fields-order "<字段1,字段2,...>" --notes-json '[...]'` 按所选模板导出 TSV。
        """
    }

    public static func renderYomitanReviewHTML(
        entries: [HistoryEntry],
        interfaceLanguage: InterfaceLanguage = UIText.language,
        apiToken: String? = nil,
        initialTab: String = "all",
        selectedIDs: [String] = []
    ) -> String {
        let uiLang: String = switch interfaceLanguage.resolved {
        case .chinese: "zh"
        case .japanese: "ja"
        case .english, .system: "en"
        }
        let htmlDocLang = uiLang == "zh" ? "zh-CN" : uiLang
        let isLive = apiToken != nil
        let escapedTokenMeta = apiToken.map { "<meta name=\"nk-api-token\" content=\"\(SuggestionDiff.escapeHTML($0))\">" } ?? ""
        let initialSelectedJSONData = (try? JSONEncoder().encode(selectedIDs)) ?? Data("[]".utf8)
        let initialSelectedJSON = String(data: initialSelectedJSONData, encoding: .utf8) ?? "[]"
        let liveInitialTab: String = switch initialTab.lowercased() {
        case "pending", "created", "skipped": initialTab.lowercased()
        default: "pending"
        }
        let escapedInitialTab = SuggestionDiff.escapeHTML(isLive ? liveInitialTab : initialTab)
        let tabsHTML = isLive
            ? """
              <button type="button" class="tab" role="tab" data-filter="pending" aria-selected="false"><span data-i18n="tabPending">Inbox</span><span class="tab-count" data-count="pending"></span></button>
              <button type="button" class="tab" role="tab" data-filter="created" aria-selected="false"><span data-i18n="tabCreated">Added</span><span class="tab-count" data-count="created"></span></button>
              <button type="button" class="tab" role="tab" data-filter="skipped" aria-selected="false"><span data-i18n="tabSkipped">Ignored</span><span class="tab-count" data-count="skipped"></span></button>
              """
            : """
              <button type="button" class="tab" role="tab" data-filter="pending" aria-selected="false"><span data-i18n="tabPending">Inbox</span><span class="tab-count" data-count="pending"></span></button>
              <button type="button" class="tab" role="tab" data-filter="created" aria-selected="false"><span data-i18n="tabCreated">Added</span><span class="tab-count" data-count="created"></span></button>
              <button type="button" class="tab" role="tab" data-filter="skipped" aria-selected="false"><span data-i18n="tabSkipped">Ignored</span><span class="tab-count" data-count="skipped"></span></button>
              <button type="button" class="tab" role="tab" data-filter="all" aria-selected="false"><span data-i18n="tabAll">All</span><span class="tab-count" data-count="all"></span></button>
              """
        let copyIconSVG = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><rect x=\"5.5\" y=\"5.5\" width=\"7.5\" height=\"7.5\" rx=\"1.6\"/><path d=\"M10.5 5.5V4A1.5 1.5 0 0 0 9 2.5H4A1.5 1.5 0 0 0 2.5 4v5A1.5 1.5 0 0 0 4 10.5h1.5\"/></svg>"
        let checkBtnIconSVG = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"M3.2 8.4 6.4 11.6 12.8 4.8\"/></svg>"
        let ignoreIconSVG = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"M2.2 2.2 13.8 13.8\"/><path d=\"M6.4 6.5a2.1 2.1 0 0 0 3 3\"/><path d=\"M4.1 4.6C2.9 5.5 2 6.8 1.6 8c1 2.8 3.5 4.7 6.4 4.7 1.1 0 2.1-.3 3-.8\"/><path d=\"M6.8 3.4c.4-.1.8-.1 1.2-.1 2.9 0 5.4 1.9 6.4 4.7-.4 1-.9 1.9-1.7 2.7\"/></svg>"
        let restoreIconSVG = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"M5.5 4 2.5 7l3 3\"/><path d=\"M2.8 7H9a3.5 3.5 0 0 1 0 7H7.5\"/></svg>"
        let deleteIconSVG = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"M2.8 4.5h10.4\"/><path d=\"M6 4.5V3.3c0-.5.4-.8.9-.8h2.2c.5 0 .9.3.9.8v1.2\"/><path d=\"M4.2 4.5l.6 8.2c0 .5.4.8.9.8h4.6c.5 0 .9-.3.9-.8l.6-8.2\"/></svg>"
        let checkIcon = "<svg viewBox=\"0 0 12 12\" aria-hidden=\"true\"><path d=\"M2.5 6.3 5 8.8 9.6 3.4\"/></svg>"
        let sparklesIconSVG = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"M8 2.2l1.2 3.3 3.3 1.2-3.3 1.2L8 11.2 6.8 7.9 3.5 6.7l3.3-1.2L8 2.2Z\"/><path d=\"M12.4 10.6l.5 1.4 1.4.5-1.4.5-.5 1.4-.5-1.4-1.4-.5 1.4-.5.5-1.4Z\"/></svg>"
        let chevronDownSVG = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"M4.5 6.2 8 9.8l3.5-3.6\"/></svg>"
        let cleanToggleHTML = isLive
            ? ""
            : "<button type=\"button\" class=\"toggle-btn\" id=\"clean-toggle\" aria-pressed=\"false\" data-i18n=\"cleanView\">Clean View</button>"
        let asideClass = isLive ? "aside" : "aside aside--static"
        let bodyClass = isLive ? "is-live" : "is-static"
        let selectedSet = Set(selectedIDs)

        var rows: [String] = []
        for entry in entries {
            let escapedID = SuggestionDiff.escapeHTML(entry.id)
            let escapedLang = SuggestionDiff.escapeHTML(entry.language.htmlLang)
            let escapedOrig = SuggestionDiff.escapeHTML(entry.originalDraft)
            let escapedPlain = SuggestionDiff.escapeHTML(entry.acceptedText)
            let escapedHTML = SuggestionDiff.escapeHTML(entry.highlightedSentenceHTML)
            let escapedCreatedAt = SuggestionDiff.escapeHTML(entry.createdAt)
            let escapedStatus = SuggestionDiff.escapeHTML(entry.cardStatus.rawValue)
            let resolvedModel: String = {
                let trimmed = entry.ankiModel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !trimmed.isEmpty { return trimmed }
                return entry.ankiNoteID != nil ? "Anki" : ""
            }()
            let escapedModel = SuggestionDiff.escapeHTML(resolvedModel)
            let escapedSourceKind = SuggestionDiff.escapeHTML(entry.sourceKind.rawValue)
            let searchText = [
                entry.acceptedText,
                entry.originalDraft,
                entry.userIntent ?? "",
                entry.intentDifference ?? "",
                entry.draftReading ?? "",
                entry.explanation ?? "",
                entry.note ?? "",
                resolvedModel,
            ].joined(separator: " ").lowercased()
            let escapedSearch = SuggestionDiff.escapeHTML(searchText)
            let sigSource = [
                entry.cardStatus.rawValue,
                entry.acceptedText,
                entry.originalDraft,
                entry.highlightedSentenceHTML,
                entry.userIntent ?? "",
                entry.intentDifference ?? "",
                entry.draftReading ?? "",
                entry.explanation ?? "",
                entry.note ?? "",
                resolvedModel,
                entry.sourceKind.rawValue,
                entry.alternatives.map(\.text).joined(separator: "\u{1E}"),
                entry.createdAt,
            ].joined(separator: "\u{1F}")
            let escapedSig = SuggestionDiff.escapeHTML(sigSource)

            let sentenceBlock = "<p class=\"sentence\" lang=\"\(escapedLang)\">\(entry.highlightedSentenceHTML)</p>"
            let metaBlock: String
            if isLive {
                let conciseNote: String? = {
                    if let explanation = entry.explanation, !explanation.isEmpty { return explanation }
                    if let diff = entry.intentDifference, !diff.isEmpty { return diff }
                    if entry.sourceKind == .intentRewrite, let intent = entry.userIntent, !intent.isEmpty { return intent }
                    return nil
                }()
                var mainRows: [String] = []
                if entry.originalDraft != entry.acceptedText {
                    mainRows.append("<div class=\"meta-row meta-orig\"><span class=\"meta-text\">\(SuggestionDiff.escapeHTML(entry.originalDraft))</span></div>")
                }
                if let conciseNote {
                    mainRows.append("<div class=\"meta-row meta-concise\"><span class=\"meta-text\">\(SuggestionDiff.escapeHTML(conciseNote))</span></div>")
                }
                var detailRows: [String] = []
                if let intent = entry.userIntent, !intent.isEmpty, intent != conciseNote {
                    let v = SuggestionDiff.escapeHTML(intent)
                    detailRows.append("<div class=\"meta-row meta-detail-inline\"><span class=\"meta-text\" data-detail-kind=\"intent\" data-detail-value=\"\(v)\">Intent: \(v)</span></div>")
                }
                if let diff = entry.intentDifference, !diff.isEmpty, diff != conciseNote {
                    let v = SuggestionDiff.escapeHTML(diff)
                    detailRows.append("<div class=\"meta-row meta-detail-inline\"><span class=\"meta-text\" data-detail-kind=\"diff\" data-detail-value=\"\(v)\">Gap: \(v)</span></div>")
                }
                if let reading = entry.draftReading, !reading.isEmpty {
                    let v = SuggestionDiff.escapeHTML(reading)
                    detailRows.append("<div class=\"meta-row meta-detail-inline\"><span class=\"meta-text\" data-detail-kind=\"reading\" data-detail-value=\"\(v)\">Reading: \(v)</span></div>")
                }
                if !entry.alternatives.isEmpty {
                    let v = SuggestionDiff.escapeHTML(entry.alternatives.map(\.text).joined(separator: " / "))
                    detailRows.append("<div class=\"meta-row meta-detail-inline\"><span class=\"meta-text\" data-detail-kind=\"alts\" data-detail-value=\"\(v)\">Alternatives: \(v)</span></div>")
                }
                if let note = entry.note, !note.isEmpty {
                    let v = SuggestionDiff.escapeHTML(note)
                    detailRows.append("<div class=\"meta-row meta-detail-inline\"><span class=\"meta-text\" data-detail-kind=\"note\" data-detail-value=\"\(v)\">Note: \(v)</span></div>")
                }
                if !detailRows.isEmpty {
                    mainRows.append("<div class=\"meta-details\" hidden>\(detailRows.joined())</div>")
                    mainRows.append("<button type=\"button\" class=\"meta-toggle\" data-toggle-details=\"\(escapedID)\" aria-expanded=\"false\" data-i18n=\"details\">Details</button>")
                }
                metaBlock = mainRows.isEmpty ? "" : "<div class=\"meta\">\(mainRows.joined())</div>"
            } else {
                var metaLines: [String] = []
                if entry.originalDraft != entry.acceptedText {
                    metaLines.append("<div class=\"meta-row meta-orig\"><span class=\"meta-label\" data-i18n=\"orig\">Original</span><span class=\"meta-text\">\(SuggestionDiff.escapeHTML(entry.originalDraft))</span></div>")
                }
                if let userIntent = entry.userIntent, !userIntent.isEmpty {
                    metaLines.append("<div class=\"meta-row\"><span class=\"meta-label\" data-i18n=\"intent\">Intent</span><span class=\"meta-text\">\(SuggestionDiff.escapeHTML(userIntent))</span></div>")
                }
                if let diff = entry.intentDifference, !diff.isEmpty {
                    metaLines.append("<div class=\"meta-row\"><span class=\"meta-label\" data-i18n=\"diff\">Gap</span><span class=\"meta-text\">\(SuggestionDiff.escapeHTML(diff))</span></div>")
                } else if let reading = entry.draftReading, !reading.isEmpty {
                    metaLines.append("<div class=\"meta-row\"><span class=\"meta-label\" data-i18n=\"reading\">Reading</span><span class=\"meta-text\">\(SuggestionDiff.escapeHTML(reading))</span></div>")
                }
                if let explanation = entry.explanation, !explanation.isEmpty {
                    metaLines.append("<div class=\"meta-row\"><span class=\"meta-label\" data-i18n=\"note\">Note</span><span class=\"meta-text\">\(SuggestionDiff.escapeHTML(explanation))</span></div>")
                }
                metaBlock = metaLines.isEmpty ? "" : "<div class=\"meta\">\(metaLines.joined())</div>"
            }

            let isSelected = isLive && entry.cardStatus == .pending && selectedSet.contains(entry.id)
            let doneClass = !isLive && entry.cardStatus == .created ? " is-done" : ""
            let selectedClass = isSelected ? " is-selected" : ""
            let isPressed = entry.cardStatus == .created ? "true" : "false"
            let leftControl: String
            if isLive {
                if entry.cardStatus == .pending {
                    leftControl = "<button type=\"button\" class=\"select-btn\" data-select-for=\"\(escapedID)\" aria-pressed=\"\(isSelected ? "true" : "false")\" aria-label=\"Select sentence\">\(checkIcon)</button>"
                } else {
                    leftControl = ""
                }
            } else {
                leftControl = "<button type=\"button\" class=\"done-btn\" data-done-for=\"\(escapedID)\" aria-pressed=\"\(isPressed)\" aria-label=\"Mark as done\">\(checkIcon)</button>"
            }

            let liveActions: String
            if isLive {
                switch entry.cardStatus {
                case .pending:
                    liveActions =
                        "<button type=\"button\" class=\"action-chip ignore-btn\" data-ignore-for=\"\(escapedID)\" title=\"Ignore Sentence\" aria-label=\"Ignore Sentence\">\(ignoreIconSVG)<span class=\"chip-label\" data-i18n=\"ignore\">Ignore</span></button>"
                        + "<button type=\"button\" class=\"action-chip action-chip--accent mark-added-btn\" data-done-for=\"\(escapedID)\" title=\"Mark as Added\" aria-label=\"Mark as Added\">\(checkBtnIconSVG)<span class=\"chip-label\" data-i18n=\"chipAdded\">Added</span></button>"
                        + "<button type=\"button\" class=\"icon-btn copy-btn\" title=\"Copy (⌥-click for <b> HTML)\" aria-label=\"Copy\">\(copyIconSVG)</button>"
                        + "<button type=\"button\" class=\"icon-btn del-btn\" data-delete-for=\"\(escapedID)\" title=\"Delete…\" aria-label=\"Delete…\">\(deleteIconSVG)</button>"
                case .created:
                    liveActions =
                        "<button type=\"button\" class=\"action-chip restore-btn\" data-done-for=\"\(escapedID)\" title=\"Move to Inbox\" aria-label=\"Move to Inbox\">\(restoreIconSVG)<span class=\"chip-label\" data-i18n=\"moveToInbox\">Move to Inbox</span></button>"
                        + "<button type=\"button\" class=\"icon-btn copy-btn\" title=\"Copy (⌥-click for <b> HTML)\" aria-label=\"Copy\">\(copyIconSVG)</button>"
                        + "<button type=\"button\" class=\"icon-btn del-btn\" data-delete-for=\"\(escapedID)\" title=\"Delete…\" aria-label=\"Delete…\">\(deleteIconSVG)</button>"
                case .skipped:
                    liveActions =
                        "<button type=\"button\" class=\"action-chip action-chip--accent ignore-btn\" data-ignore-for=\"\(escapedID)\" title=\"Restore\" aria-label=\"Restore\">\(restoreIconSVG)<span class=\"chip-label\" data-i18n=\"restore\">Restore</span></button>"
                        + "<button type=\"button\" class=\"icon-btn copy-btn\" title=\"Copy (⌥-click for <b> HTML)\" aria-label=\"Copy\">\(copyIconSVG)</button>"
                        + "<button type=\"button\" class=\"icon-btn del-btn\" data-delete-for=\"\(escapedID)\" title=\"Delete…\" aria-label=\"Delete…\">\(deleteIconSVG)</button>"
                }
            } else {
                liveActions = "<button type=\"button\" class=\"icon-btn copy-btn\" title=\"Copy (⌥-click for <b> HTML)\" aria-label=\"Copy\">\(copyIconSVG)</button>"
            }

            rows.append(
                "<article class=\"card\(doneClass)\(selectedClass)\" data-id=\"\(escapedID)\" data-status=\"\(escapedStatus)\" data-source=\"\(escapedSourceKind)\" data-model=\"\(escapedModel)\" data-sig=\"\(escapedSig)\" data-search=\"\(escapedSearch)\" data-orig=\"\(escapedOrig)\" data-plain=\"\(escapedPlain)\" data-html=\"\(escapedHTML)\">"
                + leftControl
                + "<div class=\"main\">\(sentenceBlock)\(metaBlock)</div>"
                + "<div class=\"\(asideClass)\"><time class=\"time\" datetime=\"\(escapedCreatedAt)\">\(escapedCreatedAt)</time><div class=\"actions\">\(liveActions)</div></div>"
                + "</article>"
            )
        }
        let body = rows.joined(separator: "\n")
        let footerHTML = isLive
            ? """
              <footer class="footer" id="sheet-footer">
                <div class="footer-left">
                  <button type="button" class="pill-btn" id="prompt-btn" disabled>
                    \(sparklesIconSVG)
                    <span id="prompt-btn-label">Copy Agent Prompt</span>
                  </button>
                </div>
                <div class="footer-right">
                  <button type="button" class="pill-btn" id="select-all-btn">Select All</button>
                  <div class="manage-wrap">
                    <button type="button" class="pill-btn" id="manage-btn" aria-haspopup="menu" aria-expanded="false">
                      <span data-i18n="manage">Manage</span>
                      \(chevronDownSVG)
                    </button>
                    <div class="menu-popover" id="manage-menu" role="menu" hidden></div>
                  </div>
                </div>
              </footer>
              """
            : ""
        let overlayHTML = isLive
            ? """
              <div class="toast" id="undo-toast" role="status" aria-live="polite" hidden>
                <span id="undo-label"></span>
                <span class="toast-dot">·</span>
                <button type="button" class="toast-btn" id="undo-btn" data-i18n="undo">Undo</button>
              </div>
              <div class="menu-popover context-popover" id="row-context-menu" role="menu" hidden>
                <button type="button" class="menu-item" role="menuitem" data-ctx-action="copySentence" data-i18n="copySentence">Copy Sentence</button>
                <button type="button" class="menu-item" role="menuitem" data-ctx-action="copyOriginal" data-i18n="copyOriginal">Copy Original</button>
                <div class="menu-sep"></div>
                <button type="button" class="menu-item is-danger" role="menuitem" data-ctx-action="delete" data-i18n="deleteEllipsis">Delete…</button>
              </div>
              <div class="modal-backdrop" id="confirm-modal" hidden>
                <div class="modal-card" role="dialog" aria-modal="true" aria-labelledby="modal-title" aria-describedby="modal-message" tabindex="-1">
                  <h2 class="modal-title" id="modal-title"></h2>
                  <p class="modal-preview" id="modal-preview" hidden></p>
                  <p class="modal-message" id="modal-message"></p>
                  <div class="modal-actions">
                    <button type="button" class="modal-btn" id="modal-cancel" data-i18n="cancel">Cancel</button>
                    <button type="button" class="modal-btn modal-btn-danger" id="modal-confirm"></button>
                  </div>
                </div>
              </div>
              """
            : ""
        return """
        <!doctype html>
        <html lang="\(htmlDocLang)" data-ui-lang="\(uiLang)" data-initial-tab="\(escapedInitialTab)">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        \(escapedTokenMeta)
        <title>NaturalKana — Rewrite History</title>
        <style>
        :root {
          color-scheme: light dark;
          --bg: #f6f7f9;
          --sheet: #ffffff;
          --sheet-border: rgba(15, 23, 42, 0.08);
          --sheet-shadow: 0 1px 2px rgba(15, 23, 42, 0.04), 0 8px 24px rgba(15, 23, 42, 0.04);
          --hairline: rgba(15, 23, 42, 0.07);
          --ink: #111827;
          --ink-2: #4b5563;
          --ink-3: #6b7280;
          --ink-4: #9ca3af;
          --hover: #f7f8fa;
          --selected-bg: rgba(10, 102, 255, 0.055);
          --selected-hover: rgba(10, 102, 255, 0.085);
          --control: rgba(15, 23, 42, 0.05);
          --control-border: rgba(15, 23, 42, 0.10);
          --control-hover: rgba(15, 23, 42, 0.085);
          --accent: #0a66ff;
          --accent-soft: rgba(10, 102, 255, 0.11);
          --accent-soft-hover: rgba(10, 102, 255, 0.16);
          --accent-border: rgba(10, 102, 255, 0.22);
          --done: #16a34a;
          --done-border: rgba(15, 23, 42, 0.22);
          --danger: #dc2626;
          --danger-hover: rgba(220, 38, 38, 0.10);
          --danger-border: rgba(220, 38, 38, 0.22);
          --chip-bg: #ffffff;
          --popover: #ffffff;
          --popover-border: rgba(15, 23, 42, 0.12);
          --popover-shadow: 0 12px 32px rgba(15, 23, 42, 0.14), 0 2px 6px rgba(15, 23, 42, 0.06);
          --backdrop: rgba(15, 23, 42, 0.34);
          --font: "Hiragino Sans", "Hiragino Kaku Gothic ProN", "PingFang SC", -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --bg: #121316;
            --sheet: #1a1c20;
            --sheet-border: rgba(255, 255, 255, 0.08);
            --sheet-shadow: 0 1px 2px rgba(0, 0, 0, 0.24), 0 12px 32px rgba(0, 0, 0, 0.28);
            --hairline: rgba(255, 255, 255, 0.07);
            --ink: #f3f4f6;
            --ink-2: #b6bcc6;
            --ink-3: #8b93a1;
            --ink-4: #68707d;
            --hover: #212429;
            --selected-bg: rgba(88, 166, 255, 0.10);
            --selected-hover: rgba(88, 166, 255, 0.145);
            --control: rgba(255, 255, 255, 0.065);
            --control-border: rgba(255, 255, 255, 0.12);
            --control-hover: rgba(255, 255, 255, 0.11);
            --accent: #58a6ff;
            --accent-soft: rgba(88, 166, 255, 0.15);
            --accent-soft-hover: rgba(88, 166, 255, 0.22);
            --accent-border: rgba(88, 166, 255, 0.28);
            --done: #3fb950;
            --done-border: rgba(255, 255, 255, 0.26);
            --danger: #f87171;
            --danger-hover: rgba(248, 113, 113, 0.14);
            --danger-border: rgba(248, 113, 113, 0.30);
            --chip-bg: #262930;
            --popover: #24272d;
            --popover-border: rgba(255, 255, 255, 0.14);
            --popover-shadow: 0 16px 40px rgba(0, 0, 0, 0.48), 0 2px 8px rgba(0, 0, 0, 0.28);
            --backdrop: rgba(0, 0, 0, 0.54);
          }
        }
        * { box-sizing: border-box; }
        body {
          margin: 0;
          padding: 36px 20px 84px;
          background: var(--bg);
          color: var(--ink);
          font-family: var(--font);
          -webkit-font-smoothing: antialiased;
          line-height: 1.5;
        }
        .wrap { max-width: 820px; margin: 0 auto; }
        .brand {
          display: flex;
          align-items: center;
          gap: 12px;
          margin-bottom: 18px;
          padding: 0 4px;
        }
        .brand-mark {
          width: 34px;
          height: 34px;
          border-radius: 10px;
          background: linear-gradient(145deg, #6366f1, #4f46e5);
          display: flex;
          align-items: center;
          justify-content: center;
          flex-shrink: 0;
          box-shadow: 0 3px 10px rgba(79, 70, 229, 0.24);
        }
        .brand-mark svg { width: 20px; height: 20px; }
        .brand-copy { min-width: 0; flex: 1; }
        .brand h1 {
          margin: 0;
          font-size: 17px;
          font-weight: 600;
          letter-spacing: -0.015em;
          line-height: 1.25;
        }
        .brand .lead {
          margin: 2px 0 0;
          font-size: 12.5px;
          color: var(--ink-3);
        }
        .brand kbd {
          display: inline-block;
          padding: 0 5px;
          font-family: inherit;
          font-size: 11px;
          font-weight: 500;
          color: var(--ink-2);
          background: var(--sheet);
          border: 1px solid var(--sheet-border);
          border-radius: 5px;
          line-height: 1.45;
          vertical-align: 1px;
        }
        .sheet {
          background: var(--sheet);
          border: 1px solid var(--sheet-border);
          border-radius: 14px;
          box-shadow: var(--sheet-shadow);
          overflow: visible;
        }
        .toolbar {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 12px;
          height: 46px;
          padding: 0 18px 0 22px;
          border-bottom: 1px solid var(--hairline);
          border-radius: 14px 14px 0 0;
        }
        .tabs {
          display: flex;
          align-items: stretch;
          gap: 18px;
          height: 100%;
          overflow-x: auto;
          scrollbar-width: none;
        }
        .tabs::-webkit-scrollbar { display: none; }
        .tab {
          position: relative;
          display: inline-flex;
          align-items: center;
          gap: 5px;
          border: 0;
          background: transparent;
          color: var(--ink-3);
          font-family: inherit;
          font-size: 13px;
          font-weight: 450;
          padding: 0;
          cursor: pointer;
          white-space: nowrap;
          transition: color 0.14s ease;
        }
        .tab:hover { color: var(--ink); }
        .tab.active { color: var(--ink); font-weight: 600; }
        .tab.active::after {
          content: "";
          position: absolute;
          left: 0;
          right: 0;
          bottom: 0;
          height: 2px;
          border-radius: 2px;
          background: var(--accent);
        }
        .tab-count {
          font-size: 11px;
          font-weight: 600;
          font-variant-numeric: tabular-nums;
          color: var(--ink-4);
        }
        .tab.active .tab-count { color: var(--accent); }
        .tools {
          display: flex;
          align-items: center;
          gap: 8px;
          flex-shrink: 0;
        }
        .toggle-btn {
          border: 0;
          background: var(--control);
          color: var(--ink-2);
          font-family: inherit;
          font-size: 12px;
          font-weight: 500;
          height: 26px;
          padding: 0 10px;
          border-radius: 7px;
          cursor: pointer;
          white-space: nowrap;
          transition: background 0.14s ease, color 0.14s ease;
        }
        .toggle-btn:hover { background: var(--control-hover); color: var(--ink); }
        .toggle-btn[aria-pressed="true"] {
          background: var(--accent-soft);
          color: var(--accent);
        }
        .search {
          position: relative;
          display: flex;
          align-items: center;
          width: 162px;
          max-width: 34vw;
        }
        .search svg {
          position: absolute;
          left: 9px;
          width: 13px;
          height: 13px;
          color: var(--ink-4);
          pointer-events: none;
        }
        .search input {
          width: 100%;
          height: 26px;
          border: 0;
          outline: none;
          border-radius: 7px;
          background: var(--control);
          color: var(--ink);
          font-family: inherit;
          font-size: 12.5px;
          padding: 0 26px 0 28px;
          transition: background 0.14s ease, box-shadow 0.14s ease;
        }
        .search input[type="search"]::-webkit-search-cancel-button {
          -webkit-appearance: none;
          display: none;
        }
        .search-clear {
          position: absolute;
          right: 6px;
          width: 16px;
          height: 16px;
          padding: 0;
          border: 0;
          background: transparent;
          color: var(--ink-4);
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
        }
        .search-clear[hidden] { display: none; }
        .search-clear:hover { color: var(--ink-2); }
        .search-clear svg {
          position: static;
          width: 13.5px;
          height: 13.5px;
          color: inherit;
          pointer-events: auto;
        }
        .search input::placeholder { color: var(--ink-4); }
        .search input:focus {
          background: var(--sheet);
          box-shadow: 0 0 0 1.5px var(--accent);
        }
        .list {
          display: flex;
          flex-direction: column;
          min-height: 140px;
        }
        body.is-live .list { padding: 5px 6px; }
        body.is-static .list .card:last-of-type { border-radius: 0 0 14px 14px; }
        .card {
          position: relative;
          display: flex;
          align-items: flex-start;
          gap: 14px;
          padding: 16px 18px 15px 20px;
          transition: background 0.14s ease, opacity 0.18s ease;
        }
        body.is-live .card {
          border-radius: 8px;
          padding: 12px 14px;
          gap: 12px;
        }
        body.is-live .card[data-status="pending"],
        body.is-live .card.has-details { cursor: pointer; }
        .card + .card::before {
          content: "";
          position: absolute;
          top: 0;
          left: 20px;
          right: 18px;
          height: 1px;
          background: var(--hairline);
        }
        body.is-live .card + .card::before {
          left: 14px;
          right: 14px;
        }
        body.is-static .card + .card::before {
          left: 54px;
        }
        body.is-live .card[data-status="pending"] + .card[data-status="pending"]::before {
          left: 42px;
        }
        body.is-live .card.is-first-visible::before,
        body.is-live .card:hover::before,
        body.is-live .card.is-hovered::before,
        body.is-live .card.is-selected::before,
        body.is-live .card:hover + .card::before,
        body.is-live .card.is-hovered + .card::before,
        body.is-live .card.is-selected + .card::before {
          opacity: 0;
        }
        .card:hover,
        .card.is-hovered { background: var(--hover); }
        .card.is-selected { background: var(--selected-bg); }
        .card.is-selected:hover,
        .card.is-selected.is-hovered { background: var(--selected-hover); }
        .card[hidden] { display: none; }
        .select-btn,
        .done-btn {
          width: 20px;
          height: 20px;
          margin-top: 6px;
          padding: 0;
          flex-shrink: 0;
          border-radius: 50%;
          border: 1.5px solid var(--done-border);
          background: transparent;
          color: transparent;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
          transition: border-color 0.14s ease, background 0.14s ease, color 0.14s ease;
        }
        body.is-live .select-btn {
          width: 16px;
          height: 16px;
          margin-top: 4px;
        }
        .select-btn svg,
        .done-btn svg {
          width: 11px;
          height: 11px;
          fill: none;
          stroke: currentColor;
          stroke-width: 2.2;
          stroke-linecap: round;
          stroke-linejoin: round;
        }
        body.is-live .select-btn svg { width: 10px; height: 10px; }
        .card:hover .select-btn,
        .card:hover .done-btn { border-color: var(--ink-3); }
        .card.is-selected .select-btn {
          border-color: var(--accent);
          background: var(--accent);
          color: #ffffff;
        }
        body.is-static .card.is-done { opacity: 0.46; }
        body.is-static .card.is-done .done-btn {
          border-color: var(--done);
          background: var(--done);
          color: #ffffff;
        }
        .main { flex: 1; min-width: 0; }
        .sentence {
          margin: 0;
          padding-right: 0;
          font-size: 19px;
          font-weight: 450;
          line-height: 1.66;
          letter-spacing: -0.005em;
          color: var(--ink);
          word-break: break-word;
        }
        body.is-live .sentence {
          font-size: 15.5px;
          line-height: 1.6;
        }
        .sentence b {
          color: var(--accent);
          font-weight: 600;
          background: none;
          padding: 0;
        }
        .meta {
          margin-top: 6px;
          display: grid;
          gap: 3.5px;
        }
        body.is-live .meta {
          margin-top: 4px;
          gap: 3px;
        }
        body.clean-mode .meta { display: none; }
        .meta-row {
          display: flex;
          align-items: baseline;
          gap: 8px;
          font-size: 12.5px;
          line-height: 1.55;
          color: var(--ink-3);
        }
        body.is-live .meta-row {
          font-size: 12px;
          line-height: 1.5;
          color: var(--ink-3);
        }
        .meta-orig { font-size: 13.5px; color: var(--ink-2); }
        body.is-live .meta-orig { font-size: 13px; color: var(--ink-2); }
        .meta-concise .meta-text {
          display: -webkit-box;
          -webkit-line-clamp: 3;
          -webkit-box-orient: vertical;
          overflow: hidden;
        }
        .card.is-expanded .meta-concise .meta-text {
          display: block;
          -webkit-line-clamp: unset;
        }
        .meta-details {
          display: grid;
          gap: 3px;
          margin-top: 2px;
        }
        .meta-details[hidden] { display: none; }
        .meta-label {
          flex-shrink: 0;
          font-size: 11px;
          font-weight: 500;
          color: var(--ink-4);
          min-width: 34px;
        }
        html[data-ui-lang="en"] .meta-label { min-width: 66px; }
        .meta-text { min-width: 0; word-break: break-word; }
        .meta-toggle {
          justify-self: start;
          margin-top: 2px;
          padding: 0;
          border: 0;
          background: transparent;
          color: var(--accent);
          opacity: 0.88;
          font-family: inherit;
          font-size: 11.5px;
          font-weight: 500;
          cursor: pointer;
        }
        .meta-toggle:hover { opacity: 1; text-decoration: underline; }
        .aside {
          position: relative;
          flex-shrink: 0;
          min-width: 124px;
          height: 24px;
          margin-top: 1px;
          display: flex;
          align-items: center;
          justify-content: flex-end;
        }
        body.is-live .card[data-status="pending"] .aside { min-width: 218px; }
        body.is-live .card[data-status="created"] .aside { min-width: 182px; }
        body.is-live .card[data-status="skipped"] .aside { min-width: 150px; }
        .aside--static { min-width: 56px; height: 28px; }
        .time {
          font-size: 11.5px;
          color: var(--ink-4);
          font-variant-numeric: tabular-nums;
          white-space: nowrap;
          transition: opacity 0.12s ease;
        }
        .actions {
          position: absolute;
          right: 0;
          top: 0;
          height: 24px;
          display: inline-flex;
          align-items: center;
          gap: 5px;
          opacity: 0;
          pointer-events: none;
          transition: opacity 0.12s ease;
        }
        .aside--static .actions { height: 28px; gap: 3px; }
        .action-chip {
          height: 24px;
          padding: 0 8.5px;
          border-radius: 999px;
          border: 1px solid var(--control-border);
          background: var(--chip-bg);
          color: var(--ink-2);
          font-family: inherit;
          font-size: 11.5px;
          font-weight: 500;
          display: inline-flex;
          align-items: center;
          gap: 4px;
          cursor: pointer;
          white-space: nowrap;
          transition: background 0.12s ease, border-color 0.12s ease, color 0.12s ease;
        }
        .action-chip svg {
          width: 11.5px;
          height: 11.5px;
          fill: none;
          stroke: currentColor;
          stroke-width: 1.8;
          stroke-linecap: round;
          stroke-linejoin: round;
          flex-shrink: 0;
        }
        .action-chip:hover { background: var(--control-hover); color: var(--ink); }
        .action-chip--accent { color: var(--accent); }
        .action-chip--accent:hover {
          background: var(--accent-soft);
          border-color: var(--accent-border);
          color: var(--accent);
        }
        .icon-btn {
          width: 28px;
          height: 28px;
          padding: 0;
          border: 0;
          border-radius: 7px;
          background: transparent;
          color: var(--ink-3);
          display: inline-flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
          transition: background 0.12s ease, border-color 0.12s ease, color 0.12s ease;
        }
        body.is-live .icon-btn {
          width: 26px;
          height: 24px;
          border-radius: 999px;
          border: 1px solid var(--control-border);
          background: var(--chip-bg);
          color: var(--ink-2);
        }
        .icon-btn svg {
          width: 15px;
          height: 15px;
          fill: none;
          stroke: currentColor;
          stroke-width: 1.65;
          stroke-linecap: round;
          stroke-linejoin: round;
        }
        body.is-live .icon-btn svg {
          width: 12.5px;
          height: 12.5px;
        }
        .icon-btn:hover { background: var(--control-hover); color: var(--ink); }
        body.is-live .del-btn:hover,
        .del-btn:hover {
          background: var(--danger-hover);
          border-color: var(--danger-border);
          color: var(--danger);
        }
        .copy-btn.copied { color: var(--done); }
        .card:hover .time,
        .card:focus-within .time,
        .card.is-hovered .time { opacity: 0; }
        .card:hover .actions,
        .card:focus-within .actions,
        .card.is-hovered .actions { opacity: 1; pointer-events: auto; }
        .empty {
          padding: 52px 24px;
          display: flex;
          flex-direction: column;
          align-items: center;
          text-align: center;
          gap: 7px;
          color: var(--ink-3);
        }
        .empty[hidden] { display: none; }
        .empty-icon {
          width: 28px;
          height: 28px;
          color: var(--ink-4);
          opacity: 0.75;
          margin-bottom: 2px;
        }
        .empty-icon svg {
          width: 100%;
          height: 100%;
          fill: none;
          stroke: currentColor;
          stroke-width: 1.4;
          stroke-linecap: round;
          stroke-linejoin: round;
        }
        .empty-title {
          margin: 0;
          font-size: 13.5px;
          font-weight: 550;
          color: var(--ink-2);
        }
        .empty-sub {
          margin: 0;
          max-width: 380px;
          font-size: 12px;
          color: var(--ink-4);
          line-height: 1.5;
        }
        .jump-wrap {
          margin-top: 8px;
          display: flex;
          flex-direction: column;
          align-items: center;
          gap: 6px;
        }
        .jump-wrap[hidden] { display: none; }
        .jump-label { font-size: 11.5px; color: var(--ink-4); }
        .jump-pills {
          display: flex;
          flex-wrap: wrap;
          justify-content: center;
          gap: 6px;
        }
        .jump-pill {
          border: 0;
          background: var(--control);
          color: var(--ink-2);
          font-family: inherit;
          font-size: 12px;
          font-weight: 500;
          padding: 4px 10px;
          border-radius: 999px;
          cursor: pointer;
          display: inline-flex;
          align-items: center;
          gap: 5px;
          transition: background 0.12s ease, color 0.12s ease;
        }
        .jump-pill:hover { background: var(--control-hover); color: var(--ink); }
        .jump-pill-count { color: var(--accent); font-weight: 600; font-variant-numeric: tabular-nums; }
        .footer {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 10px;
          padding: 10px 18px;
          border-top: 1px solid var(--hairline);
          border-radius: 0 0 14px 14px;
        }
        .footer-left,
        .footer-right {
          display: flex;
          align-items: center;
          gap: 6px;
          flex-wrap: wrap;
        }
        .pill-btn {
          height: 28px;
          padding: 0 11px;
          border-radius: 999px;
          border: 1px solid var(--control-border);
          background: var(--control);
          color: var(--ink-2);
          font-family: inherit;
          font-size: 12px;
          font-weight: 500;
          display: inline-flex;
          align-items: center;
          gap: 5px;
          cursor: pointer;
          white-space: nowrap;
          transition: background 0.12s ease, border-color 0.12s ease, color 0.12s ease, opacity 0.12s ease;
        }
        .pill-btn svg {
          width: 13px;
          height: 13px;
          fill: none;
          stroke: currentColor;
          stroke-width: 1.7;
          stroke-linecap: round;
          stroke-linejoin: round;
          flex-shrink: 0;
        }
        .pill-btn[hidden] { display: none; }
        .pill-btn:hover:not(:disabled) { background: var(--control-hover); color: var(--ink); }
        .pill-btn:disabled { opacity: 0.40; cursor: default; }
        .pill-primary {
          background: var(--accent-soft);
          border-color: var(--accent-border);
          color: var(--accent);
        }
        .pill-primary:hover:not(:disabled) { background: var(--accent-soft-hover); color: var(--accent); }
        .pill-primary.is-copied svg { color: var(--done); }
        .manage-wrap { position: relative; }
        .menu-popover {
          position: absolute;
          bottom: calc(100% + 7px);
          right: 0;
          min-width: 224px;
          padding: 5px;
          border-radius: 10px;
          background: var(--popover);
          border: 1px solid var(--popover-border);
          box-shadow: var(--popover-shadow);
          z-index: 40;
          display: flex;
          flex-direction: column;
          gap: 1px;
        }
        .menu-popover[hidden] { display: none; }
        .context-popover {
          position: fixed;
          bottom: auto;
          right: auto;
          min-width: 176px;
          z-index: 70;
        }
        .menu-item {
          width: 100%;
          border: 0;
          border-radius: 6px;
          background: transparent;
          color: var(--ink);
          font-family: inherit;
          font-size: 12.5px;
          text-align: left;
          padding: 6px 10px;
          cursor: pointer;
          white-space: nowrap;
        }
        .menu-item:hover:not(:disabled) { background: var(--control-hover); }
        .menu-item:disabled { color: var(--ink-4); cursor: default; }
        .menu-item.is-danger { color: var(--danger); }
        .menu-item.is-danger:disabled { color: var(--ink-4); }
        .menu-item.is-danger:hover:not(:disabled) { background: var(--danger-hover); }
        .menu-sep {
          height: 1px;
          margin: 4px 6px;
          background: var(--hairline);
        }
        .toast {
          position: fixed;
          left: 50%;
          bottom: 22px;
          transform: translateX(-50%);
          z-index: 60;
          display: inline-flex;
          align-items: center;
          gap: 8px;
          padding: 7px 14px;
          border-radius: 999px;
          background: var(--popover);
          border: 1px solid var(--popover-border);
          box-shadow: var(--popover-shadow);
          font-size: 12.5px;
          color: var(--ink);
          white-space: nowrap;
        }
        .toast[hidden] { display: none; }
        .toast-dot { color: var(--ink-4); }
        .toast-btn {
          border: 0;
          background: transparent;
          color: var(--accent);
          font-family: inherit;
          font-size: 12.5px;
          font-weight: 600;
          padding: 0;
          cursor: pointer;
        }
        .toast-btn:hover { text-decoration: underline; }
        .modal-backdrop {
          position: fixed;
          inset: 0;
          z-index: 80;
          background: var(--backdrop);
          -webkit-backdrop-filter: blur(4px);
          backdrop-filter: blur(4px);
          display: flex;
          align-items: center;
          justify-content: center;
          padding: 20px;
        }
        .modal-backdrop[hidden] { display: none; }
        .modal-card {
          width: 100%;
          max-width: 400px;
          padding: 20px 20px 16px;
          border-radius: 14px;
          background: var(--popover);
          border: 1px solid var(--popover-border);
          box-shadow: var(--popover-shadow);
          outline: none;
        }
        .modal-title {
          margin: 0;
          font-size: 15px;
          font-weight: 600;
          color: var(--ink);
          line-height: 1.35;
        }
        .modal-preview {
          margin: 10px 0 0;
          padding: 8px 10px;
          border-radius: 8px;
          background: var(--control);
          color: var(--ink-2);
          font-size: 13px;
          line-height: 1.5;
          word-break: break-word;
        }
        .modal-preview[hidden] { display: none; }
        .modal-message {
          margin: 9px 0 0;
          font-size: 12.5px;
          color: var(--ink-3);
          line-height: 1.5;
        }
        .modal-actions {
          margin-top: 18px;
          display: flex;
          justify-content: flex-end;
          gap: 8px;
        }
        .modal-btn {
          height: 30px;
          padding: 0 14px;
          border-radius: 8px;
          border: 1px solid var(--control-border);
          background: var(--control);
          color: var(--ink);
          font-family: inherit;
          font-size: 12.5px;
          font-weight: 500;
          cursor: pointer;
        }
        .modal-btn:hover { background: var(--control-hover); }
        .modal-btn-danger {
          border-color: var(--danger);
          background: var(--danger);
          color: #ffffff;
        }
        .modal-btn-danger:hover { filter: brightness(0.93); background: var(--danger); }
        @media (max-width: 720px) {
          body { padding: 18px 12px 68px; }
          .toolbar { height: auto; flex-wrap: wrap; padding: 10px 14px; gap: 10px; }
          .tabs { height: 30px; gap: 16px; }
          .tab.active::after { bottom: -10px; }
          .tools { width: 100%; }
          .search { flex: 1; max-width: none; }
          .card { flex-wrap: wrap; gap: 8px 12px; }
          .aside {
            width: 100%;
            min-width: 0 !important;
            padding-left: 0;
            justify-content: space-between;
            margin-top: 2px;
          }
          body.is-static .aside { padding-left: 34px; }
          body.is-live .card[data-status="pending"] .aside { padding-left: 28px; }
          .actions { position: static; opacity: 1; pointer-events: auto; }
          .card:hover .time,
          .card:focus-within .time,
          .card.is-hovered .time { opacity: 1; }
          .footer { flex-wrap: wrap; padding: 10px 14px; }
        }
        </style>
        </head>
        <body class="\(bodyClass)">
        <div class="wrap">
          <header class="brand">
            <div class="brand-mark" aria-hidden="true">
              <svg viewBox="0 0 24 24" fill="none">
                <path d="M5 7.5A2.5 2.5 0 0 1 7.5 5h9A2.5 2.5 0 0 1 19 7.5v6a2.5 2.5 0 0 1-2.5 2.5H11l-4 3v-3H7.5A2.5 2.5 0 0 1 5 13.5v-6Z" fill="#fff"/>
                <rect x="8.5" y="8.8" width="7" height="1.8" rx="0.9" fill="#4f46e5"/>
                <rect x="8.5" y="12.1" width="4.5" height="1.8" rx="0.9" fill="#4f46e5"/>
              </svg>
            </div>
            <div class="brand-copy">
              <h1 data-i18n="title">Rewrite History</h1>
              <p class="lead" data-i18n-html="lead">Hold <kbd>Shift</kbd> on any phrase to look up with Yomitan.</p>
            </div>
          </header>
          <main class="sheet">
            <div class="toolbar">
              <nav class="tabs" role="tablist" aria-label="Filter">
                \(tabsHTML)
              </nav>
              <div class="tools">
                \(cleanToggleHTML)
                <label class="search">
                  <svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><circle cx="7" cy="7" r="4.5"/><path d="m10.5 10.5 3 3"/></svg>
                  <input id="search-input" type="search" placeholder="Search" autocomplete="off">
                  <button type="button" class="search-clear" id="search-clear" hidden aria-label="Clear search">
                    <svg viewBox="0 0 16 16" aria-hidden="true"><circle cx="8" cy="8" r="6.5" fill="currentColor"/><path d="M5.8 5.8 10.2 10.2M10.2 5.8 5.8 10.2" stroke="var(--sheet)" stroke-width="1.5" stroke-linecap="round"/></svg>
                  </button>
                </label>
              </div>
            </div>
            <div class="list" id="card-list">
              \(body)
              <div class="empty" id="empty-state" hidden>
                <div class="empty-icon" id="empty-icon" aria-hidden="true"></div>
                <p class="empty-title" id="empty-title"></p>
                <p class="empty-sub" id="empty-sub"></p>
                <div class="jump-wrap" id="other-tab-matches" hidden>
                  <span class="jump-label" data-i18n="otherTabMatches">Matches in other tabs:</span>
                  <div class="jump-pills" id="other-tab-pills"></div>
                </div>
              </div>
            </div>
            \(footerHTML)
          </main>
        </div>
        \(overlayHTML)
        <script>
        (() => {
          const DONE_KEY = "nk_yomitan_done";
          const CLEAN_KEY = "nk_yomitan_clean";
          const tokenMeta = document.querySelector('meta[name="nk-api-token"]');
          const API_TOKEN = tokenMeta ? (tokenMeta.getAttribute("content") || "") : "";
          const IS_LIVE = Boolean(API_TOKEN);
          const SELECTED_IDS = new Set(\(initialSelectedJSON));
          const EXPANDED_IDS = new Set();

          const CHECK_ICON = '<svg viewBox="0 0 12 12" aria-hidden="true"><path d="M2.5 6.3 5 8.8 9.6 3.4"/></svg>';
          const COPY_ICON = '<svg viewBox="0 0 16 16" aria-hidden="true"><rect x="5.5" y="5.5" width="7.5" height="7.5" rx="1.6"/><path d="M10.5 5.5V4A1.5 1.5 0 0 0 9 2.5H4A1.5 1.5 0 0 0 2.5 4v5A1.5 1.5 0 0 0 4 10.5h1.5"/></svg>';
          const CHECK_BTN_ICON = '<svg viewBox="0 0 16 16" aria-hidden="true"><path d="M3.2 8.4 6.4 11.6 12.8 4.8"/></svg>';
          const SPARKLES_ICON = '<svg viewBox="0 0 16 16" aria-hidden="true"><path d="M8 2.2l1.2 3.3 3.3 1.2-3.3 1.2L8 11.2 6.8 7.9 3.5 6.7l3.3-1.2L8 2.2Z"/><path d="M12.4 10.6l.5 1.4 1.4.5-1.4.5-.5 1.4-.5-1.4-1.4-.5 1.4-.5.5-1.4Z"/></svg>';
          const IGNORE_ICON = '<svg viewBox="0 0 16 16" aria-hidden="true"><path d="M2.2 2.2 13.8 13.8"/><path d="M6.4 6.5a2.1 2.1 0 0 0 3 3"/><path d="M4.1 4.6C2.9 5.5 2 6.8 1.6 8c1 2.8 3.5 4.7 6.4 4.7 1.1 0 2.1-.3 3-.8"/><path d="M6.8 3.4c.4-.1.8-.1 1.2-.1 2.9 0 5.4 1.9 6.4 4.7-.4 1-.9 1.9-1.7 2.7"/></svg>';
          const RESTORE_ICON = '<svg viewBox="0 0 16 16" aria-hidden="true"><path d="M5.5 4 2.5 7l3 3"/><path d="M2.8 7H9a3.5 3.5 0 0 1 0 7H7.5"/></svg>';
          const DELETE_ICON = '<svg viewBox="0 0 16 16" aria-hidden="true"><path d="M2.8 4.5h10.4"/><path d="M6 4.5V3.3c0-.5.4-.8.9-.8h2.2c.5 0 .9.3.9.8v1.2"/><path d="M4.2 4.5l.6 8.2c0 .5.4.8.9.8h4.6c.5 0 .9-.3.9-.8l.6-8.2"/></svg>';
          const EMPTY_ICONS = {
            pending: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M8.5 12.4l2.4 2.4 4.8-5.2"/></svg>',
            created: '<svg viewBox="0 0 24 24"><rect x="4" y="8" width="16" height="12" rx="2"/><path d="M7 5h10M9 2.5h6"/></svg>',
            skipped: IGNORE_ICON,
            all: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M8.5 12.4l2.4 2.4 4.8-5.2"/></svg>',
            search: '<svg viewBox="0 0 24 24"><circle cx="11" cy="11" r="7"/><path d="m20 20-3.8-3.8"/></svg>'
          };

          const I18N = {
            zh: {
              title: "润色历史",
              lead: '与桌面端实时同步 · 按住 <kbd>Shift</kbd> 悬停词句可配合 Yomitan 查词',
              tabPending: "待挑选",
              tabCreated: "已制卡",
              tabSkipped: "已忽略",
              tabAll: "全部",
              cleanView: "仅看例句",
              search: "搜索历史…",
              clearSearch: "清除搜索",
              orig: "原句",
              intent: "原意",
              diff: "偏差",
              reading: "原句理解",
              alts: "备选",
              note: "说明",
              fmtIntent: (v) => `原意：${v}`,
              fmtDiff: (v) => `偏差：${v}`,
              fmtReading: (v) => `原句理解：${v}`,
              fmtAlts: (v) => `备选：${v}`,
              fmtNote: (v) => `说明：${v}`,
              details: "更多详情",
              hide: "收起",
              selectSentence: "选择此句",
              deselectSentence: "取消选择此句",
              selectAll: "全选",
              deselectAll: "取消选择",
              copy: "复制",
              copySentence: "复制句子",
              copyOriginal: "复制原句",
              copied: "已复制",
              copiedCount: (n) => `已复制 (${n})`,
              copyTitle: "复制采纳句（按住 ⌥ 复制 <b> 高亮 HTML）",
              copyPrompt: "复制制卡指令",
              copyPromptCount: (n) => `复制制卡指令 (${n})`,
              copyPromptHelp: "请先勾选需要制卡的句子",
              ignore: "忽略",
              ignoreHelp: "忽略此句",
              chipAdded: "已制卡",
              markAdded: "标记为已制卡",
              moveToInbox: "移回待挑选",
              restore: "取消忽略",
              deleteEllipsis: "删除…",
              delete: "删除",
              manage: "整理",
              markSelectedAdded: "将所选标为已制卡",
              markSelectedAddedCount: (n) => `将所选标为已制卡 (${n})`,
              markSelectedIgnored: "将所选标为已忽略",
              markSelectedIgnoredCount: (n) => `将所选标为已忽略 (${n})`,
              deleteSelectedEllipsis: "删除所选…",
              deleteSelectedEllipsisCount: (n) => `删除所选 (${n})…`,
              deleteSelectedCount: (n) => `删除所选 (${n})`,
              clearAdded: "清空已制卡",
              clearAddedEllipsis: "清空已制卡…",
              clearIgnored: "清空已忽略",
              clearIgnoredEllipsis: "清空已忽略…",
              clearAll: "清空全部历史",
              clearAllEllipsis: "清空全部历史…",
              cancel: "取消",
              undo: "撤销",
              toastIgnored: "已忽略",
              toastAdded: "已标为已制卡",
              toastMovedInbox: "已移回待挑选",
              toastBatchUpdated: "已批量更新",
              toastDeleted: "已删除",
              toastClearedAdded: "已清空已制卡",
              toastClearedIgnored: "已清空已忽略",
              toastClearedAll: "历史记录已清空。",
              confirmSingleTitle: "确定删除这条历史记录吗？",
              confirmSelectedTitle: (n) => `确定删除所选的 ${n} 条历史记录吗？`,
              confirmClearAddedTitle: "确定清空全部已制卡记录吗？",
              confirmClearIgnoredTitle: "确定清空全部已忽略记录吗？",
              confirmClearAllTitle: "确定清空全部历史记录吗？",
              confirmSafetyNote: "此操作只会删除本地 history.json 中的记录，不会影响 Anki 中已创建的卡片。",
              emptyPendingTitle: "暂无待挑选的句子",
              emptyPendingSub: "采纳建议后会自动进入这里；勾选值得记忆的句子，一键交由 Agent 总结错因并制卡。",
              emptyCreatedTitle: "暂无已制卡的句子",
              emptyCreatedSub: "通过 Agent 或手动标记为已制卡的句子会归档到这里。",
              emptySkippedTitle: "暂无已忽略的句子",
              emptySkippedSub: "已忽略的句子不会进入待制卡列表，再次采纳同一句也不会重复出现。",
              emptyAll: "暂无已采纳的改写记录。",
              emptyFiltered: "没有符合筛选条件的记录",
              otherTabMatches: "其他分类中有匹配项："
            },
            en: {
              title: "Rewrite History",
              lead: 'Synced with NaturalKana Helper · Hold <kbd>Shift</kbd> on any phrase to look up with Yomitan',
              tabPending: "Inbox",
              tabCreated: "Added",
              tabSkipped: "Ignored",
              tabAll: "All",
              cleanView: "Clean View",
              search: "Search",
              clearSearch: "Clear search",
              orig: "Original",
              intent: "Intent",
              diff: "Gap",
              reading: "Reading",
              alts: "Alternatives",
              note: "Note",
              fmtIntent: (v) => `Intent: ${v}`,
              fmtDiff: (v) => `Gap: ${v}`,
              fmtReading: (v) => `Reading: ${v}`,
              fmtAlts: (v) => `Alternatives: ${v}`,
              fmtNote: (v) => `Note: ${v}`,
              details: "Details",
              hide: "Collapse",
              selectSentence: "Select Sentence",
              deselectSentence: "Deselect Sentence",
              selectAll: "Select All",
              deselectAll: "Deselect",
              copy: "Copy",
              copySentence: "Copy Sentence",
              copyOriginal: "Copy Original",
              copied: "Copied",
              copiedCount: (n) => `Copied (${n})`,
              copyTitle: "Copy sentence (⌥-click for <b> HTML)",
              copyPrompt: "Copy Agent Prompt",
              copyPromptCount: (n) => `Copy Agent Prompt (${n})`,
              copyPromptHelp: "Select sentences to turn into Anki cards first",
              ignore: "Ignore",
              ignoreHelp: "Ignore Sentence",
              chipAdded: "Added",
              markAdded: "Mark as Added",
              moveToInbox: "Move to Inbox",
              restore: "Restore",
              deleteEllipsis: "Delete…",
              delete: "Delete",
              manage: "Manage",
              markSelectedAdded: "Mark Selected as Added",
              markSelectedAddedCount: (n) => `Mark Selected as Added (${n})`,
              markSelectedIgnored: "Mark Selected as Ignored",
              markSelectedIgnoredCount: (n) => `Mark Selected as Ignored (${n})`,
              deleteSelectedEllipsis: "Delete Selected…",
              deleteSelectedEllipsisCount: (n) => `Delete Selected (${n})…`,
              deleteSelectedCount: (n) => `Delete Selected (${n})`,
              clearAdded: "Clear Added",
              clearAddedEllipsis: "Clear Added…",
              clearIgnored: "Clear Ignored",
              clearIgnoredEllipsis: "Clear Ignored…",
              clearAll: "Clear All History",
              clearAllEllipsis: "Clear All History…",
              cancel: "Cancel",
              undo: "Undo",
              toastIgnored: "Ignored",
              toastAdded: "Marked as Added",
              toastMovedInbox: "Moved to Inbox",
              toastBatchUpdated: "Updated",
              toastDeleted: "Deleted",
              toastClearedAdded: "Cleared Added",
              toastClearedIgnored: "Cleared Ignored",
              toastClearedAll: "History cleared.",
              confirmSingleTitle: "Delete this history entry?",
              confirmSelectedTitle: (n) => `Delete ${n} selected history entries?`,
              confirmClearAddedTitle: "Clear all added entries?",
              confirmClearIgnoredTitle: "Clear all ignored entries?",
              confirmClearAllTitle: "Clear all history entries?",
              confirmSafetyNote: "This only removes entries from local history.json and will not affect cards already created in Anki.",
              emptyPendingTitle: "No Sentences in Inbox",
              emptyPendingSub: "Accepted rewrites appear here. Select the ones worth studying and copy the Agent prompt to summarize mistakes into Anki cards.",
              emptyCreatedTitle: "No Added Sentences",
              emptyCreatedSub: "Sentences added to Anki or marked as added are archived here.",
              emptySkippedTitle: "No Ignored Sentences",
              emptySkippedSub: "Ignored sentences stay out of Inbox, even if you accept the same sentence again.",
              emptyAll: "No accepted rewrite entries yet.",
              emptyFiltered: "No entries match your filters",
              otherTabMatches: "Matches in other tabs:"
            },
            ja: {
              title: "推敲履歴",
              lead: 'デスクトップ版と自動同期 · <kbd>Shift</kbd> を押しながら語句に合わせると Yomitan で辞書を引けます',
              tabPending: "候補",
              tabCreated: "作成済み",
              tabSkipped: "無視",
              tabAll: "すべて",
              cleanView: "例文のみ",
              search: "検索",
              clearSearch: "検索をクリア",
              orig: "原文",
              intent: "意図",
              diff: "ずれ",
              reading: "元の解釈",
              alts: "別案",
              note: "説明",
              fmtIntent: (v) => `意図：${v}`,
              fmtDiff: (v) => `ずれ：${v}`,
              fmtReading: (v) => `元の解釈：${v}`,
              fmtAlts: (v) => `別案：${v}`,
              fmtNote: (v) => `説明：${v}`,
              details: "詳細",
              hide: "閉じる",
              selectSentence: "この文を選択",
              deselectSentence: "選択を解除",
              selectAll: "すべてを選択",
              deselectAll: "選択解除",
              copy: "コピー",
              copySentence: "文をコピー",
              copyOriginal: "元の文をコピー",
              copied: "コピー済み",
              copiedCount: (n) => `コピー済み (${n})`,
              copyTitle: "採用文をコピー（⌥クリックで <b> HTML）",
              copyPrompt: "Agent 指示をコピー",
              copyPromptCount: (n) => `Agent 指示をコピー (${n})`,
              copyPromptHelp: "先にカードにしたい文を選択してください",
              ignore: "無視",
              ignoreHelp: "この文を無視",
              chipAdded: "作成済み",
              markAdded: "作成済みにする",
              moveToInbox: "候補に戻す",
              restore: "元に戻す",
              deleteEllipsis: "削除…",
              delete: "削除",
              manage: "整理",
              markSelectedAdded: "選択項目を作成済みにする",
              markSelectedAddedCount: (n) => `選択項目を作成済みにする (${n})`,
              markSelectedIgnored: "選択項目を無視にする",
              markSelectedIgnoredCount: (n) => `選択項目を無視にする (${n})`,
              deleteSelectedEllipsis: "選択項目を削除…",
              deleteSelectedEllipsisCount: (n) => `選択項目を削除 (${n})…`,
              deleteSelectedCount: (n) => `選択項目を削除 (${n})`,
              clearAdded: "作成済みを消去",
              clearAddedEllipsis: "作成済みを消去…",
              clearIgnored: "無視した項目を消去",
              clearIgnoredEllipsis: "無視した項目を消去…",
              clearAll: "すべての履歴を消去",
              clearAllEllipsis: "すべての履歴を消去…",
              cancel: "キャンセル",
              undo: "取り消す",
              toastIgnored: "無視しました",
              toastAdded: "作成済みにしました",
              toastMovedInbox: "候補に戻しました",
              toastBatchUpdated: "更新しました",
              toastDeleted: "削除しました",
              toastClearedAdded: "作成済みを消去しました",
              toastClearedIgnored: "無視した項目を消去しました",
              toastClearedAll: "履歴を消去しました。",
              confirmSingleTitle: "この履歴項目を削除しますか？",
              confirmSelectedTitle: (n) => `選択した ${n} 件の履歴項目を削除しますか？`,
              confirmClearAddedTitle: "作成済みの履歴をすべて消去しますか？",
              confirmClearIgnoredTitle: "無視した履歴をすべて消去しますか？",
              confirmClearAllTitle: "すべての履歴を消去しますか？",
              confirmSafetyNote: "ローカルの history.json から削除されるだけで、Anki に作成済みのカードには影響しません。",
              emptyPendingTitle: "候補の文はありません",
              emptyPendingSub: "採用した言い換えがここに表示されます。覚えたい文を選択して Agent 指示をコピーすると、誤りの要点をまとめたカードを作成できます。",
              emptyCreatedTitle: "作成済みの文はありません",
              emptyCreatedSub: "Anki に追加または作成済みにした文がここに保管されます。",
              emptySkippedTitle: "無視した文はありません",
              emptySkippedSub: "無視した文は候補リストに入らず、同じ文を再度採用しても再表示されません。",
              emptyAll: "採用された言い換えはまだありません。",
              emptyFiltered: "条件に一致する履歴がありません",
              otherTabMatches: "他のタブに一致項目があります："
            }
          };

          if (IS_LIVE && window.history && window.history.replaceState) {
            const url = new URL(window.location.href);
            if (url.searchParams.has("token")) {
              url.searchParams.delete("token");
              window.history.replaceState({}, "", url.pathname + (url.search || "") + (url.hash || ""));
            }
          }

          const rawLang = document.documentElement.dataset.uiLang || "auto";
          const nav = (navigator.language || "en").toLowerCase();
          const lang = I18N[rawLang] ? rawLang : (nav.startsWith("zh") ? "zh" : nav.startsWith("ja") ? "ja" : "en");
          document.documentElement.dataset.uiLang = lang;
          const t = I18N[lang];
          document.title = `NaturalKana — ${t.title}`;
          document.querySelectorAll("[data-i18n]").forEach((el) => {
            const key = el.getAttribute("data-i18n");
            if (typeof t[key] === "string") el.textContent = t[key];
          });
          document.querySelectorAll("[data-i18n-html]").forEach((el) => {
            const key = el.getAttribute("data-i18n-html");
            if (typeof t[key] === "string") el.innerHTML = t[key];
          });

          const searchInput = document.getElementById("search-input");
          const searchClear = document.getElementById("search-clear");
          if (searchInput) searchInput.placeholder = t.search;
          if (searchClear) {
            searchClear.title = t.clearSearch;
            searchClear.setAttribute("aria-label", t.clearSearch);
          }
          const listEl = document.getElementById("card-list");
          const emptyState = document.getElementById("empty-state");
          const emptyIcon = document.getElementById("empty-icon");
          const emptyTitle = document.getElementById("empty-title");
          const emptySub = document.getElementById("empty-sub");
          const otherTabMatches = document.getElementById("other-tab-matches");
          const otherTabPills = document.getElementById("other-tab-pills");

          const promptBtn = document.getElementById("prompt-btn");
          const promptBtnLabel = document.getElementById("prompt-btn-label");
          const selectAllBtn = document.getElementById("select-all-btn");
          const manageBtn = document.getElementById("manage-btn");
          const manageMenu = document.getElementById("manage-menu");
          const contextMenu = document.getElementById("row-context-menu");

          const undoToast = document.getElementById("undo-toast");
          const undoLabel = document.getElementById("undo-label");
          const undoBtn = document.getElementById("undo-btn");

          const confirmModal = document.getElementById("confirm-modal");
          const modalCard = confirmModal ? confirmModal.querySelector(".modal-card") : null;
          const modalTitle = document.getElementById("modal-title");
          const modalPreview = document.getElementById("modal-preview");
          const modalMessage = document.getElementById("modal-message");
          const modalCancel = document.getElementById("modal-cancel");
          const modalConfirm = document.getElementById("modal-confirm");

          const tabOrder = IS_LIVE ? ["pending", "created", "skipped"] : ["pending", "created", "skipped", "all"];
          const tabLabel = (name) => name === "pending" ? t.tabPending : name === "created" ? t.tabCreated : name === "skipped" ? t.tabSkipped : t.tabAll;
          const initialRequested = document.documentElement.dataset.initialTab || (IS_LIVE ? "pending" : "all");
          const tabExists = (name) => Boolean(document.querySelector(`.tab[data-filter="${name}"]`));
          let filter = tabExists(initialRequested) ? initialRequested : (IS_LIVE ? "pending" : "all");
          let copiedPromptCount = null;
          let copiedPromptTimer = null;
          let undoTimer = null;
          let pendingConfirmation = null;
          let manageOpen = false;
          let contextCard = null;

          const syncTabs = () => {
            document.querySelectorAll(".tab[data-filter]").forEach((tab) => {
              const active = tab.getAttribute("data-filter") === filter;
              tab.classList.toggle("active", active);
              tab.setAttribute("aria-selected", active ? "true" : "false");
            });
          };
          syncTabs();

          const fmtToday = new Intl.DateTimeFormat(undefined, { hour: "2-digit", minute: "2-digit", hour12: false });
          const fmtOther = new Intl.DateTimeFormat(undefined, { month: "2-digit", day: "2-digit" });
          const formatTimeLabel = (iso, model, status) => {
            let label = "";
            const d = new Date(iso || "");
            if (!Number.isNaN(d.getTime())) {
              const now = new Date();
              const sameDay = d.getFullYear() === now.getFullYear() && d.getMonth() === now.getMonth() && d.getDate() === now.getDate();
              label = sameDay ? fmtToday.format(d) : fmtOther.format(d);
            }
            if (status === "created" && model) {
              return label ? `${model} · ${label}` : model;
            }
            return label;
          };

          const hydrateTimeEl = (card) => {
            const el = card.querySelector("time.time[datetime]");
            if (!el) return;
            const iso = el.getAttribute("datetime") || "";
            const status = card.getAttribute("data-status") || "pending";
            const model = card.getAttribute("data-model") || "";
            const formatted = formatTimeLabel(iso, model, status);
            if (formatted) el.textContent = formatted;
            const d = new Date(iso);
            if (!Number.isNaN(d.getTime())) el.title = d.toLocaleString();
          };

          const syncCardDetailsState = (card) => {
            const id = card.getAttribute("data-id") || "";
            const details = card.querySelector(".meta-details");
            const toggle = card.querySelector(".meta-toggle");
            const expanded = EXPANDED_IDS.has(id);
            card.classList.toggle("has-details", Boolean(details || card.querySelector(".meta-concise")));
            card.classList.toggle("is-expanded", expanded);
            if (details) details.hidden = !expanded;
            if (toggle) {
              toggle.setAttribute("aria-expanded", expanded ? "true" : "false");
              toggle.textContent = expanded ? t.hide : t.details;
            }
          };

          const hydrateCardLabels = (card) => {
            const id = card.getAttribute("data-id") || "";
            const status = card.getAttribute("data-status") || "pending";
            const selectBtn = card.querySelector(".select-btn");
            if (selectBtn) {
              const selected = SELECTED_IDS.has(id);
              const label = selected ? t.deselectSentence : t.selectSentence;
              selectBtn.title = label;
              selectBtn.setAttribute("aria-label", label);
              selectBtn.setAttribute("aria-pressed", selected ? "true" : "false");
            }
            const copyBtn = card.querySelector(".copy-btn");
            if (copyBtn) {
              copyBtn.title = t.copyTitle;
              copyBtn.setAttribute("aria-label", t.copy);
              if (!copyBtn.classList.contains("copied")) copyBtn.innerHTML = COPY_ICON;
            }
            const formatDetail = (kind, val) => {
              if (kind === "intent") return t.fmtIntent(val);
              if (kind === "diff") return t.fmtDiff(val);
              if (kind === "reading") return t.fmtReading(val);
              if (kind === "alts") return t.fmtAlts(val);
              if (kind === "note") return t.fmtNote(val);
              return val;
            };
            const markAddedBtn = card.querySelector(".mark-added-btn");
            if (markAddedBtn) {
              markAddedBtn.title = t.markAdded;
              markAddedBtn.setAttribute("aria-label", t.markAdded);
              markAddedBtn.innerHTML = CHECK_BTN_ICON + (IS_LIVE ? `<span class="chip-label">${t.chipAdded}</span>` : "");
            }
            const restoreBtn = card.querySelector(".restore-btn");
            if (restoreBtn) {
              restoreBtn.title = t.moveToInbox;
              restoreBtn.setAttribute("aria-label", t.moveToInbox);
              restoreBtn.innerHTML = RESTORE_ICON + (IS_LIVE ? `<span class="chip-label">${t.moveToInbox}</span>` : "");
            }
            const ignoreBtn = card.querySelector(".ignore-btn");
            if (ignoreBtn) {
              const label = status === "skipped" ? t.restore : t.ignore;
              const help = status === "skipped" ? t.restore : t.ignoreHelp;
              ignoreBtn.title = help;
              ignoreBtn.setAttribute("aria-label", help);
              ignoreBtn.innerHTML = (status === "skipped" ? RESTORE_ICON : IGNORE_ICON) + (IS_LIVE ? `<span class="chip-label">${label}</span>` : "");
            }
            const delBtn = card.querySelector(".del-btn");
            if (delBtn) {
              delBtn.title = t.deleteEllipsis;
              delBtn.setAttribute("aria-label", t.deleteEllipsis);
              delBtn.innerHTML = DELETE_ICON;
            }
            card.querySelectorAll(".meta-label[data-i18n]").forEach((el) => {
              const key = el.getAttribute("data-i18n");
              if (typeof t[key] === "string") el.textContent = t[key];
            });
            card.querySelectorAll("[data-detail-kind]").forEach((el) => {
              const kind = el.getAttribute("data-detail-kind") || "";
              const val = el.getAttribute("data-detail-value") || "";
              el.textContent = formatDetail(kind, val);
            });
            syncCardDetailsState(card);
            hydrateTimeEl(card);
          };

          let done = {};
          if (!IS_LIVE) {
            try { done = JSON.parse(localStorage.getItem(DONE_KEY) || "{}") || {}; } catch (_) {}
            document.querySelectorAll(".card[data-id]").forEach((card) => {
              const id = card.getAttribute("data-id") || "";
              const status = card.getAttribute("data-status") || "pending";
              if (status === "created" && done[id] === undefined) done[id] = true;
            });
          }

          const effectiveStatus = (card) => {
            const raw = card.getAttribute("data-status") || "pending";
            if (IS_LIVE) return raw;
            const id = card.getAttribute("data-id") || "";
            if (done[id]) return "created";
            return raw === "skipped" ? "skipped" : "pending";
          };

          const getCards = () => Array.from(document.querySelectorAll(".card[data-id]"));

          const getSelectedPendingIDs = () => {
            if (!IS_LIVE) return [];
            return getCards()
              .filter((c) => (c.getAttribute("data-status") || "pending") === "pending" && SELECTED_IDS.has(c.getAttribute("data-id") || ""))
              .map((c) => c.getAttribute("data-id") || "");
          };

          const getVisiblePendingIDs = () => {
            if (!IS_LIVE || filter !== "pending") return [];
            return getCards()
              .filter((c) => !c.hidden && (c.getAttribute("data-status") || "pending") === "pending")
              .map((c) => c.getAttribute("data-id") || "");
          };

          const closeManageMenu = () => {
            manageOpen = false;
            if (manageMenu) manageMenu.hidden = true;
            if (manageBtn) manageBtn.setAttribute("aria-expanded", "false");
          };

          const closeContextMenu = () => {
            contextCard = null;
            if (contextMenu) contextMenu.hidden = true;
          };

          const renderManageMenu = (totalEntries, selectedCount, createdCount, skippedCount) => {
            if (!IS_LIVE || !manageMenu) return;
            manageMenu.innerHTML = "";
            const addItem = (label, action, disabled, isDanger) => {
              const btn = document.createElement("button");
              btn.type = "button";
              btn.className = isDanger ? "menu-item is-danger" : "menu-item";
              btn.setAttribute("role", "menuitem");
              btn.setAttribute("data-manage-action", action);
              btn.textContent = label;
              btn.disabled = Boolean(disabled);
              manageMenu.appendChild(btn);
            };
            if (filter === "pending") {
              addItem(selectedCount > 0 ? t.markSelectedAddedCount(selectedCount) : t.markSelectedAdded, "markCreated", selectedCount === 0, false);
              addItem(selectedCount > 0 ? t.markSelectedIgnoredCount(selectedCount) : t.markSelectedIgnored, "markSkipped", selectedCount === 0, false);
              addItem(selectedCount > 0 ? t.deleteSelectedEllipsisCount(selectedCount) : t.deleteSelectedEllipsis, "deleteSelected", selectedCount === 0, true);
            } else if (filter === "created") {
              addItem(t.clearAddedEllipsis, "clearCreated", createdCount === 0, true);
            } else if (filter === "skipped") {
              addItem(t.clearIgnoredEllipsis, "clearSkipped", skippedCount === 0, true);
            }
            const sep = document.createElement("div");
            sep.className = "menu-sep";
            manageMenu.appendChild(sep);
            addItem(t.clearAllEllipsis, "clearAll", totalEntries === 0, true);
          };

          const renderFooter = (totalEntries, visiblePending, selectedIDs, createdCount, skippedCount) => {
            if (!IS_LIVE) return;
            const selectedCount = selectedIDs.length;
            if (promptBtn && promptBtnLabel) {
              promptBtn.hidden = filter !== "pending";
              const hasCopied = copiedPromptCount !== null;
              const enabled = selectedCount > 0 || hasCopied;
              promptBtn.disabled = !enabled;
              promptBtn.classList.toggle("pill-primary", enabled);
              promptBtn.classList.toggle("is-copied", hasCopied);
              promptBtn.title = !enabled ? t.copyPromptHelp : "";
              const iconSvg = promptBtn.querySelector("svg");
              if (iconSvg) {
                iconSvg.outerHTML = hasCopied ? CHECK_BTN_ICON : SPARKLES_ICON;
              }
              if (hasCopied) {
                promptBtnLabel.textContent = t.copiedCount(copiedPromptCount);
              } else if (selectedCount > 0) {
                promptBtnLabel.textContent = t.copyPromptCount(selectedCount);
              } else {
                promptBtnLabel.textContent = t.copyPrompt;
              }
            }
            if (selectAllBtn) {
              const showSelectAll = filter === "pending" && visiblePending.length > 0;
              selectAllBtn.hidden = !showSelectAll;
              if (showSelectAll) {
                const allSelected = visiblePending.every((id) => SELECTED_IDS.has(id));
                selectAllBtn.textContent = allSelected ? t.deselectAll : t.selectAll;
              }
            }
            if (manageBtn) {
              manageBtn.disabled = totalEntries === 0;
              if (totalEntries === 0) closeManageMenu();
            }
            renderManageMenu(totalEntries, selectedCount, createdCount, skippedCount);
          };

          const render = () => {
            const rawQ = searchInput ? searchInput.value : "";
            if (searchClear) searchClear.hidden = rawQ.length === 0;
            const q = rawQ.trim().toLowerCase();
            const cards = getCards();
            if (IS_LIVE) {
              const pendingSet = new Set(cards.filter((c) => (c.getAttribute("data-status") || "pending") === "pending").map((c) => c.getAttribute("data-id") || ""));
              Array.from(SELECTED_IDS).forEach((id) => {
                if (!pendingSet.has(id)) SELECTED_IDS.delete(id);
              });
            }
            const counts = { pending: 0, created: 0, skipped: 0, all: 0 };
            const totals = { pending: 0, created: 0, skipped: 0 };
            let visible = 0;
            const visiblePending = [];
            cards.forEach((card) => {
              const id = card.getAttribute("data-id") || "";
              const status = effectiveStatus(card);
              if (totals[status] !== undefined) totals[status] += 1;
              if (!IS_LIVE) {
                const isDone = status === "created";
                card.classList.toggle("is-done", isDone);
                const btn = card.querySelector(".done-btn");
                if (btn) btn.setAttribute("aria-pressed", isDone ? "true" : "false");
              } else {
                const isSel = status === "pending" && SELECTED_IDS.has(id);
                card.classList.toggle("is-selected", isSel);
                const selBtn = card.querySelector(".select-btn");
                if (selBtn) {
                  selBtn.setAttribute("aria-pressed", isSel ? "true" : "false");
                  const selLabel = isSel ? t.deselectSentence : t.selectSentence;
                  selBtn.title = selLabel;
                  selBtn.setAttribute("aria-label", selLabel);
                }
              }
              const matchesSearch = !q || (card.getAttribute("data-search") || "").includes(q);
              if (matchesSearch) {
                counts.all += 1;
                if (counts[status] !== undefined) counts[status] += 1;
              }
              const matchesFilter = filter === "all" || status === filter;
              const show = matchesSearch && matchesFilter;
              card.hidden = !show;
              card.classList.toggle("is-first-visible", show && visible === 0);
              if (show) {
                visible += 1;
                if (status === "pending") visiblePending.push(id);
              }
            });
            document.querySelectorAll("[data-count]").forEach((el) => {
              const k = el.getAttribute("data-count");
              const n = counts[k] || 0;
              el.textContent = n > 0 ? String(n) : "";
            });
            if (emptyState) {
              emptyState.hidden = visible > 0;
              if (visible === 0) {
                if (q) {
                  if (emptyIcon) emptyIcon.innerHTML = EMPTY_ICONS.search;
                  if (emptyTitle) emptyTitle.textContent = t.emptyFiltered;
                  if (emptySub) emptySub.textContent = "";
                  if (otherTabMatches && otherTabPills) {
                    const hits = tabOrder.filter((name) => name !== filter && (counts[name] || 0) > 0);
                    otherTabPills.innerHTML = "";
                    hits.forEach((name) => {
                      const pill = document.createElement("button");
                      pill.type = "button";
                      pill.className = "jump-pill";
                      const lbl = document.createElement("span");
                      lbl.textContent = tabLabel(name);
                      const cnt = document.createElement("span");
                      cnt.className = "jump-pill-count";
                      cnt.textContent = String(counts[name]);
                      pill.appendChild(lbl);
                      pill.appendChild(cnt);
                      pill.addEventListener("click", () => {
                        filter = name;
                        syncTabs();
                        render();
                      });
                      otherTabPills.appendChild(pill);
                    });
                    otherTabMatches.hidden = hits.length === 0;
                  }
                } else {
                  if (otherTabMatches) otherTabMatches.hidden = true;
                  if (emptyIcon) emptyIcon.innerHTML = EMPTY_ICONS[filter] || EMPTY_ICONS.pending;
                  if (filter === "pending") {
                    if (emptyTitle) emptyTitle.textContent = t.emptyPendingTitle;
                    if (emptySub) emptySub.textContent = IS_LIVE ? t.emptyPendingSub : "";
                  } else if (filter === "created") {
                    if (emptyTitle) emptyTitle.textContent = t.emptyCreatedTitle;
                    if (emptySub) emptySub.textContent = IS_LIVE ? t.emptyCreatedSub : "";
                  } else if (filter === "skipped") {
                    if (emptyTitle) emptyTitle.textContent = t.emptySkippedTitle;
                    if (emptySub) emptySub.textContent = IS_LIVE ? t.emptySkippedSub : "";
                  } else {
                    if (emptyTitle) emptyTitle.textContent = t.emptyAll;
                    if (emptySub) emptySub.textContent = "";
                  }
                }
              }
            }
            const selectedPending = getSelectedPendingIDs();
            renderFooter(cards.length, visiblePending, selectedPending, totals.created, totals.skipped);
          };

          const copyText = async (value) => {
            if (navigator.clipboard && navigator.clipboard.writeText) {
              await navigator.clipboard.writeText(value);
              return;
            }
            const area = document.createElement("textarea");
            area.value = value;
            document.body.appendChild(area);
            area.select();
            document.execCommand("copy");
            area.remove();
          };

          const showUndoToast = (label) => {
            if (!IS_LIVE || !undoToast || !undoLabel || !label) return;
            undoLabel.textContent = label;
            undoToast.hidden = false;
            clearTimeout(undoTimer);
            undoTimer = setTimeout(() => {
              undoToast.hidden = true;
            }, 5000);
          };

          const hideUndoToast = () => {
            clearTimeout(undoTimer);
            if (undoToast) undoToast.hidden = true;
          };

          const closeConfirmModal = () => {
            pendingConfirmation = null;
            if (confirmModal) confirmModal.hidden = true;
          };

          const openConfirmModal = (config) => {
            if (!IS_LIVE || !confirmModal || !modalTitle || !modalMessage || !modalConfirm) return;
            closeManageMenu();
            closeContextMenu();
            pendingConfirmation = config;
            modalTitle.textContent = config.title;
            if (modalPreview) {
              if (config.preview) {
                modalPreview.textContent = config.preview;
                modalPreview.hidden = false;
              } else {
                modalPreview.hidden = true;
                modalPreview.textContent = "";
              }
            }
            modalMessage.textContent = t.confirmSafetyNote;
            modalConfirm.textContent = config.confirmLabel;
            confirmModal.hidden = false;
            if (modalCard) modalCard.focus();
          };

          const postAction = async (payload, toastLabel) => {
            if (!IS_LIVE) return false;
            try {
              const res = await fetch("/api/action", {
                method: "POST",
                headers: { "Content-Type": "application/json", "X-NK-Token": API_TOKEN },
                body: JSON.stringify(payload)
              });
              if (!res.ok) return false;
              const data = await res.json();
              if (data && data.ok) {
                if (data.rev) currentRev = data.rev;
                if (Array.isArray(data.entries)) reconcileEntries(data.entries);
                if (payload.action === "undo") {
                  hideUndoToast();
                } else if (data.changed && toastLabel) {
                  showUndoToast(toastLabel);
                }
                return true;
              }
            } catch (_) {}
            return false;
          };

          const truncatePreview = (text) => {
            const s = text || "";
            return s.length > 80 ? s.slice(0, 80) + "…" : s;
          };

          const makeMetaRow = (labelKey, text, extraClass) => {
            const row = document.createElement("div");
            row.className = extraClass ? `meta-row ${extraClass}` : "meta-row";
            if (labelKey) {
              const label = document.createElement("span");
              label.className = "meta-label";
              label.setAttribute("data-i18n", labelKey);
              label.textContent = t[labelKey] || labelKey;
              row.appendChild(label);
            }
            const body = document.createElement("span");
            body.className = "meta-text";
            body.textContent = text;
            row.appendChild(body);
            return row;
          };

          const entrySignature = (e) => [
            e.cardStatus || "pending",
            e.acceptedText || "",
            e.originalDraft || "",
            e.highlightedSentenceHTML || "",
            e.userIntent || "",
            e.intentDifference || "",
            e.draftReading || "",
            e.explanation || "",
            e.note || "",
            e.ankiModel || "",
            e.sourceKind || "polish",
            Array.isArray(e.alternatives) ? e.alternatives.join("\\u001e") : "",
            e.createdAt || ""
          ].join("\\u001f");

          const entrySearch = (e) => [
            e.acceptedText || "",
            e.originalDraft || "",
            e.userIntent || "",
            e.intentDifference || "",
            e.draftReading || "",
            e.explanation || "",
            e.note || "",
            e.ankiModel || ""
          ].join(" ").toLowerCase();

          const buildCard = (e) => {
            const status = e.cardStatus || "pending";
            const card = document.createElement("article");
            const isSel = IS_LIVE && status === "pending" && SELECTED_IDS.has(e.id);
            card.className = (!IS_LIVE && status === "created" ? "card is-done" : "card") + (isSel ? " is-selected" : "");
            card.setAttribute("data-id", e.id);
            card.setAttribute("data-status", status);
            card.setAttribute("data-source", e.sourceKind || "polish");
            card.setAttribute("data-model", e.ankiModel || "");
            card.setAttribute("data-sig", entrySignature(e));
            card.setAttribute("data-search", entrySearch(e));
            card.setAttribute("data-orig", e.originalDraft || "");
            card.setAttribute("data-plain", e.acceptedText || "");
            card.setAttribute("data-html", e.highlightedSentenceHTML || "");

            if (IS_LIVE) {
              if (status === "pending") {
                const selBtn = document.createElement("button");
                selBtn.type = "button";
                selBtn.className = "select-btn";
                selBtn.setAttribute("data-select-for", e.id);
                selBtn.setAttribute("aria-pressed", isSel ? "true" : "false");
                selBtn.innerHTML = CHECK_ICON;
                card.appendChild(selBtn);
              }
            } else {
              const doneBtn = document.createElement("button");
              doneBtn.type = "button";
              doneBtn.className = "done-btn";
              doneBtn.setAttribute("data-done-for", e.id);
              doneBtn.setAttribute("aria-pressed", status === "created" ? "true" : "false");
              doneBtn.setAttribute("aria-label", "Mark as done");
              doneBtn.innerHTML = CHECK_ICON;
              card.appendChild(doneBtn);
            }

            const main = document.createElement("div");
            main.className = "main";
            const sentence = document.createElement("p");
            sentence.className = "sentence";
            sentence.setAttribute("lang", e.htmlLang || "ja");
            sentence.innerHTML = e.highlightedSentenceHTML || "";
            main.appendChild(sentence);

            const makeDetailRow = (kind, value) => {
              const row = document.createElement("div");
              row.className = "meta-row meta-detail-inline";
              const body = document.createElement("span");
              body.className = "meta-text";
              body.setAttribute("data-detail-kind", kind);
              body.setAttribute("data-detail-value", value);
              row.appendChild(body);
              return row;
            };
            if (IS_LIVE) {
              const concise = e.explanation || e.intentDifference || (e.sourceKind === "intentRewrite" ? (e.userIntent || "") : "");
              const metaNodes = [];
              if (e.originalDraft && e.originalDraft !== e.acceptedText) {
                metaNodes.push(makeMetaRow("", e.originalDraft, "meta-orig"));
              }
              if (concise) {
                metaNodes.push(makeMetaRow("", concise, "meta-concise"));
              }
              const detailNodes = [];
              if (e.userIntent && e.userIntent !== concise) detailNodes.push(makeDetailRow("intent", e.userIntent));
              if (e.intentDifference && e.intentDifference !== concise) detailNodes.push(makeDetailRow("diff", e.intentDifference));
              if (e.draftReading) detailNodes.push(makeDetailRow("reading", e.draftReading));
              if (Array.isArray(e.alternatives) && e.alternatives.length > 0) detailNodes.push(makeDetailRow("alts", e.alternatives.join(" / ")));
              if (e.note) detailNodes.push(makeDetailRow("note", e.note));
              if (detailNodes.length > 0) {
                const detailsWrap = document.createElement("div");
                detailsWrap.className = "meta-details";
                detailsWrap.hidden = !EXPANDED_IDS.has(e.id);
                detailNodes.forEach((n) => detailsWrap.appendChild(n));
                metaNodes.push(detailsWrap);
                const toggleBtn = document.createElement("button");
                toggleBtn.type = "button";
                toggleBtn.className = "meta-toggle";
                toggleBtn.setAttribute("data-toggle-details", e.id);
                toggleBtn.setAttribute("aria-expanded", EXPANDED_IDS.has(e.id) ? "true" : "false");
                toggleBtn.textContent = EXPANDED_IDS.has(e.id) ? t.hide : t.details;
                metaNodes.push(toggleBtn);
              }
              if (metaNodes.length > 0) {
                const meta = document.createElement("div");
                meta.className = "meta";
                metaNodes.forEach((n) => meta.appendChild(n));
                main.appendChild(meta);
              }
            } else {
              const metaRows = [];
              if (e.originalDraft && e.originalDraft !== e.acceptedText) {
                metaRows.push(makeMetaRow("orig", e.originalDraft, "meta-orig"));
              }
              if (e.userIntent) metaRows.push(makeMetaRow("intent", e.userIntent, ""));
              if (e.intentDifference) {
                metaRows.push(makeMetaRow("diff", e.intentDifference, ""));
              } else if (e.draftReading) {
                metaRows.push(makeMetaRow("reading", e.draftReading, ""));
              }
              if (e.explanation) metaRows.push(makeMetaRow("note", e.explanation, ""));
              if (metaRows.length > 0) {
                const meta = document.createElement("div");
                meta.className = "meta";
                metaRows.forEach((r) => meta.appendChild(r));
                main.appendChild(meta);
              }
            }

            const aside = document.createElement("div");
            aside.className = IS_LIVE ? "aside" : "aside aside--static";
            const timeEl = document.createElement("time");
            timeEl.className = "time";
            timeEl.setAttribute("datetime", e.createdAt || "");
            timeEl.textContent = e.createdAt || "";
            aside.appendChild(timeEl);

            const actions = document.createElement("div");
            actions.className = "actions";
            const makeActionBtn = (cls, attr, val, icon) => {
              const b = document.createElement("button");
              b.type = "button";
              b.className = cls;
              if (attr) b.setAttribute(attr, val);
              b.innerHTML = icon;
              return b;
            };
            if (IS_LIVE) {
              if (status === "pending") {
                actions.appendChild(makeActionBtn("action-chip ignore-btn", "data-ignore-for", e.id, IGNORE_ICON));
                actions.appendChild(makeActionBtn("action-chip action-chip--accent mark-added-btn", "data-done-for", e.id, CHECK_BTN_ICON));
                actions.appendChild(makeActionBtn("icon-btn copy-btn", "", "", COPY_ICON));
                actions.appendChild(makeActionBtn("icon-btn del-btn", "data-delete-for", e.id, DELETE_ICON));
              } else if (status === "created") {
                actions.appendChild(makeActionBtn("action-chip restore-btn", "data-done-for", e.id, RESTORE_ICON));
                actions.appendChild(makeActionBtn("icon-btn copy-btn", "", "", COPY_ICON));
                actions.appendChild(makeActionBtn("icon-btn del-btn", "data-delete-for", e.id, DELETE_ICON));
              } else {
                actions.appendChild(makeActionBtn("action-chip action-chip--accent ignore-btn", "data-ignore-for", e.id, RESTORE_ICON));
                actions.appendChild(makeActionBtn("icon-btn copy-btn", "", "", COPY_ICON));
                actions.appendChild(makeActionBtn("icon-btn del-btn", "data-delete-for", e.id, DELETE_ICON));
              }
            } else {
              actions.appendChild(makeActionBtn("icon-btn copy-btn", "", "", COPY_ICON));
            }
            aside.appendChild(actions);

            card.appendChild(main);
            card.appendChild(aside);
            hydrateCardLabels(card);
            return card;
          };

          const reconcileEntries = (entries) => {
            if (!listEl) return;
            const existing = new Map();
            Array.from(listEl.querySelectorAll(".card[data-id]")).forEach((node) => {
              existing.set(node.getAttribute("data-id") || "", node);
            });
            const keepIds = new Set();
            let cursor = listEl.firstElementChild;
            entries.forEach((e) => {
              keepIds.add(e.id);
              const sig = entrySignature(e);
              let node = existing.get(e.id);
              if (node && node.getAttribute("data-sig") === sig) {
                // Reuse exact DOM node untouched so active Yomitan Shift-hover stays open.
              } else {
                const replacement = buildCard(e);
                if (node) {
                  listEl.replaceChild(replacement, node);
                } else {
                  listEl.insertBefore(replacement, emptyState || null);
                }
                node = replacement;
              }
              if (node !== cursor) {
                listEl.insertBefore(node, cursor || emptyState || null);
              } else {
                cursor = cursor ? cursor.nextElementSibling : null;
              }
            });
            existing.forEach((node, id) => {
              if (!keepIds.has(id)) {
                node.remove();
                SELECTED_IDS.delete(id);
                EXPANDED_IDS.delete(id);
              }
            });
            render();
          };

          if (listEl) {
            listEl.addEventListener("contextmenu", (ev) => {
              if (!IS_LIVE || !contextMenu) return;
              if (ev.shiftKey || ev.altKey) return;
              const sel = window.getSelection();
              if (sel && sel.toString().trim().length > 0) return;
              const target = ev.target;
              if (!(target instanceof Element)) return;
              const card = target.closest(".card[data-id]");
              if (!card) return;
              ev.preventDefault();
              closeManageMenu();
              contextCard = card;
              contextMenu.hidden = false;
              contextMenu.style.left = "0px";
              contextMenu.style.top = "0px";
              const w = contextMenu.offsetWidth || 180;
              const h = contextMenu.offsetHeight || 110;
              const x = Math.max(8, Math.min(ev.clientX, window.innerWidth - w - 8));
              const y = Math.max(8, Math.min(ev.clientY, window.innerHeight - h - 8));
              contextMenu.style.left = `${x}px`;
              contextMenu.style.top = `${y}px`;
            });
            listEl.addEventListener("click", async (ev) => {
              const target = ev.target;
              if (!(target instanceof Element)) return;

              const selectBtn = target.closest(".select-btn[data-select-for]");
              if (selectBtn && IS_LIVE) {
                const id = selectBtn.getAttribute("data-select-for") || "";
                if (!id) return;
                if (SELECTED_IDS.has(id)) SELECTED_IDS.delete(id); else SELECTED_IDS.add(id);
                render();
                return;
              }

              const toggleBtn = target.closest(".meta-toggle[data-toggle-details]");
              if (toggleBtn && IS_LIVE) {
                const id = toggleBtn.getAttribute("data-toggle-details") || "";
                const card = toggleBtn.closest(".card");
                if (!id || !card) return;
                if (EXPANDED_IDS.has(id)) EXPANDED_IDS.delete(id); else EXPANDED_IDS.add(id);
                syncCardDetailsState(card);
                return;
              }

              const doneBtn = target.closest("[data-done-for]");
              if (doneBtn) {
                const id = doneBtn.getAttribute("data-done-for") || "";
                const card = doneBtn.closest(".card");
                if (!id || !card) return;
                if (IS_LIVE) {
                  const status = card.getAttribute("data-status") || "pending";
                  const next = status === "created" ? "pending" : "created";
                  const toastLabel = next === "created" ? t.toastAdded : t.toastMovedInbox;
                  await postAction({ action: "setStatus", id, status: next }, toastLabel);
                } else {
                  if (done[id]) delete done[id]; else done[id] = true;
                  try { localStorage.setItem(DONE_KEY, JSON.stringify(done)); } catch (_) {}
                  render();
                }
                return;
              }

              const ignoreBtn = target.closest(".ignore-btn[data-ignore-for]");
              if (ignoreBtn && IS_LIVE) {
                const id = ignoreBtn.getAttribute("data-ignore-for") || "";
                const card = ignoreBtn.closest(".card");
                if (!id || !card) return;
                const status = card.getAttribute("data-status") || "pending";
                const next = status === "skipped" ? "pending" : "skipped";
                const toastLabel = next === "skipped" ? t.toastIgnored : t.toastMovedInbox;
                await postAction({ action: "setStatus", id, status: next }, toastLabel);
                return;
              }

              const delBtn = target.closest(".del-btn[data-delete-for]");
              if (delBtn && IS_LIVE) {
                const id = delBtn.getAttribute("data-delete-for") || "";
                const card = delBtn.closest(".card");
                if (!id || !card) return;
                openConfirmModal({
                  title: t.confirmSingleTitle,
                  preview: truncatePreview(card.getAttribute("data-plain") || ""),
                  confirmLabel: t.delete,
                  onConfirm: () => postAction({ action: "delete", id }, t.toastDeleted)
                });
                return;
              }

              const copyBtn = target.closest(".copy-btn");
              if (copyBtn) {
                const card = copyBtn.closest(".card");
                if (!card) return;
                const value = ev.altKey ? (card.getAttribute("data-html") || "") : (card.getAttribute("data-plain") || "");
                try {
                  await copyText(value);
                  copyBtn.innerHTML = CHECK_BTN_ICON;
                  copyBtn.classList.add("copied");
                  copyBtn.title = t.copied;
                  clearTimeout(copyBtn._nkTimer);
                  copyBtn._nkTimer = setTimeout(() => {
                    copyBtn.innerHTML = COPY_ICON;
                    copyBtn.classList.remove("copied");
                    copyBtn.title = t.copyTitle;
                  }, 1400);
                } catch (_) {}
                return;
              }

              if (!IS_LIVE) return;
              if (ev.shiftKey) return;
              const sel = window.getSelection();
              if (sel && sel.toString().length > 0) return;
              if (target.closest("button, a, input, label")) return;
              const card = target.closest(".card[data-id]");
              if (!card) return;
              const id = card.getAttribute("data-id") || "";
              const status = card.getAttribute("data-status") || "pending";
              if (status === "pending") {
                if (SELECTED_IDS.has(id)) SELECTED_IDS.delete(id); else SELECTED_IDS.add(id);
                render();
              } else if (card.classList.contains("has-details")) {
                if (EXPANDED_IDS.has(id)) EXPANDED_IDS.delete(id); else EXPANDED_IDS.add(id);
                syncCardDetailsState(card);
              }
            });
          }

          if (IS_LIVE && promptBtn) {
            promptBtn.addEventListener("click", async () => {
              const ids = getSelectedPendingIDs();
              if (ids.length === 0) return;
              try {
                const res = await fetch(`/api/prompt?ids=${encodeURIComponent(ids.join(","))}`, {
                  headers: { "X-NK-Token": API_TOKEN },
                  cache: "no-store"
                });
                if (!res.ok) return;
                const data = await res.json();
                if (!data || !data.ok || !data.prompt) return;
                await copyText(data.prompt);
                copiedPromptCount = ids.length;
                clearTimeout(copiedPromptTimer);
                render();
                copiedPromptTimer = setTimeout(() => {
                  copiedPromptCount = null;
                  render();
                }, 1600);
              } catch (_) {}
            });
          }

          if (IS_LIVE && selectAllBtn) {
            selectAllBtn.addEventListener("click", () => {
              const visiblePending = getVisiblePendingIDs();
              if (visiblePending.length === 0) return;
              const allSelected = visiblePending.every((id) => SELECTED_IDS.has(id));
              if (allSelected) {
                visiblePending.forEach((id) => SELECTED_IDS.delete(id));
              } else {
                visiblePending.forEach((id) => SELECTED_IDS.add(id));
              }
              render();
            });
          }

          if (IS_LIVE && manageBtn && manageMenu) {
            manageBtn.addEventListener("click", (ev) => {
              ev.stopPropagation();
              closeContextMenu();
              manageOpen = !manageOpen;
              manageMenu.hidden = !manageOpen;
              manageBtn.setAttribute("aria-expanded", manageOpen ? "true" : "false");
            });
            manageMenu.addEventListener("click", async (ev) => {
              const target = ev.target;
              if (!(target instanceof Element)) return;
              const item = target.closest(".menu-item[data-manage-action]");
              if (!item || item.disabled) return;
              const action = item.getAttribute("data-manage-action");
              closeManageMenu();
              const ids = getSelectedPendingIDs();
              if (action === "markCreated" && ids.length > 0) {
                await postAction({ action: "setStatus", ids, status: "created" }, t.toastBatchUpdated);
              } else if (action === "markSkipped" && ids.length > 0) {
                await postAction({ action: "setStatus", ids, status: "skipped" }, t.toastBatchUpdated);
              } else if (action === "deleteSelected" && ids.length > 0) {
                openConfirmModal({
                  title: t.confirmSelectedTitle(ids.length),
                  preview: "",
                  confirmLabel: t.deleteSelectedCount(ids.length),
                  onConfirm: () => postAction({ action: "delete", ids }, t.toastDeleted)
                });
              } else if (action === "clearCreated") {
                openConfirmModal({
                  title: t.confirmClearAddedTitle,
                  preview: "",
                  confirmLabel: t.clearAdded,
                  onConfirm: () => postAction({ action: "clearStatus", status: "created" }, t.toastClearedAdded)
                });
              } else if (action === "clearSkipped") {
                openConfirmModal({
                  title: t.confirmClearIgnoredTitle,
                  preview: "",
                  confirmLabel: t.clearIgnored,
                  onConfirm: () => postAction({ action: "clearStatus", status: "skipped" }, t.toastClearedIgnored)
                });
              } else if (action === "clearAll") {
                openConfirmModal({
                  title: t.confirmClearAllTitle,
                  preview: "",
                  confirmLabel: t.clearAll,
                  onConfirm: () => postAction({ action: "clearAll" }, t.toastClearedAll)
                });
              }
            });
            document.addEventListener("click", (ev) => {
              const target = ev.target;
              if (manageOpen && target instanceof Node && !manageMenu.contains(target) && !manageBtn.contains(target)) {
                closeManageMenu();
              }
              if (contextCard && contextMenu && target instanceof Node && !contextMenu.contains(target)) {
                closeContextMenu();
              }
            });
          }

          if (IS_LIVE && contextMenu) {
            contextMenu.addEventListener("click", async (ev) => {
              const target = ev.target;
              if (!(target instanceof Element)) return;
              const item = target.closest(".menu-item[data-ctx-action]");
              if (!item || !contextCard) return;
              const card = contextCard;
              const action = item.getAttribute("data-ctx-action");
              closeContextMenu();
              if (action === "copySentence") {
                try { await copyText(card.getAttribute("data-plain") || ""); } catch (_) {}
              } else if (action === "copyOriginal") {
                try { await copyText(card.getAttribute("data-orig") || card.getAttribute("data-plain") || ""); } catch (_) {}
              } else if (action === "delete") {
                const id = card.getAttribute("data-id") || "";
                if (!id) return;
                openConfirmModal({
                  title: t.confirmSingleTitle,
                  preview: truncatePreview(card.getAttribute("data-plain") || ""),
                  confirmLabel: t.delete,
                  onConfirm: () => postAction({ action: "delete", id }, t.toastDeleted)
                });
              }
            });
            window.addEventListener("scroll", closeContextMenu, { passive: true });
            window.addEventListener("resize", closeContextMenu);
          }

          if (IS_LIVE && undoBtn) {
            undoBtn.addEventListener("click", () => {
              postAction({ action: "undo" }, "");
            });
          }

          if (IS_LIVE && confirmModal && modalCancel && modalConfirm) {
            modalCancel.addEventListener("click", closeConfirmModal);
            modalConfirm.addEventListener("click", async () => {
              const current = pendingConfirmation;
              closeConfirmModal();
              if (current && current.onConfirm) {
                await current.onConfirm();
              }
            });
            confirmModal.addEventListener("click", (ev) => {
              if (ev.target === confirmModal) closeConfirmModal();
            });
          }

          document.querySelectorAll(".card[data-id]").forEach(hydrateCardLabels);

          document.querySelectorAll(".tab[data-filter]").forEach((tab) => {
            tab.addEventListener("click", () => {
              filter = tab.getAttribute("data-filter") || (IS_LIVE ? "pending" : "all");
              closeManageMenu();
              closeContextMenu();
              syncTabs();
              render();
            });
          });

          const cleanBtn = document.getElementById("clean-toggle");
          if (!IS_LIVE) {
            let clean = false;
            try { clean = localStorage.getItem(CLEAN_KEY) === "1"; } catch (_) {}
            const syncClean = () => {
              document.body.classList.toggle("clean-mode", clean);
              if (cleanBtn) cleanBtn.setAttribute("aria-pressed", clean ? "true" : "false");
            };
            if (cleanBtn) {
              cleanBtn.addEventListener("click", () => {
                clean = !clean;
                try { localStorage.setItem(CLEAN_KEY, clean ? "1" : "0"); } catch (_) {}
                syncClean();
              });
            }
            syncClean();
          }

          if (searchInput) {
            searchInput.addEventListener("input", render);
          }
          if (searchClear && searchInput) {
            searchClear.addEventListener("click", () => {
              searchInput.value = "";
              searchInput.focus();
              render();
            });
          }

          window.addEventListener("keydown", (ev) => {
            if (pendingConfirmation) {
              if (ev.key === "Escape") {
                ev.preventDefault();
                closeConfirmModal();
              } else if (ev.key === "Enter" && document.activeElement !== modalCancel) {
                ev.preventDefault();
                const current = pendingConfirmation;
                closeConfirmModal();
                if (current && current.onConfirm) current.onConfirm();
              }
              return;
            }
            const inInput = document.activeElement === searchInput;
            if ((ev.metaKey || ev.ctrlKey) && ev.key.toLowerCase() === "f" && searchInput) {
              ev.preventDefault();
              searchInput.focus();
              searchInput.select();
            } else if (IS_LIVE && (ev.metaKey || ev.ctrlKey) && !ev.altKey && !ev.shiftKey && ["1", "2", "3"].includes(ev.key)) {
              ev.preventDefault();
              const nextTab = ev.key === "1" ? "pending" : ev.key === "2" ? "created" : "skipped";
              filter = nextTab;
              closeManageMenu();
              syncTabs();
              render();
            } else if (IS_LIVE && (ev.metaKey || ev.ctrlKey) && !ev.altKey && !ev.shiftKey && ev.key.toLowerCase() === "a" && !inInput && filter === "pending") {
              const visiblePending = getVisiblePendingIDs();
              if (visiblePending.length > 0) {
                ev.preventDefault();
                const allSelected = visiblePending.every((id) => SELECTED_IDS.has(id));
                if (allSelected) visiblePending.forEach((id) => SELECTED_IDS.delete(id));
                else visiblePending.forEach((id) => SELECTED_IDS.add(id));
                render();
              }
            } else if (IS_LIVE && (ev.metaKey || ev.ctrlKey) && !ev.altKey && !ev.shiftKey && ev.key.toLowerCase() === "z" && !inInput) {
              ev.preventDefault();
              postAction({ action: "undo" }, "");
            } else if (ev.key === "/" && !inInput && searchInput) {
              ev.preventDefault();
              searchInput.focus();
            } else if (ev.key === "Escape") {
              if (contextCard) {
                closeContextMenu();
              } else if (manageOpen) {
                closeManageMenu();
              } else if (searchInput && (inInput || searchInput.value)) {
                searchInput.value = "";
                searchInput.blur();
                render();
              } else if (IS_LIVE && SELECTED_IDS.size > 0) {
                SELECTED_IDS.clear();
                render();
              }
            }
          });

          let currentRev = "";
          let polling = false;
          const poll = async () => {
            if (!IS_LIVE || polling) return;
            polling = true;
            try {
              const qs = currentRev ? `?since=${encodeURIComponent(currentRev)}` : "";
              const res = await fetch(`/api/state${qs}`, {
                headers: { "X-NK-Token": API_TOKEN },
                cache: "no-store"
              });
              if (!res.ok) return;
              const data = await res.json();
              if (data && data.ok) {
                if (data.rev) currentRev = data.rev;
                if (data.changed && Array.isArray(data.entries)) {
                  reconcileEntries(data.entries);
                }
              }
            } catch (_) {} finally {
              polling = false;
            }
          };

          render();
          if (IS_LIVE) {
            poll();
            setInterval(() => {
              if (document.visibilityState === "visible") poll();
            }, 1200);
            window.addEventListener("focus", poll);
            document.addEventListener("visibilitychange", () => {
              if (document.visibilityState === "visible") poll();
            });
          }
        })();
        </script>
        </body>
        </html>
        """
    }
}
#endif
