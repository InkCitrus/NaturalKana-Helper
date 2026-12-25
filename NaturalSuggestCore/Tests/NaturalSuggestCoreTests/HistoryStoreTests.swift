import Foundation
import Testing
import NaturalSuggestCore
#if os(macOS)
import NaturalSuggestUI
#endif

private struct StubSuggestionProvider: SuggestionProvider {
    let replies: [Data]
    let counter: Counter
    actor Counter {
        var index = 0
        func next() -> Int {
            let current = index
            index += 1
            return current
        }
    }
    init(replies: [String]) {
        self.replies = replies.map { Data($0.utf8) }
        self.counter = Counter()
    }
    func suggest(_ prompt: Prompt, quality: Bool) async throws -> ProviderResult {
        let idx = await counter.next()
        return ProviderResult(json: replies[min(idx, replies.count - 1)])
    }
}

@MainActor
private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
    for _ in 0..<200 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
}

@Suite struct HistoryStoreTests {
    @Test func recordHistoryDefaultsTrueAndRoundTrips() throws {
        let legacy = try JSONDecoder().decode(SuggestionSettings.self, from: Data("{}".utf8))
        #expect(legacy.recordHistory == true)

        var settings = SuggestionSettings()
        settings.recordHistory = false
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(SuggestionSettings.self, from: encoded)
        #expect(decoded.recordHistory == false)
    }

    @Test func legacyLapisFieldsJSONDecodesCleanlyWithoutBreakingHistoryEntry() throws {
        let json = """
        {
          "id": "legacy-1",
          "createdAt": "2026-12-20T05:00:00Z",
          "language": "japanese",
          "originalDraft": "雨が降るがする",
          "acceptedText": "雨が降る気がする",
          "register": "casual",
          "cardStatus": "created",
          "ankiNoteID": 123,
          "ankiModel": "Lapis",
          "ankiDeck": "Japanese::Mining",
          "lapisFields": {"Expression": "気がする", "ExpressionFurigana": "気[き]がする"}
        }
        """
        let entry = try JSONDecoder().decode(HistoryEntry.self, from: Data(json.utf8))
        #expect(entry.id == "legacy-1")
        #expect(entry.ankiNoteID == 123)
        #expect(entry.ankiModel == "Lapis")
        #expect(entry.ankiDeck == "Japanese::Mining")
    }

