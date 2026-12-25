#if os(macOS)
import AppKit
import SwiftUI
import Testing
import NaturalSuggestCore
import NaturalSuggestUI

@Suite(.serialized) @MainActor struct SuggestionCardLayoutTests {
    @Test(arguments: [1, 5, 10])
    func realHostingViewKeepsTheSuggestionListVisible(_ count: Int) async throws {
        let rows = (0..<count).map { index in
            Suggestion(text: "この映画はとても怖い \(index)", register: index < 3 ? .casual : .polite,
                       segments: [.init(text: "この映画はとても", changed: false), .init(text: "怖い \(index)", changed: true)])
        }
        let card = SuggestionCard(status: .ready, suggestions: rows, language: .japanese, original: "この映画はとても恐怖",
                                  accept: { _ in }, explain: { _ in }, dismiss: {})
        let host = PanelContentView(rootView: card, maximumHeight: 280)
        host.setFrameSize(host.fittingSize)
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(25))
        }
        // Header + footer alone are under 80 points. Candidates must remain visible after preferences settle.
        #expect(host.fittingSize.height > 100)
        #expect(host.fittingSize.height <= 280)
    }
    @Test func fiveShortSuggestionsDoNotReserveAnEmptyExtraRow() throws {
        let rows = (0..<5).map { Suggestion(text: "この映画はとても怖い \($0)", register: $0 < 3 ? .casual : .polite) }
        let card = SuggestionCard(status: .ready, suggestions: rows, language: .japanese, original: "この映画はとても恐怖",
                                  accept: { _ in }, explain: { _ in }, dismiss: {})
        let host = PanelContentView(rootView: card, maximumHeight: 640)
        host.setFrameSize(host.fittingSize); host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.height > 180)
        #expect(host.fittingSize.height < 330)
    }
    @Test func aLongExplanationScrollsInsteadOfGrowingOffScreen() {
        let row = Suggestion(text: "この映画はとても怖い", register: .casual)
        let card = SuggestionCard(status: .ready, suggestions: [row], language: .japanese, original: "この映画はとても恐怖",
                                  explanations: [row.text: .ready(String(repeating: "説明の長い文章です。", count: 100))], explainedIndex: 0,
                                  accept: { _ in }, explain: { _ in }, dismiss: {})
        let host = PanelContentView(rootView: card, maximumHeight: 280)
        host.setFrameSize(host.fittingSize); host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.height <= 280)
        #expect((host.documentView?.frame.height ?? 0) > host.contentSize.height)
    }
    @Test func naturalDraftWithoutSuggestionsStillShowsReadingCardAndIntentEntry() {
        let card = SuggestionCard(status: .natural, suggestions: [], language: .japanese, original: "写真が欲しいですか？",
                                  draftReading: "对方通常会理解为「你想要照片吗？」",
                                  accept: { _ in }, explain: { _ in }, dismiss: {},
                                  submitIntent: { _ in })
        let host = PanelContentView(rootView: card, maximumHeight: 640)
        host.setFrameSize(host.fittingSize); host.layoutSubtreeIfNeeded()
        // Full card width and enough vertical room for header + reading + "我想表达…" entry + footer.
        #expect(host.fittingSize.width >= 470)
        #expect(host.fittingSize.height > 110)
        #expect(host.fittingSize.height < 260)
    }
    @Test func intentDifferenceAndRewritesStayBoundedAndScrollWhenLong() {
        let rewrites = [
            Suggestion(text: "写真撮ろうか？", register: .casual),
            Suggestion(text: "写真を撮りましょうか？", register: .polite)
        ]
        let report = ResponseValidator.IntentReport(
            match: .mismatch,
            difference: String(repeating: "原句问的是对方是否想要照片，想表达主动帮忙拍照需要换用「撮る」。", count: 12),
            suggestions: rewrites,
            receivedCount: 2
        )
        let card = SuggestionCard(status: .natural, suggestions: rewrites, language: .japanese, original: "写真が欲しいですか？",
                                  draftReading: "对方通常会理解为「你想要照片吗？」",
                                  intentState: .ready(intent: "要不要我帮你拍照片？", report: report),
                                  showingIntentSuggestions: true, canReturnToOriginal: false,
                                  accept: { _ in }, explain: { _ in }, dismiss: {},
                                  submitIntent: { _ in }, clearIntent: {})
        let host = PanelContentView(rootView: card, maximumHeight: 280)
        host.setFrameSize(host.fittingSize); host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.height <= 280)
        #expect((host.documentView?.frame.height ?? 0) > host.contentSize.height)
    }
    @Test func panelContentViewNotifiesWhenIntentResultsExpandTheCard() async throws {
        @MainActor final class LiveState: ObservableObject {
            @Published var suggestions: [Suggestion] = []
            @Published var intentState: IntentCheckState = .idle
            @Published var showingIntent = false
        }
        struct LiveHost: View {
            @ObservedObject var state: LiveState
            var body: some View {
                SuggestionCard(status: .natural, suggestions: state.suggestions, language: .japanese, original: "写真が欲しいですか？",
                               draftReading: "对方通常会理解为「你想要照片吗？」",
                               intentState: state.intentState, showingIntentSuggestions: state.showingIntent,
                               accept: { _ in }, explain: { _ in }, dismiss: {},
                               submitIntent: { _ in }, clearIntent: {})
            }
        }
        let state = LiveState()
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        var resizeCalls = 0
        var host: PanelContentView<LiveHost>!
        host = PanelContentView(rootView: LiveHost(state: state), maximumHeight: 640) {
            resizeCalls += 1
            let size = host.fittingSize
            panel.setFrame(NSRect(origin: .zero, size: size), display: false)
        }
        panel.contentView = host
        let initialSize = host.fittingSize
        panel.setFrame(NSRect(origin: .zero, size: initialSize), display: false)
        host.layoutSubtreeIfNeeded()

        state.intentState = .loading("你想要拍照吗")
        try await Task.sleep(for: .milliseconds(80))
        let loadingHeight = panel.frame.height

        let rewrites = [
            Suggestion(text: "写真撮りたい?", register: .casual),
            Suggestion(text: "写真を撮りたいですか?", register: .polite)
        ]
        state.suggestions = rewrites
        state.showingIntent = true
        state.intentState = .ready(intent: "你想要拍照吗", report: .init(
            match: .mismatch,
            difference: "「欲しい」问的是要不要得到照片；想问对方是否想拍照，应改用「撮る」。",
            suggestions: rewrites,
            receivedCount: 2
        ))
        try await Task.sleep(for: .milliseconds(120))
        #expect(resizeCalls >= 2)
        #expect(panel.frame.height > loadingHeight + 80)
        #expect(abs(panel.frame.height - host.fittingSize.height) <= 1)
    }
    @Test func fullRewriteDoesNotTurnEntireCandidateSolidBlue() {
        let partial: [SuggestionSpan] = [
            .init(text: "The reliability is high, ", changed: false),
            .init(text: "but there is a positive bias", changed: true),
            .init(text: ".", changed: false)
        ]
        #expect(HighlightedSuggestion.shouldHighlight(partial))

        let allChanged: [SuggestionSpan] = [
            .init(text: "It's consistent overall, around 1049 to 1051", changed: true),
            .init(text: ".", changed: false)
        ]
        #expect(!HighlightedSuggestion.shouldHighlight(allChanged))
        #expect(HighlightedSuggestion.resolvedSpans(
            "It's consistent overall, but the readings come out a bit high—around 1049 to 1051 rather than the expected 1000.",
            original: "The reliability is high, while there is a bias towards positivity.",
            segments: nil,
            language: .english
        ) == nil)
    }
    @Test func missingOrDegenerateAISegmentsFallBackToSemanticWordDiff() {
        let draft = "今日は雨が降るがする"
        let candidate = "今日は雨が降りそうな気がする"
        let expected: [SuggestionSpan] = [
            .init(text: "今日は雨が", changed: false),
            .init(text: "降りそうな気", changed: true),
            .init(text: "がする", changed: false)
        ]
        #expect(HighlightedSuggestion.resolvedSpans(candidate, original: draft, segments: nil, language: .japanese) == expected)
        #expect(HighlightedSuggestion.resolvedSpans(candidate, original: draft, segments: [.init(text: candidate, changed: true)], language: .japanese) == expected)
        #expect(HighlightedSuggestion.resolvedSpans(candidate, original: draft, segments: [.init(text: candidate, changed: false)], language: .japanese) == expected)

        // Valid informative AI segments still take precedence over local diff.
        let aiPreferred: [SuggestionSpan] = [
            .init(text: "今日は雨が降る", changed: false),
            .init(text: "気がする", changed: true)
        ]
        #expect(HighlightedSuggestion.resolvedSpans("今日は雨が降る気がする", original: draft, segments: aiPreferred, language: .japanese) == aiPreferred)
        #expect(HighlightedSuggestion.resolvedSpans(candidate, original: draft, enabled: false, segments: nil, language: .japanese) == nil)
    }
    @Test func unsupportedDraftExpandsToCardWithIntentEntryWhenSubmitIntentProvided() {
        let withIntent = SuggestionCard(status: .unsupportedDraft, suggestions: [], language: .english,
                                        original: "two whiskers are each 55; 109",
                                        accept: { _ in }, explain: { _ in }, dismiss: {},
                                        submitIntent: { _ in }, clearIntent: {})
        let cardHost = PanelContentView(rootView: withIntent, maximumHeight: 640)
        cardHost.setFrameSize(cardHost.fittingSize); cardHost.layoutSubtreeIfNeeded()
        #expect(cardHost.fittingSize.width == 480)
        #expect(cardHost.fittingSize.height >= 90 && cardHost.fittingSize.height <= 180)

        let withoutIntent = SuggestionCard(status: .unsupportedDraft, suggestions: [], language: .english,
                                           original: "two whiskers are each 55; 109",
                                           accept: { _ in }, explain: { _ in }, dismiss: {})
        let pillHost = PanelContentView(rootView: withoutIntent, maximumHeight: 640)
        pillHost.setFrameSize(pillHost.fittingSize); pillHost.layoutSubtreeIfNeeded()
        #expect(pillHost.fittingSize.height < cardHost.fittingSize.height)
    }

    @Test func inlineSecureKeyFieldClearCancelAndCommitFlows() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nk-keyfield-\(UUID().uuidString)", isDirectory: true)
        let credDir = root.appendingPathComponent("creds", isDirectory: true)
        let suiteName = "nk-keyfield-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suiteName)
        }

        let store = LocalCredentialStore(directory: credDir, machineSecret: Data("keyfield-test-secret".utf8))
        let model = SuggestionModel(defaults: defaults, credentialStore: store)
        model.settings.provider = .deepSeek
        #expect(model.saveKey("sk-original", for: .deepSeek))

        let view = NaturalSettingsView(model: model, page: .provider)
        let hosting = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 480),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting

        func pump(_ cycles: Int = 5) {
            hosting.layoutSubtreeIfNeeded()
            for _ in 0..<cycles {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            hosting.layoutSubtreeIfNeeded()
        }

        func findPair(in view: NSView) -> (NSSecureTextField, NSButton)? {
            if let field = view.subviews.compactMap({ $0 as? NSSecureTextField }).first,
               let button = view.subviews.compactMap({ $0 as? NSButton }).first {
                return (field, button)
            }
            for sub in view.subviews {
                if let pair = findPair(in: sub) { return pair }
            }
            return nil
        }

        pump(8)
        let (field, clearButton) = try #require(findPair(in: hosting))
        let sentinel = String(repeating: "\u{2063}", count: 12)
        #expect(field.stringValue == sentinel)
        #expect(!clearButton.isHidden)
        #expect(field.currentEditor() == nil)

        // 1. Unfocused click ⊗ -> Esc restores saved key and sentinel mask.
        clearButton.performClick(nil)
        pump()
        #expect(store.hasKey(ProviderKind.deepSeek.rawValue))
        #expect(try store.read(ProviderKind.deepSeek.rawValue) == "sk-original")
        let editor1 = try #require(field.currentEditor())
        #expect(editor1.string.isEmpty)
        #expect(clearButton.isHidden)

        editor1.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        pump()
        #expect(try store.read(ProviderKind.deepSeek.rawValue) == "sk-original")
        #expect(field.stringValue == sentinel)
        #expect(!clearButton.isHidden)
        #expect(field.currentEditor() == nil)

        // 2. Unfocused click ⊗ -> type replacement -> Esc restores original key.
        clearButton.performClick(nil)
        pump()
        let editor2 = try #require(field.currentEditor())
        editor2.insertText("sk-replacement")
        pump()
        #expect(editor2.string == "sk-replacement")
        #expect(!clearButton.isHidden)
        #expect(try store.read(ProviderKind.deepSeek.rawValue) == "sk-original")

        editor2.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        pump()
        #expect(try store.read(ProviderKind.deepSeek.rawValue) == "sk-original")
        #expect(field.stringValue == sentinel)
        #expect(!clearButton.isHidden)
        #expect(field.currentEditor() == nil)

        // 3. Unfocused click ⊗ -> type replacement -> Return saves new key and masks it.
        clearButton.performClick(nil)
        pump()
        let editor3 = try #require(field.currentEditor())
        editor3.insertText("sk-replacement")
        pump()
        editor3.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        pump()
        #expect(try store.read(ProviderKind.deepSeek.rawValue) == "sk-replacement")
        #expect(field.stringValue == sentinel)
        #expect(!clearButton.isHidden)
        #expect(field.currentEditor() == nil)

        // 4. Unfocused click ⊗ -> Return deletes saved key.
        clearButton.performClick(nil)
        pump()
        let editor4 = try #require(field.currentEditor())
        editor4.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        pump()
        #expect(!store.hasKey(ProviderKind.deepSeek.rawValue))
        #expect(field.stringValue.isEmpty)
        #expect(clearButton.isHidden)
        #expect(field.currentEditor() == nil)
    }
}
#endif
