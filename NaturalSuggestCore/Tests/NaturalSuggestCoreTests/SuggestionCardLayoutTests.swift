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
                                  maximumHeight: 280, accept: { _ in }, explain: { _ in }, dismiss: {})
        let host = NSHostingView(rootView: card)
        host.sizingOptions = [.intrinsicContentSize]
        host.setFrameSize(NSSize(width: 480, height: host.fittingSize.height))
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(25))
        }
        // Header + footer alone are under 80 points. Candidates must remain visible after preferences settle.
        #expect(host.fittingSize.height > 100)
        #expect(host.fittingSize.height <= 280)
    }
}
#endif