    @Test func highlightedHTMLAndMiscInfoEscapeSafely() {
        let record = AcceptedSuggestionRecord(
            draft: "a < b & today",
            suggestion: Suggestion(
                text: "a < c & today",
                register: .casual,
                segments: [
                    SuggestionSpan(text: "a < ", changed: false),
                    SuggestionSpan(text: "c", changed: true),
                    SuggestionSpan(text: " & today", changed: false),
                ]
            ),
            language: .english,
            sourceKind: .intentRewrite,
            draftAssessment: .rewrite,
            draftReading: "Old reading <tag>",
            userIntent: "Want \"c\" & not b",
            intentDifference: "Used b instead of c",
            explanation: "Replace b with c",
            alternatives: [HistoryAlternative(text: "a < c today", register: .polite)],
            appID: "com.example.editor"
        )
        let entry = HistoryEntry.make(from: record, id: "entry-1", now: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(entry.changedSpans == ["c"])
        #expect(entry.highlightedSentenceHTML == "a &lt; <b>c</b> &amp; today")
        let misc = entry.suggestedMiscInfoHTML()
        #expect(misc.contains("原句：a &lt; b &amp; today"))
        #expect(misc.contains("原意：Want &quot;c&quot; &amp; not b"))
        #expect(misc.contains("偏差：Used b instead of c"))
        #expect(misc.contains("说明：Replace b with c"))
    }

    @Test @MainActor func engineCapturesFullMetadataBeforeCancelOnPolishAndIntentAccept() async throws {
        let suiteName = "nk-history-engine-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var settings = SuggestionSettings()
        settings.enabled = true
        settings.consent = true
        settings.language = .japanese
        settings.registerPreference = .both
        settings.debounceMilliseconds = 0

        let prompt = try PromptBuilder()
        let engine = SuggestionEngine(budget: DailyBudget(defaults: defaults), prompt: prompt)
        let snapshot = DraftSnapshot(text: "今日は雨が降るがする", fieldID: "f1", appID: "com.example.app")

        let polishJSON = """
        {"assessment":"rewrite","reading":"今天可能会下雨","suggestions":[
          {"text":"今日は雨が降る気がする","register":"casual","segments":[{"text":"今日は雨が降る","changed":false},{"text":"気がする","changed":true}]},
          {"text":"今日は雨が降る気がします","register":"polite","segments":[{"text":"今日は雨が降る","changed":false},{"text":"気がします","changed":true}]}
        ]}
        """
        let explainJSON = #"{"explanation":"表示主观感觉要用「気がする」。"}"#

        // 1. Polish acceptance with explanation.
        let polishProvider = StubSuggestionProvider(replies: [polishJSON, explainJSON])
        engine.update(snapshot, settings: settings, provider: polishProvider, explicit: true)
        await waitUntil { engine.status == .ready }
        engine.explain(index: 0, provider: polishProvider)
        await waitUntil {
            if case .ready? = engine.explanations["今日は雨が降る気がする"] { return true }
            return false
        }
        let record = engine.acceptWithRecord(index: 0, current: snapshot)
        #expect(record != nil)
        #expect(record?.draft == snapshot.text)
        #expect(record?.suggestion.text == "今日は雨が降る気がする")
        #expect(record?.sourceKind == .polish)
        #expect(record?.draftReading == "今天可能会下雨")
        #expect(record?.explanation == "表示主观感觉要用「気がする」。")
        #expect(record?.alternatives == [HistoryAlternative(text: "今日は雨が降る気がします", register: .polite)])
        #expect(record?.appID == "com.example.app")
        #expect(engine.status == .idle)
        #expect(engine.suggestions.isEmpty)

        // 2. Dismissed check yields no record.
        let dismissProvider = StubSuggestionProvider(replies: [polishJSON])
        engine.update(snapshot, settings: settings, provider: dismissProvider, explicit: true)
        await waitUntil { engine.status == .ready }
        engine.dismiss()
        #expect(engine.acceptWithRecord(index: 0, current: snapshot) == nil)

        // 3. Intent rewrite acceptance captures intent + difference + explanation.
        let intentSnapshot = DraftSnapshot(text: "昨日は雨が降るがする", fieldID: "f2", appID: "com.example.app")
        let intentPolishJSON = """
        {"assessment":"rewrite","reading":"昨天可能会下雨","suggestions":[
          {"text":"昨日は雨が降る気がする","register":"casual","segments":[{"text":"昨日は雨が降る","changed":false},{"text":"気がする","changed":true}]}
        ]}
        """
        let intentJSON = """
        {"match":"mismatch","difference":"原句缺少「気」。","suggestions":[
          {"text":"昨日は雨が降りそうな気がする","register":"casual","segments":[{"text":"昨日は雨が","changed":false},{"text":"降りそうな気がする","changed":true}]},
          {"text":"昨日は雨が降りそうな気がします","register":"polite","segments":[{"text":"昨日は雨が","changed":false},{"text":"降りそうな気がします","changed":true}]}
        ]}
        """
        let intentProvider = StubSuggestionProvider(replies: [intentPolishJSON, intentJSON, explainJSON])
        engine.update(intentSnapshot, settings: settings, provider: intentProvider, explicit: true)
        await waitUntil { engine.status == .ready }
        engine.checkIntent("我主观感觉好像要下雨了", provider: intentProvider)
        await waitUntil {
            if case .ready = engine.intentState { return true }
            return false
        }
        engine.explainIntentSuggestion(index: 0, provider: intentProvider)
        await waitUntil {
            if case .ready? = engine.explanations["昨日は雨が降りそうな気がする"] { return true }
            return false
        }
        let intentRecord = engine.acceptIntentWithRecord(index: 0, current: intentSnapshot)
        #expect(intentRecord?.sourceKind == .intentRewrite)
        #expect(intentRecord?.userIntent == "我主观感觉好像要下雨了")
        #expect(intentRecord?.intentDifference == "原句缺少「気」。")
        #expect(intentRecord?.explanation == "表示主观感觉要用「気がする」。")
        #expect(intentRecord?.alternatives == [HistoryAlternative(text: "昨日は雨が降りそうな気がします", register: .polite)])
        #expect(engine.intentState == .idle)
    }

    #if os(macOS)
    @Test func historyStoreRoundTripDeduplicatesAndUpdatesStatus() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nk-history-\(UUID().uuidString)", isDirectory: true)
        let dir = root.appendingPathComponent("store", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = HistoryStore(directory: dir)
        let first = HistoryEntry(
            id: "id-1",
            createdAt: "2026-12-20T01:00:00Z",
            language: .japanese,
            originalDraft: "今日は雨が降るがする",
            acceptedText: "今日は雨が降る気がする",
            register: .casual,
            segments: [
                SuggestionSpan(text: "今日は雨が降る", changed: false),
                SuggestionSpan(text: "気がする", changed: true),
            ],
            changedSpans: ["気がする"],
            highlightedSentenceHTML: "今日は雨が降る<b>気がする</b>",
            draftReading: "今天会下雨",
            alternatives: []
        )
        try store.record(first)

        // Permissions: directory 0700, file 0600.
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: dir.path)
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        #expect((dirAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        #expect((fileAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        // Duplicate pending entry merges explanation & moves to top instead of duplicating.
        var enriched = first
        enriched.id = "id-2"
        enriched.createdAt = "2026-12-20T02:00:00Z"
        enriched.explanation = "表达主观感觉。"
        try store.record(enriched)

        let loaded = try store.load()
        #expect(loaded.count == 1)
        #expect(loaded[0].id == "id-1")
        #expect(loaded[0].createdAt == "2026-12-20T02:00:00Z")
        #expect(loaded[0].explanation == "表达主观感觉。")

        // Status update records ankiNoteID and exportedAt.
        try store.updateStatus(id: "id-1", status: .created, ankiNoteID: 123456789, note: "Added")
        let updated = try store.load()
        #expect(updated[0].cardStatus == .created)
        #expect(updated[0].ankiNoteID == 123456789)
        #expect(updated[0].exportedAt != nil)
        #expect(updated[0].note == "Added")

        try store.remove(id: "id-1")
        #expect(try store.load().isEmpty)
    }

