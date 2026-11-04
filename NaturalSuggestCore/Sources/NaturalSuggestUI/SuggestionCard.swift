import SwiftUI
import NaturalSuggestCore

/// The menu-bar helper's panel: a compact status pill while waiting, then one card with
/// the suggestions, their explanations and the key hints.
public struct SuggestionCard: View {
    public let status: Diagnostics
    public let suggestions: [Suggestion]
    public let language: SuggestionLanguage
    public let original: String
    public let highlightChanges: Bool
    public let draftIsNatural: Bool
    public let explanations: [String: ExplanationState]
    public let explainedIndex: Int?
    public let dragHandle: AnyView?
    public let accept: (Int) -> Void
    public let explain: (Int) -> Void
    public let dismiss: () -> Void
    public let maximumHeight: CGFloat
    public let width: CGFloat
    public let layoutChanged: (() -> Void)?
    @State private var measuredContentHeight: CGFloat?
    @State private var hovered: Int?

    public init(status: Diagnostics, suggestions: [Suggestion], language: SuggestionLanguage, original: String, highlightChanges: Bool = true,
                draftIsNatural: Bool = false, explanations: [String: ExplanationState] = [:], explainedIndex: Int? = nil, dragHandle: AnyView? = nil, maximumHeight: CGFloat = 640, width: CGFloat = 480, layoutChanged: (() -> Void)? = nil,
                accept: @escaping (Int) -> Void, explain: @escaping (Int) -> Void, dismiss: @escaping () -> Void) {
        self.status = status; self.suggestions = suggestions; self.language = language; self.original = original
        self.highlightChanges = highlightChanges; self.draftIsNatural = draftIsNatural
        self.explanations = explanations; self.explainedIndex = explainedIndex; self.dragHandle = dragHandle
        self.accept = accept; self.explain = explain; self.dismiss = dismiss
        self.maximumHeight = maximumHeight; self.width = width; self.layoutChanged = layoutChanged
    }

    private static let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    public var body: some View {
        Group {
            if suggestions.isEmpty { statusPill } else { card }
        }
        .background(.regularMaterial, in: Self.shape)
        .overlay(Self.shape.strokeBorder(Color.primary.opacity(0.1)))
    }

    private var closeButton: some View {
        Button(action: dismiss) {
            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).help(UIText.t("关闭") + " (Esc)").accessibilityLabel(UIText.t("关闭"))
    }

    /// Waiting, “no change needed” and errors: as wide as the message, at most one card wide.
    private var statusPill: some View {
        HStack(spacing: 6) {
            if let dragHandle { dragHandle }
            SuggestionStatusIndicator(status: status == .idle ? .requesting : status)
            Text(status == .idle || status == .waiting ? UIText.t("正在获取建议…") : status.message)
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            closeButton
        }
        .padding(.vertical, 4).padding(.leading, 2).padding(.trailing, 4)
        .frame(maxWidth: width, alignment: .leading)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if let dragHandle { dragHandle }
                if draftIsNatural {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(UIText.t("原句没有问题，也可以换个语气：")).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                closeButton
            }.font(.system(size: 12)).padding(.horizontal, 4).padding(.vertical, 2)
            Divider()
            ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(suggestions.prefix(SuggestionSettings.suggestionCountRange.upperBound).enumerated()), id: \.offset) { index, suggestion in
                    if index == 0 || suggestions[index - 1].register != suggestion.register {
                        Text(suggestion.register.interfaceTitle)
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.top, index == 0 ? 4 : 10).padding(.bottom, 2)
                    }
                    row(index, suggestion)
                }
            }.padding(6).fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: SuggestionContentHeight.self, value: proxy.size.height)
                })
            }
            .frame(height: min(measuredContentHeight ?? CGFloat(suggestions.count * 50 + Set(suggestions.map(\.register)).count * 28 + 12),
                               max(32, maximumHeight - 76)))
            .onPreferenceChange(SuggestionContentHeight.self) { height in
                let height = ceil(height)
                // An initial off-screen layout can publish the preference's zero default.
                // Feeding it back into the ScrollView collapses the list permanently.
                guard height.isFinite, height > 0, measuredContentHeight != height else { return }
                measuredContentHeight = height
                layoutChanged?()
            }
            Divider()
            Text(UIText.t("按数字键采用 · ⌥+数字查看解释 · Esc 关闭"))
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 7)
        }.frame(width: width)
    }

    private func row(_ index: Int, _ suggestion: Suggestion) -> some View {
        let expanded = explainedIndex == index
        let active = expanded || hovered == index
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Button { accept(index) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        KeyCap(number: index + 1).padding(.top, 1)
                        HighlightedSuggestion.text(suggestion.text, original: original, enabled: highlightChanges, segments: suggestion.segments)
                            .font(.system(size: 15)).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button { explain(index) } label: {
                    Image(systemName: expanded ? "questionmark.circle.fill" : "questionmark.circle")
                        .font(.system(size: 14)).foregroundStyle(expanded ? Color.accentColor : Color.secondary)
                        .opacity(active ? 1 : 0.45)
                        .frame(width: 22, height: 20).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .help(UIText.t("为什么这样改？")).accessibilityLabel(UIText.t("解释第 %@ 条建议", "\(index + 1)"))
            }
            if expanded, let state = explanations[suggestion.text] {
                explanation(state).padding(.leading, 28)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(active ? 0.06 : 0)))
        .onHover { inside in
            if inside { hovered = index } else if hovered == index { hovered = nil }
        }
    }

    private func explanation(_ state: ExplanationState) -> some View {
        Group {
            switch state {
            case .loading:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(UIText.t("正在解释…"))
                }.foregroundStyle(.secondary)
            case .ready(let text):
                Text(text).textSelection(.enabled)
            case .failed(let status):
                Label(status.message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.accentColor.opacity(0.09)))
    }
}

/// A suggestion number drawn like a key, hinting that the number key picks it.
private struct KeyCap: View {
    let number: Int
    var body: some View {
        Text("\(number)")
            .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(minWidth: 18, minHeight: 18)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
    }
}

private struct SuggestionContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
