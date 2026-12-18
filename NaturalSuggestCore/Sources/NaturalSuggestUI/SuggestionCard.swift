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
    public let retry: (() -> Void)?
    public let submitIntent: ((String) -> Void)?
    public let clearIntent: (() -> Void)?
    public let onLayoutChange: (() -> Void)?
    public let onEndEditing: (() -> Void)?
    public let width: CGFloat
    @State private var hovered: Int?
    @State private var closeHovered = false
    @State private var returnHovered = false
    @State private var retryHovered = false
    @State private var intentPromptHovered = false
    @State private var intentExpanded = false
    @State private var intentInput = ""
    @FocusState private var intentFieldFocused: Bool

    public init(status: Diagnostics, suggestions: [Suggestion], language: SuggestionLanguage, original: String, highlightChanges: Bool = true,
                draftIsNatural: Bool = false, draftReading: String? = nil, explanations: [String: ExplanationState] = [:], explainedIndex: Int? = nil,
                intentState: IntentCheckState = .idle, showingIntentSuggestions: Bool = false, canReturnToOriginal: Bool = false,
                dragHandle: AnyView? = nil, width: CGFloat = 480,
                accept: @escaping (Int) -> Void, explain: @escaping (Int) -> Void, dismiss: @escaping () -> Void,
                retry: (() -> Void)? = nil,
                submitIntent: ((String) -> Void)? = nil, clearIntent: (() -> Void)? = nil,
                onLayoutChange: (() -> Void)? = nil, onEndEditing: (() -> Void)? = nil) {
        self.status = status; self.suggestions = suggestions; self.language = language; self.original = original
        self.highlightChanges = highlightChanges; self.draftIsNatural = draftIsNatural; self.draftReading = draftReading
        self.explanations = explanations; self.explainedIndex = explainedIndex
        self.intentState = intentState; self.showingIntentSuggestions = showingIntentSuggestions; self.canReturnToOriginal = canReturnToOriginal
        self.dragHandle = dragHandle
        self.accept = accept; self.explain = explain; self.dismiss = dismiss; self.retry = retry
        self.submitIntent = submitIntent; self.clearIntent = clearIntent
        self.onLayoutChange = onLayoutChange; self.onEndEditing = onEndEditing
        self.width = width
    }

    private static let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    private var showsCard: Bool {
        !suggestions.isEmpty || status == .ready || status == .natural
            || (status == .unsupportedDraft && submitIntent != nil)
            || (draftReading?.isEmpty == false) || intentState != .idle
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
        .overlay(Self.shape.strokeBorder(Color.primary.opacity(0.11), lineWidth: 1))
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
        let trimmed = trimmedIntentInput
        guard !trimmed.isEmpty, !isIntentLoading else { return }
        submitIntent?(trimmed)
        notifyLayoutChange()
    }

    private var hairline: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 0.5)
            .padding(.horizontal, 12)
    }

    private var closeButton: some View {
        Button(action: dismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(closeHovered ? .primary : .secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(closeHovered ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { closeHovered = $0 }
        .help(UIText.t("关闭") + " (Esc)")
        .accessibilityLabel(UIText.t("关闭"))
    }

    private func retryButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(UIText.t("重试"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color.accentColor.opacity(retryHovered ? 0.17 : 0.1)))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { retryHovered = $0 }
    }

    /// Waiting and errors without a reading: as wide as the message, at most one card wide.
    private var statusPill: some View {
        HStack(spacing: 6) {
            if let dragHandle { dragHandle }
            SuggestionStatusIndicator(status: status == .idle ? .requesting : status)
            Text(status == .idle || status == .waiting ? UIText.t("正在获取建议…") : status.message)
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            if status.isRetryable, let retry { retryButton(retry) }
            closeButton
        }
        .padding(.vertical, 5).padding(.leading, 4).padding(.trailing, 6)
        .frame(maxWidth: width, alignment: .leading)
    }

    private var showsInlineStatusRow: Bool {
        !showingIntentSuggestions && status != .natural && status != .ready && status != .unsupportedDraft
    }

    private var card: some View {
        let hasContentAbovePrompt = (draftReading?.isEmpty == false) || !suggestions.isEmpty || showsInlineStatusRow
        return VStack(alignment: .leading, spacing: 0) {
            header
            hairline
            if let reading = draftReading, !reading.isEmpty {
                readingBanner(reading)
                if intentInputOpen || !suggestions.isEmpty || showsInlineStatusRow {
                    hairline
                }
            }
            if intentInputOpen {
                intentSection
                if !suggestions.isEmpty || showsInlineStatusRow { hairline }
            }
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(suggestions.prefix(SuggestionSettings.suggestionCountRange.upperBound).enumerated()), id: \.offset) { index, suggestion in
                        if index == 0 || suggestions[index - 1].register != suggestion.register {
                            Text(suggestion.register.interfaceTitle)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.secondary.opacity(0.85))
                                .padding(.horizontal, 10).padding(.top, index == 0 ? 4 : 10).padding(.bottom, 2)
                        }
                        row(index, suggestion)
                    }
                }.padding(.horizontal, 6).padding(.vertical, 6).fixedSize(horizontal: false, vertical: true)
            } else if showsInlineStatusRow {
                HStack(spacing: 6) {
                    SuggestionStatusIndicator(status: status)
                    Text(status.message).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if status.isRetryable, let retry {
                        Spacer(minLength: 8)
                        retryButton(retry)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
            if submitIntent != nil && !intentInputOpen {
                if hasContentAbovePrompt { hairline }
                intentPromptRow
            }
            hairline
            Text(suggestions.isEmpty ? UIText.t("Esc 关闭") : UIText.t("按数字键采用 · ⌥+数字查看解释 · Esc 关闭"))
                .font(.system(size: 11)).foregroundStyle(Color.secondary.opacity(0.82))
                .padding(.horizontal, 14).padding(.vertical, 7)
        }.frame(width: width)
    }

    private var header: some View {
        HStack(spacing: 6) {
            if let dragHandle { dragHandle }
            if showingIntentSuggestions {
                HStack(spacing: 5) {
                    Image(systemName: "text.badge.checkmark").font(.system(size: 10.5, weight: .semibold))
                    Text(UIText.t("按原意改写")).font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color.accentColor.opacity(0.11)))
            } else if draftIsNatural {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(.green)
                Text(UIText.t("原句语法通顺，也可以换个语气：")).foregroundStyle(.secondary)
            } else if status == .natural {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(.green)
                Text(UIText.t("原句语法通顺")).foregroundStyle(.secondary)
            } else if status == .unsupportedDraft {
                Image(systemName: "questionmark.circle").font(.system(size: 12)).foregroundStyle(.secondary)
                Text(status.message).foregroundStyle(.secondary)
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
                    HStack(spacing: 3.5) {
                        Image(systemName: "arrow.uturn.backward").font(.system(size: 9.5, weight: .semibold))
                        Text(UIText.t("返回原建议"))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(returnHovered ? .primary : .secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.primary.opacity(returnHovered ? 0.1 : 0.055)))
                }
                .buttonStyle(.plain)
                .onHover { returnHovered = $0 }
            }
            closeButton
        }
        .font(.system(size: 12))
        .padding(.horizontal, 6).padding(.vertical, 4)
    }

    private func readingBanner(_ reading: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "quote.bubble")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.secondary.opacity(0.85))
                .padding(.top, 2)
            Text(reading)
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(showingIntentSuggestions ? Color.secondary : Color.primary.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    private var intentPromptRow: some View {
        Button(action: openIntentInput) {
            HStack(spacing: 7) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                Text(UIText.t("我想表达…"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.9))
                Spacer(minLength: 0)
                Text(UIText.t("补充原意以核对差别"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondary.opacity(0.85))
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(intentPromptHovered ? 0.055 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 5).padding(.vertical, 4)
        .onHover { intentPromptHovered = $0 }
    }

    private var inputSurfaceColor: Color {
        #if os(macOS)
        Color(nsColor: .textBackgroundColor).opacity(0.75)
        #else
        Color.primary.opacity(0.05)
        #endif
    }

    private var intentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    TextField(UIText.t("用中文等熟悉的语言填写你想表达的意思…"), text: $intentInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($intentFieldFocused)
                        .onSubmit { submitCurrentIntent() }
                    Button(action: closeIntentInput) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.secondary.opacity(0.65))
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(UIText.t("收起"))
                    .accessibilityLabel(UIText.t("收起"))
                }
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(inputSurfaceColor))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(intentFieldFocused ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.14), lineWidth: 1))
                if hasUncheckedIntentInput || isIntentLoading {
                    Button(action: submitCurrentIntent) {
                        Text(UIText.t("核对"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(trimmedIntentInput.isEmpty || isIntentLoading)
                }
            }
            intentFeedback
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private func calloutNote(_ text: String, accent: Color) -> some View {
        HStack(alignment: .top, spacing: 9) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(accent.opacity(0.75))
                .frame(width: 2.5)
                .padding(.vertical, 1)
            Text(text)
                .font(.system(size: 12.5))
                .lineSpacing(2.5)
                .foregroundStyle(Color.primary.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.038)))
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
            .font(.system(size: 12.5)).foregroundStyle(.secondary)
            .padding(.horizontal, 2)
        case .failed(_, let error):
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).padding(.top, 1)
                Text(error.message).font(.system(size: 12.5)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(UIText.t("重试")) { submitCurrentIntent() }
                    .buttonStyle(.plain).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.accentColor)
            }
        case .ready(_, let report):
            if report.match == .unsupported {
                Label(UIText.t("未能核对这段原意，请直接描述你想表达的意思"), systemImage: "questionmark.circle")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    calloutNote(report.difference, accent: report.match == .match ? .green : .accentColor)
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
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                Button { accept(index) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        KeyCap(number: index + 1, active: active).padding(.top, 1)
                        HighlightedSuggestion.text(suggestion.text, original: original, enabled: highlightChanges, segments: suggestion.segments, language: language)
                            .font(.system(size: 14.5))
                            .lineSpacing(2.5)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button { explain(index) } label: {
                    Image(systemName: expanded ? "questionmark.circle.fill" : "questionmark.circle")
                        .font(.system(size: 13.5)).foregroundStyle(expanded ? Color.accentColor : Color.secondary)
                        .opacity(active ? 0.95 : 0.38)
                        .frame(width: 22, height: 22).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .help(UIText.t("为什么这样改？")).accessibilityLabel(UIText.t("解释第 %@ 条建议", "\(index + 1)"))
            }
            if expanded, let state = explanations[suggestion.text] {
                explanation(state).padding(.leading, 30)
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(active ? 0.055 : 0)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(active ? 0.07 : 0), lineWidth: 0.5))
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
                }
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.038)))
            case .ready(let text):
                calloutNote(text, accent: .accentColor)
            case .failed(let status):
                Label(status.message, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12.5)).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.08)))
            }
        }
    }
}

/// A suggestion number drawn like a key, hinting that the number key picks it.
private struct KeyCap: View {
    let number: Int
    var active: Bool = false
    var body: some View {
        Text("\(number)")
            .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
            .foregroundStyle(active ? .primary : .secondary)
            .frame(minWidth: 20, minHeight: 20)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(active ? 0.1 : 0.055)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(active ? 0.18 : 0.11), lineWidth: 0.5))
    }
}