    @Test func ignoredEntryStaysIgnoredOnRepeatAcceptUntilRestored() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nk-history-ignore-\(UUID().uuidString)", isDirectory: true)
        let dir = root.appendingPathComponent("store", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = HistoryStore(directory: dir)
        let first = HistoryEntry(
            id: "ign-1",
            createdAt: "2026-12-20T01:00:00Z",
            language: .japanese,
            originalDraft: "今日は雨が降るがする",
            acceptedText: "今日は雨が降る気がする",
            register: .casual,
            segments: [
                SuggestionSpan(text: "今日は雨が降る", changed: false),
                SuggestionSpan(text: "気がする", changed: true),
            ],
            changedSpans: ["気がする"],
            highlightedSentenceHTML: "今日は雨が降る<b>気がする</b>",
            alternatives: []
        )
        try store.record(first)
        #expect(try store.load().first?.cardStatus == .pending)

        try store.updateStatus(id: "ign-1", status: .skipped, note: "Already known")

        var repeatAccept = first
        repeatAccept.id = "ign-2"
        repeatAccept.originalDraft = "今日は雨が降るきがする"
        repeatAccept.createdAt = "2026-12-20T03:00:00Z"
        repeatAccept.explanation = "表达主观感觉。"
        let stored = try store.record(repeatAccept)
        #expect(stored.id == "ign-1")
        #expect(stored.cardStatus == .skipped)

        let loaded = try store.load()
        #expect(loaded.count == 1)
        #expect(loaded[0].cardStatus == .skipped)
        #expect(loaded[0].originalDraft == "今日は雨が降るきがする")
        #expect(loaded[0].createdAt == "2026-12-20T03:00:00Z")
        #expect(loaded[0].explanation == "表达主观感觉。")
        #expect(loaded[0].note == "Already known")
        #expect(loaded.filter { $0.cardStatus == .pending }.isEmpty)

        try store.updateStatus(id: "ign-1", status: .pending)
        #expect(try store.load()[0].cardStatus == .pending)
    }

