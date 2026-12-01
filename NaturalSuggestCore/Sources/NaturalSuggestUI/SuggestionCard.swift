import SwiftUI
import NaturalSuggestCore

/// The menu-bar helper's panel: a compact status pill while waiting, then one card with
/// the reader interpretation, optional intent clarification, suggestions, explanations and key hints.
public struct SuggestionCard: View {
    public let status: Diagnostics
    public let suggestions: [Suggestion]
    public let language: SuggestionLanguage
    public let original: String
    public let highlightChanges: Bool
    public let draftIsNatural: Bool
    public let draftReading: String?
    public let explanations: [String: ExplanationState]
    public let explainedIndex: Int?
    public let intentState: IntentCheckState
    public let showingIntentSuggestions: Bool
    public let canReturnToOriginal: Bool
    public let dragHandle: AnyView?
    public let accept: (Int) -> Void
    public let explain: (Int) -> Void
    public let dismiss: () -> Void
    public let submitIntent: ((String) -> Void)?
    public let clearIntent: (() -> Void)?
    public let onLayoutChange: (() -> Void)?
    public let onEndEditing: (() -> Void)?
    public let width: CGFloat
    @State private var hovered: Int?
    @State private var intentPromptHovered = false
    @State private var intentExpanded = false
    @State private var intentInput = ""
    @FocusState private var intentFieldFocused: Bool

    public init(status: Diagnostics, suggestions: [Suggestion], language: SuggestionLanguage, original: String, highlightChanges: Bool = true,
                draftIsNatural: Bool = false, draftReading: String? = nil, explanations: [String: ExplanationState] = [:], explainedIndex: Int? = nil,
                intentState: IntentCheckState = .idle, showingIntentSuggestions: Bool = false, canReturnToOriginal: Bool = false,
                dragHandle: AnyView? = nil, width: CGFloat = 480,
                accept: @escaping (Int) -> Void, explain: @escaping (Int) -> Void, dismiss: @escaping () -> Void,
                submitIntent: ((String) -> Void)? = nil, clearIntent: (() -> Void)? = nil,
                onLayoutChange: (() -> Void)? = nil, onEndEditing: (() -> Void)? = nil) {
        self.status = status; self.suggestions = suggestions; self.language = language; self.original = original
        self.highlightChanges = highlightChanges; self.draftIsNatural = draftIsNatural; self.draftReading = draftReading
        self.explanations = explanations; self.explainedIndex = explainedIndex
        self.intentState = intentState; self.showingIntentSuggestions = showingIntentSuggestions; self.canReturnToOriginal = canReturnToOriginal
        self.dragHandle = dragHandle
        self.accept = accept; self.explain = explain; self.dismiss = dismiss
        self.submitIntent = submitIntent; self.clearIntent = clearIntent
        self.onLayoutChange = onLayoutChange; self.onEndEditing = onEndEditing
        self.width = width
    }

    private static let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    private var showsCard: Bool {
        !suggestions.isEmpty || status == .ready || status == .natural || (draftReading?.isEmpty == false) || intentState != .idle
    }

    private var isIntentLoading: Bool {
        if case .loading = intentState { return true }
        return false
    }

