import SwiftUI
import NaturalSuggestCore

public struct SuggestionStatusIndicator: View {
    private let status: Diagnostics
    public init(status: Diagnostics) { self.status = status }
    public static func isVisible(_ status: Diagnostics) -> Bool {
        switch status {
        case .idle, .disabled, .ready, .filtered: false
        default: true
        }
    }
    private var symbol: String {
        switch status {
        case .natural: "checkmark.circle"
        case .waiting: "ellipsis"
        case .noSuggestions, .unsupportedDraft: "questionmark.circle"
        default: "exclamationmark.circle"
        }
    }
    private var color: Color {
        switch status {
        case .natural: .green
        case .waiting, .requesting, .noSuggestions, .unsupportedDraft: .secondary
        default: .orange
        }
    }
    public var body: some View {
        Group {
            if status == .requesting {
                ProgressView().controlSize(.small).scaleEffect(0.75)
            } else {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(color)
            }
        }.frame(width: 20, height: 20)
            .help(status.message).accessibilityLabel(status.message)
    }
}