    @Test func pendingAndCreatedDeduplicationAndBatchHelpers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nk-history-batch-\(UUID().uuidString)", isDirectory: true)
        let dir = root.appendingPathComponent("store", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = HistoryStore(directory: dir)
        let p1 = HistoryEntry(
            id: "p1",
            createdAt: "2026-12-20T01:00:00Z",
            language: .japanese,
            originalDraft: "今日は雨が降るがする",
            acceptedText: "今日は雨が降る気がする",
            register: .casual,
            segments: [
                SuggestionSpan(text: "今日は雨が降る", changed: false),
                SuggestionSpan(text: "気がする", changed: true),
            ],
            changedSpans: ["気がする"],
            highlightedSentenceHTML: "今日は雨が降る<b>気がする</b>",
            alternatives: []
        )
        try store.record(p1)

        // Pending dedup merges different typo draft sharing same acceptedText.
        var p2 = p1
        p2.id = "p2"
        p2.originalDraft = "今日は雨が降るきがする"
        p2.createdAt = "2026-12-20T02:00:00Z"
        p2.explanation = "主观感觉用「気がする」。"
        let merged = try store.record(p2)
        #expect(merged.id == "p1")
        let afterPendingMerge = try store.load()
        #expect(afterPendingMerge.count == 1)
        #expect(afterPendingMerge[0].cardStatus == .pending)
        #expect(afterPendingMerge[0].originalDraft == "今日は雨が降るきがする")
        #expect(afterPendingMerge[0].explanation == "主观感觉用「気がする」。")

        // Created exact repeat keeps `.created` and preserves `ankiNoteID`.
        try store.updateStatus(id: "p1", status: .created, ankiNoteID: 42)
        var exactRepeat = p2
        exactRepeat.id = "p3"
        exactRepeat.createdAt = "2026-12-20T03:00:00Z"
        let keptCreated = try store.record(exactRepeat)
        #expect(keptCreated.id == "p1")
        #expect(keptCreated.cardStatus == .created)
        #expect(keptCreated.ankiNoteID == 42)

        // Different draft producing same already-created acceptedText enters `.pending`.
        var newMistake = p1
        newMistake.id = "p4"
        newMistake.originalDraft = "今日は雨が降る気がするかも"
        newMistake.createdAt = "2026-12-20T04:00:00Z"
        try store.record(newMistake)
        #expect(store.pendingCount() == 1)

        // Add a skipped entry and test updateAll + clear(status:) + replaceAll undo.
        var skipped = p1
        skipped.id = "s1"
        skipped.acceptedText = "明日は晴れる気がする"
        skipped.cardStatus = .skipped
        var snapshot = try store.load()
        snapshot.append(skipped)
        try store.replaceAll(snapshot)
        #expect(try store.load().count == 3)

        try store.updateAll(from: .pending, to: .created)
        #expect(store.pendingCount() == 0)
        #expect(try store.load().filter { $0.cardStatus == .created }.count == 2)
        #expect(try store.load().filter { $0.cardStatus == .skipped }.count == 1)

        try store.clear(status: .created)
        let remaining = try store.load()
        #expect(remaining.count == 1)
        #expect(remaining[0].id == "s1")

        // Undo restore via replaceAll.
        try store.replaceAll(snapshot)
        #expect(try store.load().count == 3)
        #expect(store.pendingCount() == 1)
    }