    private var trimmedIntentInput: String {
        intentInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasUncheckedIntentInput: Bool {
        guard !trimmedIntentInput.isEmpty else { return false }
        if case .ready(let checked, _) = intentState, checked == trimmedIntentInput { return false }
        return true
    }

    private var intentInputOpen: Bool { intentExpanded || intentState != .idle }

    public var body: some View {
        Group {
            if showsCard { card } else { statusPill }
        }
        .background(.regularMaterial, in: Self.shape)
        .overlay(Self.shape.strokeBorder(Color.primary.opacity(0.1)))
        .onChange(of: original) { _ in
            intentExpanded = false
            intentInput = ""
        }
        .onChange(of: intentState) { state in
            switch state {
            case .loading(let intent), .ready(let intent, _), .failed(let intent, _):
                if intentInput.isEmpty { intentInput = intent }
                if case .ready(_, let report) = state, !report.suggestions.isEmpty {
                    intentFieldFocused = false
                    onEndEditing?()
                }
            case .idle:
                break
            }
            notifyLayoutChange()
        }
    }

    private func notifyLayoutChange() {
        DispatchQueue.main.async { onLayoutChange?() }
    }

    private func openIntentInput() {
        intentExpanded = true
        notifyLayoutChange()
        DispatchQueue.main.async { intentFieldFocused = true }
    }

    private func closeIntentInput() {
        intentFieldFocused = false
        intentExpanded = false
        onEndEditing?()
        if intentState != .idle { clearIntent?() }
        notifyLayoutChange()
    }

    private func submitCurrentIntent() {
        let trimmed = intentInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isIntentLoading else { return }
        submitIntent?(trimmed)
        notifyLayoutChange()
    }

    private var closeButton: some View {
        Button(action: dismiss) {
            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).help(UIText.t("关闭") + " (Esc)").accessibilityLabel(UIText.t("关闭"))
    }

    /// Waiting and errors without a reading: as wide as the message, at most one card wide.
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
            header
            Divider()
            if let reading = draftReading, !reading.isEmpty {
                readingBanner(reading)
                Divider()
            }
            if intentInputOpen {
                intentSection
                if !suggestions.isEmpty || (!showingIntentSuggestions && status != .natural && status != .ready) { Divider() }
            }
            if !suggestions.isEmpty {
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
            } else if !showingIntentSuggestions && status != .natural && status != .ready {
                HStack(spacing: 6) {
                    SuggestionStatusIndicator(status: status)
                    Text(status.message).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
            }
            if submitIntent != nil && !intentInputOpen {
                if !suggestions.isEmpty || (!showingIntentSuggestions && status != .natural && status != .ready) { Divider() }
                intentPromptRow
            }
            Divider()
            Text(suggestions.isEmpty ? UIText.t("Esc 关闭") : UIText.t("按数字键采用 · ⌥+数字查看解释 · Esc 关闭"))
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 7)
        }.frame(width: width)
    }

    private var header: some View {
        HStack(spacing: 6) {
            if let dragHandle { dragHandle }
            if showingIntentSuggestions {
                Image(systemName: "text.badge.checkmark").foregroundStyle(Color.accentColor)
                Text(UIText.t("按原意改写")).foregroundStyle(.secondary)
            } else if draftIsNatural {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(UIText.t("原句语法通顺，也可以换个语气：")).foregroundStyle(.secondary)
            } else if status == .natural {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(UIText.t("原句语法通顺")).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if showingIntentSuggestions, canReturnToOriginal, let clearIntent {
                Button {
                    intentFieldFocused = false
                    intentExpanded = false
                    onEndEditing?()
                    clearIntent()
                    notifyLayoutChange()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.uturn.backward").font(.system(size: 10, weight: .semibold))
                        Text(UIText.t("返回原建议"))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
            }
            closeButton
        }.font(.system(size: 12)).padding(.horizontal, 4).padding(.vertical, 2)
    }

    private func readingBanner(_ reading: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "quote.bubble")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            Text(reading)
                .font(.callout)
                .foregroundStyle(showingIntentSuggestions ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
    }

    private var intentPromptRow: some View {
        Button(action: openIntentInput) {
            HStack(spacing: 6) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
                Text(UIText.t("我想表达…"))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Text(UIText.t("补充原意以核对差别"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(intentPromptHovered ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4).padding(.vertical, 3)
        .onHover { intentPromptHovered = $0 }
    }

    private var intentSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                TextField(UIText.t("用中文等熟悉的语言填写你想表达的意思…"), text: $intentInput)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($intentFieldFocused)
                    .onSubmit { submitCurrentIntent() }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.05)))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(intentFieldFocused ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.14), lineWidth: 1))
                if hasUncheckedIntentInput || isIntentLoading {
                    Button(action: submitCurrentIntent) {
                        Text(UIText.t("核对"))
                            .font(.callout.weight(.medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(trimmedIntentInput.isEmpty || isIntentLoading)
                }
                Button(action: closeIntentInput) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(UIText.t("收起"))
                .accessibilityLabel(UIText.t("收起"))
            }
            intentFeedback
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    @ViewBuilder private var intentFeedback: some View {
        switch intentState {
        case .idle:
            EmptyView()
        case .loading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(UIText.t("正在核对原意…"))
            }
            .font(.callout).foregroundStyle(.secondary)
        case .failed(_, let error):
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).padding(.top, 1)
                Text(error.message).font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(UIText.t("重试")) { submitCurrentIntent() }
                    .buttonStyle(.plain).font(.callout.weight(.medium)).foregroundStyle(Color.accentColor)
            }
        case .ready(_, let report):
            if report.match == .unsupported {
                Label(UIText.t("未能核对这段原意，请直接描述你想表达的意思"), systemImage: "questionmark.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: report.match == .match ? "checkmark.circle.fill" : "arrow.left.arrow.right.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(report.match == .match ? Color.green : Color.accentColor)
                            .padding(.top, 2)
                        Text(report.difference)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((report.match == .match ? Color.green : Color.accentColor).opacity(0.08)))
                    if report.match == .mismatch && report.suggestions.isEmpty && report.receivedCount > 0 {
                        Label(Diagnostics.rejectedSuggestions(report.receivedCount).message, systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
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
