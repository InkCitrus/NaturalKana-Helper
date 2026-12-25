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
        case ankiNoteID, ankiModel, ankiDeck, exportedAt, note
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

public enum HistoryStoreError: Error, Sendable {
    case insecurePath, ioFailed(Int32), invalidFormat
}

/// Cross-process safe JSON store for accepted rewrites (`history.json`).
public struct HistoryStore: Sendable {
    public static let maxEntries = 2000
    private static let lock = NSLock()

    public let directory: URL
    public var fileURL: URL { directory.appendingPathComponent("history.json") }
    public var lockURL: URL { directory.appendingPathComponent(".history.lock") }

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
                "- （可选 · 仅限日语词条）若某条属于值得按词条记忆的日语词汇/惯用语，且 `anki-info` 中确实装有 `Lapis` 模板，直接按其字段调用 `add-note`（`ExpressionFurigana` 仅用 `漢字[かんじ]` 禁含 `<ruby>`，`SentenceFurigana` 留空，`Is...Card` 最多选一项，`MiscInfo` 写入原句与错因对比，字段细节见 `docs/ANKI_LAPIS_AGENT.md`）。Yomitan API（`127.0.0.1:19633`）为完全可选配置：仅在需要时可尝试 `yomitan-lookup \"<目标词>\" --include-media --tokenize` 补充读音/声调/释义/音频；若返回 `yomitan_api_unreachable`，直接跳过并自行填写字段，不要要求安装或配置 Yomitan。"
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
}