    @Test func ankiModelAndDeckDecodeAndBatchIDStatusUpdate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nk-history-model-\(UUID().uuidString)", isDirectory: true)
        let dir = root.appendingPathComponent("store", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let json = """
        {
          "version": 1,
          "entries": [
            {
              "id": "m1",
              "createdAt": "2026-12-20T05:00:00Z",
              "language": "japanese",
              "originalDraft": "出口を探すうちに道が迷ってしまった。",
              "acceptedText": "出口を探しているうちに道に迷ってしまった。",
              "register": "casual",
              "cardStatus": "created",
              "ankiNoteID": 777,
              "ankiModel": "Basic",
              "ankiDeck": "Japanese::Grammar",
              "note": "うちに vs ているうちに"
            },
            {
              "id": "m2",
              "createdAt": "2026-12-20T06:00:00Z",
              "language": "english",
              "originalDraft": "get a better estimate",
              "acceptedText": "end up with a distorted estimate",
              "register": "casual",
              "cardStatus": "pending"
            },
            {
              "id": "m3",
              "createdAt": "2026-12-20T07:00:00Z",
              "language": "japanese",
              "originalDraft": "雨が降るがする",
              "acceptedText": "雨が降る気がする",
              "register": "casual",
              "cardStatus": "pending"
            }
          ]
        }
        """
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = HistoryStore(directory: dir)
        try Data(json.utf8).write(to: store.fileURL)

        let loaded = try store.load()
        #expect(loaded[0].ankiModel == "Basic")
        #expect(loaded[0].ankiDeck == "Japanese::Grammar")
        #expect(loaded[0].ankiNoteID == 777)

        let encoded = try JSONEncoder().encode(loaded[0])
        let roundTripped = try JSONDecoder().decode(HistoryEntry.self, from: encoded)
        #expect(roundTripped.ankiModel == "Basic")
        #expect(roundTripped.ankiDeck == "Japanese::Grammar")

        try store.updateStatus(ids: ["m2", "m3"], status: .skipped)
        let updated = try store.load()
        #expect(updated.first(where: { $0.id == "m1" })?.cardStatus == .created)
        #expect(updated.first(where: { $0.id == "m2" })?.cardStatus == .skipped)
        #expect(updated.first(where: { $0.id == "m3" })?.cardStatus == .skipped)
    }

