#if os(macOS)
import AppKit
import SwiftUI
import Testing
import NaturalSuggestCore
import NaturalSuggestUI

@MainActor struct SuggestionCardLayoutTests {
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
}
#endif