    @Test func historyStoreRejectsSymlinkTargets() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nk-hist-sym-\(UUID().uuidString)", isDirectory: true)
        let dir = root.appendingPathComponent("store", isDirectory: true)
        let decoy = root.appendingPathComponent("decoy.json")
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: decoy)

        let store = HistoryStore(directory: dir)
        try FileManager.default.createSymbolicLink(at: store.fileURL, withDestinationURL: decoy)

        let entry = HistoryEntry(
            id: "sym-1",
            createdAt: "2026-12-20T01:00:00Z",
            language: .english,
            originalDraft: "hello world",
            acceptedText: "hi world",
            register: .casual,
            segments: [SuggestionSpan(text: "hi", changed: true), SuggestionSpan(text: " world", changed: false)],
            changedSpans: ["hi"],
            highlightedSentenceHTML: "<b>hi</b> world",
            alternatives: []
        )
        do {
            try store.record(entry)
            Issue.record("Expected HistoryStoreError.insecurePath for symlinked history.json")
        } catch let error as HistoryStoreError {
            if case .insecurePath = error {} else { Issue.record("Unexpected error: \(error)") }
        }
        #expect(try String(contentsOf: decoy, encoding: .utf8) == "{}")
    }

    @Test func agentInstructionAdaptsToLanguageAndKeepsLapisAndYomitanOptional() {
        let englishEntry = HistoryEntry(
            id: "en-1",
            createdAt: "2026-12-20T05:00:00Z",
            language: .english,
            originalDraft: "We may get a better estimate.",
            acceptedText: "We may end up with a distorted estimate.",
            register: .casual,
            segments: [
                SuggestionSpan(text: "We may ", changed: false),
                SuggestionSpan(text: "end up with a distorted", changed: true),
                SuggestionSpan(text: " estimate.", changed: false),
            ],
            changedSpans: ["end up with a distorted"],
            highlightedSentenceHTML: "We may <b>end up with a distorted</b> estimate.",
            alternatives: []
        )
        let japaneseEntry = HistoryEntry(
            id: "ja-1",
            createdAt: "2026-12-20T06:00:00Z",
            language: .japanese,
            originalDraft: "今日は雨が降るがする",
            acceptedText: "今日は雨が降る気がする",
            register: .casual,
            segments: [
                SuggestionSpan(text: "今日は雨が降る", changed: false),
                SuggestionSpan(text: "気がする", changed: true),
            ],
            changedSpans: ["気がする"],
            highlightedSentenceHTML: "今日は雨が降る<b>気がする</b>",
            alternatives: []
        )

        #expect(HistoryStore.agentCardInstruction(for: [], cliPath: "/cli", historyPath: "/h.json") == "")

        let enPrompt = HistoryStore.agentCardInstruction(for: [englishEntry], cliPath: "/cli", historyPath: "/h.json")
        #expect(enPrompt.contains("anki-info"))
        #expect(enPrompt.contains("add-note"))
        #expect(enPrompt.contains("export-tsv --output"))
        #expect(!enPrompt.localizedCaseInsensitiveContains("lapis"))
        #expect(!enPrompt.localizedCaseInsensitiveContains("yomitan"))

        let jaPrompt = HistoryStore.agentCardInstruction(for: [japaneseEntry], cliPath: "/cli", historyPath: "/h.json")
        #expect(jaPrompt.contains("不要预设固定模板"))
        #expect(jaPrompt.contains("Lapis"))
        #expect(jaPrompt.contains("完全可选"))
        #expect(jaPrompt.contains("yomitan_api_unreachable"))

        let mixedPrompt = HistoryStore.agentCardInstruction(for: [englishEntry, japaneseEntry], cliPath: "/cli", historyPath: "/h.json")
        #expect(mixedPrompt.contains("en-1"))
        #expect(mixedPrompt.contains("ja-1"))
        #expect(mixedPrompt.contains("不要预设固定模板"))
        #expect(mixedPrompt.contains("Lapis"))
        #expect(mixedPrompt.contains("yomitan_api_unreachable"))
    }

    @Test @MainActor func standaloneAppControlsDefaultsAndUpdates() {
        let defaults = StandaloneAppControls()
        #expect(defaults.isConfigured == false)
        #expect(defaults.launchAtLogin == false)
        #expect(defaults.shortcutsSummary == "")

        var toggled: Bool?
        var openedShortcuts = false
        let configured = StandaloneAppControls(
            isConfigured: true,
            launchAtLogin: true,
            shortcutsSummary: "⌃⌥J · ⌃⌥⇧J",
            onToggleLaunchAtLogin: { enabled in
                toggled = enabled
                return nil
            },
            onOpenShortcutSettings: {
                openedShortcuts = true
            }
        )
        #expect(configured.isConfigured == true)
        #expect(configured.launchAtLogin == true)
        #expect(configured.shortcutsSummary == "⌃⌥J · ⌃⌥⇧J")
        #expect(configured.onToggleLaunchAtLogin?(false) == nil)
        #expect(toggled == false)
        configured.onOpenShortcutSettings?()
        #expect(openedShortcuts == true)

        var recorded: (HelperShortcut, HelperShortcut)?
        var recordingState: Bool?
        var openedAccessibility = false
        let extended = StandaloneAppControls(
            isConfigured: true,
            launchAtLogin: false,
            checkShortcut: .check,
            selectShortcut: .selectAndCheck,
            accessibilityGranted: true,
            onUpdateShortcuts: { check, select in
                recorded = (check, select)
                return nil
            },
            onSetShortcutRecording: { recordingState = $0 },
            onOpenAccessibilitySettings: { openedAccessibility = true }
        )
        #expect(extended.checkShortcut == .check)
        #expect(extended.selectShortcut == .selectAndCheck)
        #expect(extended.accessibilityGranted == true)
        extended.onSetShortcutRecording?(true)
        #expect(recordingState == true)
        #expect(extended.onUpdateShortcuts?(HelperShortcut(keyCode: 34, modifiers: HelperShortcut.control | HelperShortcut.option), .selectAndCheck) == nil)
        #expect(recorded?.0.label == "⌃⌥I")
        extended.onOpenAccessibilitySettings?()
        #expect(openedAccessibility == true)
    }

    @Test func normalizeForStandaloneHelperEnforcesInvariants() {
        var settings = SuggestionSettings()
        settings.consent = false
        settings.enabled = false
        settings.disabledSuggestionLanguages = ["chinese", "english"]
        settings.minimumLength = 8
        settings.blockedApps = ["com.example.app"]
        settings.normalizeForStandaloneHelper()
        #expect(settings.consent == true)
        #expect(settings.enabled == true)
        #expect(settings.disabledSuggestionLanguages.isEmpty)
        #expect(settings.minimumLength == 1)
        #expect(settings.blockedApps.isEmpty)
    }

    @Test func providerExampleModelIDsAreNonEmptyAndWhitespaceFree() {
        for kind in ProviderKind.allCases {
            #expect(!kind.exampleModelID.isEmpty)
            #expect(!kind.exampleModelID.contains(where: { $0.isWhitespace || $0.isNewline }))
        }
    }

    @Test @MainActor func dailyBudgetUsedTodayTracksCurrentDayOnly() {
        let suiteName = "nk-budget-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let budget = DailyBudget(defaults: defaults)
        let day1 = Date(timeIntervalSince1970: 1_760_000_000)
        let day2 = day1.addingTimeInterval(86_400)
        #expect(budget.usedToday(now: day1) == 0)
        #expect(budget.reserve(3, limit: 10, now: day1) == true)
        #expect(budget.usedToday(now: day1) == 3)
        #expect(budget.usedToday(now: day2) == 0)
        #expect(budget.reserve(2, limit: 10, now: day2) == true)
        #expect(budget.usedToday(now: day2) == 2)
    }

    @Test func batchRemoveDeletesOnlySelectedIDs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nk-hist-rm-\(UUID().uuidString)", isDirectory: true)
        let dir = root.appendingPathComponent("store", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = HistoryStore(directory: dir)
        for id in ["r1", "r2", "r3"] {
            try store.record(HistoryEntry(
                id: id,
                createdAt: "2026-12-21T01:00:00Z",
                language: .english,
                originalDraft: "draft \(id)",
                acceptedText: "accepted \(id)",
                register: .casual,
                segments: [SuggestionSpan(text: "accepted \(id)", changed: true)],
                changedSpans: ["accepted \(id)"],
                highlightedSentenceHTML: "<b>accepted \(id)</b>",
                alternatives: []
            ))
        }
        try store.remove(ids: ["r1", "r3"])
        let remaining = try store.load()
        #expect(remaining.map(\.id) == ["r2"])
    }
    #endif
}
