import AppKit
import SwiftUI
import NaturalSuggestCore

/// Pages of the Mac settings window, shown as toolbar tabs.
public enum SettingsPage: String, CaseIterable, Identifiable, Sendable {
    case general, provider, languages, suggestions, advanced
    public var id: Self { self }
    public var title: String {
        switch self {
        case .general: UIText.t("通用")
        case .provider: UIText.t("服务商")
        case .languages: UIText.t("语言")
        case .suggestions: UIText.t("建议")
        case .advanced: UIText.t("高级")
        }
    }
    public var symbol: String {
        switch self {
        case .general: "gearshape"
        case .provider: "server.rack"
        case .languages: "globe"
        case .suggestions: "text.bubble"
        case .advanced: "slider.horizontal.3"
        }
    }
}

@MainActor
public final class StandaloneAppControls: ObservableObject {
    @Published public var isConfigured: Bool
    @Published public var launchAtLogin: Bool
    @Published public var shortcutsSummary: String
    @Published public var checkShortcut: HelperShortcut
    @Published public var selectShortcut: HelperShortcut
    @Published public var accessibilityGranted: Bool
    public var onToggleLaunchAtLogin: ((Bool) -> String?)?
    public var onOpenShortcutSettings: (() -> Void)?
    public var onUpdateShortcuts: ((HelperShortcut, HelperShortcut) -> String?)?
    public var onSetShortcutRecording: ((Bool) -> Void)?
    public var onOpenAccessibilitySettings: (() -> Void)?
    public var onRefresh: (() -> Void)?

    public init(
        isConfigured: Bool = false,
        launchAtLogin: Bool = false,
        shortcutsSummary: String = "",
        checkShortcut: HelperShortcut = .check,
        selectShortcut: HelperShortcut = .selectAndCheck,
        accessibilityGranted: Bool = false,
        onToggleLaunchAtLogin: ((Bool) -> String?)? = nil,
        onOpenShortcutSettings: (() -> Void)? = nil,
        onUpdateShortcuts: ((HelperShortcut, HelperShortcut) -> String?)? = nil,
        onSetShortcutRecording: ((Bool) -> Void)? = nil,
        onOpenAccessibilitySettings: (() -> Void)? = nil,
        onRefresh: (() -> Void)? = nil
    ) {
        self.isConfigured = isConfigured
        self.launchAtLogin = launchAtLogin
        self.shortcutsSummary = shortcutsSummary
        self.checkShortcut = checkShortcut
        self.selectShortcut = selectShortcut
        self.accessibilityGranted = accessibilityGranted
        self.onToggleLaunchAtLogin = onToggleLaunchAtLogin
        self.onOpenShortcutSettings = onOpenShortcutSettings
        self.onUpdateShortcuts = onUpdateShortcuts
        self.onSetShortcutRecording = onSetShortcutRecording
        self.onOpenAccessibilitySettings = onOpenAccessibilitySettings
        self.onRefresh = onRefresh
    }
}

private enum ShortcutSlot: Equatable {
    case check, select
}

private enum KeyDraft: Equatable {
    case unchanged
    case clear
    case update(String)
}

private final class PaddedSecureTextFieldCell: NSSecureTextFieldCell {
    var trailingInset: CGFloat = 0
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var inset = super.drawingRect(forBounds: rect)
        inset.size.width = max(0, inset.size.width - trailingInset)
        return inset
    }
}

private final class PaddedSecureTextField: NSSecureTextField {
    override class var cellClass: AnyClass? {
        get { PaddedSecureTextFieldCell.self }
        set {}
    }
}

private final class SecureKeyContainerView: NSView {
    let field = PaddedSecureTextField()
    let clearButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        field.isBordered = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.drawsBackground = true
        field.isEditable = true
        field.isSelectable = true
        field.focusRingType = .exterior
        field.alignment = .left
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.translatesAutoresizingMaskIntoConstraints = false

        clearButton.isBordered = false
        clearButton.bezelStyle = .inline
        clearButton.contentTintColor = .secondaryLabelColor
        clearButton.refusesFirstResponder = true
        clearButton.translatesAutoresizingMaskIntoConstraints = false

        addSubview(field)
        addSubview(clearButton)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor),
            field.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.topAnchor.constraint(equalTo: topAnchor),
            field.bottomAnchor.constraint(equalTo: bottomAnchor),
            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: 18),
            clearButton.heightAnchor.constraint(equalToConstant: 18)
        ])
    }

    required init?(coder: NSCoder) { nil }

    var currentText: String {
        field.currentEditor()?.string ?? field.stringValue
    }

    func updateClearVisibility() {
        let shouldShow = !currentText.isEmpty
        clearButton.isHidden = !shouldShow
        (field.cell as? PaddedSecureTextFieldCell)?.trailingInset = shouldShow ? 22 : 0
        field.needsDisplay = true
    }
}

/// Native rounded NSSecureTextField with an inline trailing clear (`⊗`) button.
/// Displays a non-secret sentinel bullet mask when configured; clicking `⊗` enters editing mode
/// with an empty buffer without deleting the saved key, Backspace clears the mask, Esc cancels
/// and restores the saved mask, and Return/blur commits.
private struct InlineSecureKeyField: NSViewRepresentable {
    static let sentinel = String(repeating: "\u{2063}", count: 12)

    let isConfigured: Bool
    let placeholder: String
    let clearTooltip: String
    let onDraftChange: (KeyDraft) -> Void
    let onSave: (String) -> Bool
    let onClear: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> SecureKeyContainerView {
        let container = SecureKeyContainerView()
        container.field.placeholderString = placeholder
        container.field.stringValue = isConfigured ? Self.sentinel : ""
        container.field.delegate = context.coordinator
        container.clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: clearTooltip)
        container.clearButton.toolTip = clearTooltip
        container.clearButton.target = context.coordinator
        container.clearButton.action = #selector(Coordinator.clearClicked)
        container.updateClearVisibility()
        context.coordinator.container = container
        return container
    }

    func updateNSView(_ nsView: SecureKeyContainerView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.container = nsView
        nsView.field.placeholderString = placeholder
        nsView.clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: clearTooltip)
        nsView.clearButton.toolTip = clearTooltip
        guard nsView.field.currentEditor() == nil, context.coordinator.pendingDraft == .unchanged else {
            nsView.updateClearVisibility()
            return
        }
        let target = isConfigured ? Self.sentinel : ""
        if nsView.field.stringValue != target {
            nsView.field.stringValue = target
        }
        nsView.updateClearVisibility()
    }

    static func dismantleNSView(_ nsView: SecureKeyContainerView, coordinator: Coordinator) {
        guard !coordinator.isCancelling, coordinator.pendingDraft != .unchanged else { return }
        coordinator.commitOnDismantle(nsView.field)
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: InlineSecureKeyField
        weak var container: SecureKeyContainerView?
        var pendingDraft: KeyDraft = .unchanged
        var isCancelling = false
        var isAdjustingText = false

        init(_ parent: InlineSecureKeyField) {
            self.parent = parent
        }

        private func setDraft(_ draft: KeyDraft) {
            pendingDraft = draft
            parent.onDraftChange(draft)
        }

        @objc func clearClicked() {
            guard let container else { return }
            let field = container.field
            isAdjustingText = true
            if let editor = field.currentEditor() {
                editor.string = ""
            } else {
                field.stringValue = ""
                _ = field.window?.makeFirstResponder(field)
                field.currentEditor()?.string = ""
            }
            isAdjustingText = false
            setDraft(parent.isConfigured ? .clear : .unchanged)
            container.updateClearVisibility()
        }

        func controlTextDidChange(_ obj: Notification) {
            guard !isCancelling, !isAdjustingText, let field = obj.object as? NSSecureTextField else { return }
            let raw = field.currentEditor()?.string ?? field.stringValue
            if raw == InlineSecureKeyField.sentinel {
                container?.updateClearVisibility()
                setDraft(.unchanged)
                return
            }
            if raw.allSatisfy({ $0 == "\u{2063}" }) {
                if !raw.isEmpty {
                    isAdjustingText = true
                    if let editor = field.currentEditor() {
                        editor.string = ""
                    } else {
                        field.stringValue = ""
                    }
                    isAdjustingText = false
                }
                container?.updateClearVisibility()
                setDraft(parent.isConfigured ? .clear : .unchanged)
                return
            }
            let cleaned = raw.replacingOccurrences(of: "\u{2063}", with: "")
            if cleaned != raw {
                isAdjustingText = true
                if let editor = field.currentEditor() {
                    editor.string = cleaned
                    editor.selectedRange = NSRange(location: (cleaned as NSString).length, length: 0)
                } else {
                    field.stringValue = cleaned
                }
                isAdjustingText = false
            }
            container?.updateClearVisibility()
            let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            setDraft(trimmed.isEmpty ? (parent.isConfigured ? .clear : .unchanged) : .update(trimmed))
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard let field = control as? NSSecureTextField else { return false }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                isCancelling = true
                let restored = parent.isConfigured ? InlineSecureKeyField.sentinel : ""
                textView.string = restored
                field.stringValue = restored
                setDraft(.unchanged)
                container?.updateClearVisibility()
                field.window?.makeFirstResponder(nil)
                isCancelling = false
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if field.window?.makeFirstResponder(nil) != true {
                    commit(field)
                }
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard !isCancelling, let field = obj.object as? NSSecureTextField else { return }
            commit(field)
        }

        func commitOnDismantle(_ field: NSSecureTextField) {
            commit(field)
        }

        private func commit(_ field: NSSecureTextField) {
            let raw = field.currentEditor()?.string ?? field.stringValue
            if raw == InlineSecureKeyField.sentinel && pendingDraft == .unchanged {
                container?.updateClearVisibility()
                setDraft(.unchanged)
                return
            }
            let trimmed = raw.replacingOccurrences(of: "\u{2063}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                if parent.isConfigured {
                    parent.onClear()
                }
                field.stringValue = ""
                container?.updateClearVisibility()
                setDraft(.unchanged)
            } else {
                let saved = parent.onSave(trimmed)
                if saved {
                    field.stringValue = InlineSecureKeyField.sentinel
                }
                container?.updateClearVisibility()
                setDraft(.unchanged)
            }
        }
    }
}

private final class RecorderAnchorView: NSView {}

private struct RecorderAnchor: NSViewRepresentable {
    let onUpdate: (NSView) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = RecorderAnchorView()
        DispatchQueue.main.async { onUpdate(view) }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onUpdate(nsView) }
    }
}

private struct ShortcutRecorderButton: View {
    let shortcut: HelperShortcut
    let isRecording: Bool
    let onStart: () -> Void
    let onCancel: () -> Void
    let onRecord: (HelperShortcut) -> Void

    @State private var anchorView: NSView?
    @State private var eventMonitor: Any?
    @State private var resignObserver: NSObjectProtocol?

    var body: some View {
        Button {
            if isRecording { onCancel() } else { onStart() }
        } label: {
            Text(isRecording ? UIText.t("按下快捷键…") : shortcut.label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isRecording ? Color.accentColor : Color.primary)
                .frame(minWidth: 76)
        }
        .buttonStyle(.bordered)
        .tint(isRecording ? .accentColor : nil)
        .background(RecorderAnchor { anchorView = $0 })
        .onChange(of: isRecording) { recording in
            if recording { installMonitors() } else { removeMonitors() }
        }
        .onAppear {
            if isRecording { installMonitors() }
        }
        .onDisappear {
            removeMonitors()
        }
    }

    private func installMonitors() {
        removeMonitors()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { event in
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                if let anchor = anchorView, let window = anchor.window, event.window === window {
                    let frameInWindow = anchor.convert(anchor.bounds, to: nil)
                    if frameInWindow.contains(event.locationInWindow) {
                        return event
                    }
                }
                onCancel()
                return event
            }
            let code = UInt32(event.keyCode)
            if [54, 55, 56, 57, 58, 59, 60, 61, 62, 63].contains(code) { return nil }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var modifiers: UInt32 = 0
            if flags.contains(.command) { modifiers |= HelperShortcut.command }
            if flags.contains(.shift) { modifiers |= HelperShortcut.shift }
            if flags.contains(.option) { modifiers |= HelperShortcut.option }
            if flags.contains(.control) { modifiers |= HelperShortcut.control }
            if code == 53 && (modifiers & (HelperShortcut.command | HelperShortcut.control | HelperShortcut.option)) == 0 {
                onCancel()
                return nil
            }
            onRecord(HelperShortcut(keyCode: code, modifiers: modifiers))
            return nil
        }
        if let window = anchorView?.window {
            resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { onCancel() }
            }
        }
    }

    private func removeMonitors() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        if let observer = resignObserver {
            NotificationCenter.default.removeObserver(observer)
            resignObserver = nil
        }
    }
}

@MainActor
private final class KeyDraftBox {
    var drafts: [ProviderKind: KeyDraft] = [:]
}

public struct NaturalSettingsView: View {
    @ObservedObject private var model: SuggestionModel
    @ObservedObject private var standaloneControls: StandaloneAppControls
    @State private var hasLoadedSettings = false
    @State private var keyDraftBox = KeyDraftBox()
    @State private var compatibilityTarget: ProviderKind?
    @State private var recordingSlot: ShortcutSlot?
    @State private var shortcutError = ""
    @State private var dailyCapText = ""
    @State private var lastNonZeroCap = 200
    private let page: SettingsPage?

    public init(model: SuggestionModel, page: SettingsPage? = nil, standaloneControls: StandaloneAppControls = StandaloneAppControls()) {
        self.model = model
        self.page = page
        self.standaloneControls = standaloneControls
    }

    private func configuration(_ kind: ProviderKind) -> Binding<ProviderConfiguration> {
        Binding(get: { model.settings.configuration(for: kind) }, set: { model.settings.setConfiguration($0, for: kind) })
    }

    public var body: some View {
        if let page {
            pageView(page)
        } else {
            TabView {
                ForEach(SettingsPage.allCases) { page in
                    pageView(page).tabItem { Label(page.title, systemImage: page.symbol) }.tag(page)
                }
            }
        }
    }

    /// Fixed-size scrollable page so switching tabs and toggling options never resizes the window.
    private func pageView(_ page: SettingsPage) -> some View {
        Form { pageContent(page) }
            .formStyle(.grouped)
            .id(model.settings.interfaceLanguage)
            .frame(width: 560, height: 480)
            .onAppear {
                if !hasLoadedSettings { model.reload(); hasLoadedSettings = true }
                if model.settings.dailyCap > 0 {
                    lastNonZeroCap = model.settings.dailyCap
                    dailyCapText = String(model.settings.dailyCap)
                }
            }
            .onDisappear {
                commitAllKeyDrafts()
                if recordingSlot != nil { stopRecording() }
            }
            .onChange(of: model.settings.dailyCap) { newValue in
                if newValue > 0 {
                    lastNonZeroCap = newValue
                    let formatted = String(newValue)
                    if dailyCapText != formatted { dailyCapText = formatted }
                }
            }
            .onChange(of: model.settings.provider) { _ in
                commitAllKeyDrafts()
                model.settingsMessage = ""
            }
    }

    private func startRecording(_ slot: ShortcutSlot) {
        shortcutError = ""
        let wasRecording = recordingSlot != nil
        recordingSlot = slot
        if !wasRecording { standaloneControls.onSetShortcutRecording?(true) }
    }
    private func stopRecording() {
        let wasRecording = recordingSlot != nil
        recordingSlot = nil
        if wasRecording { standaloneControls.onSetShortcutRecording?(false) }
    }
    private func handleRecordedShortcut(_ candidate: HelperShortcut, for slot: ShortcutSlot) {
        stopRecording()
        guard candidate.isValid else {
            shortcutError = UIText.t("请选择字母或数字，并搭配 Control、Option 或 Command；不要使用常用编辑快捷键。")
            return
        }
        let nextCheck = slot == .check ? candidate : standaloneControls.checkShortcut
        let nextSelect = slot == .select ? candidate : standaloneControls.selectShortcut
        shortcutError = standaloneControls.onUpdateShortcuts?(nextCheck, nextSelect) ?? ""
    }

    private func statusBadge(ok: Bool, okText: String, warnText: String, warnSymbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: ok ? "checkmark.circle.fill" : warnSymbol)
                .foregroundStyle(ok ? Color.green : Color.orange)
            Text(ok ? okText : warnText)
                .font(.callout)
                .foregroundStyle(ok ? Color.primary : Color.orange)
        }
    }

    private func sectionFooter(_ text: String, color: Color = .secondary) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func commitAllKeyDrafts() {
        for kind in ProviderKind.allCases {
            switch keyDraftBox.drafts[kind] ?? .unchanged {
            case .unchanged:
                continue
            case .clear:
                model.deleteKey(kind)
                keyDraftBox.drafts[kind] = .unchanged
            case .update(let raw):
                _ = model.saveKey(raw, for: kind)
                keyDraftBox.drafts[kind] = .unchanged
            }
        }
    }

    @ViewBuilder private func apiKeyRow(for kind: ProviderKind) -> some View {
        HStack(alignment: .center) {
            Text(UIText.t("API 密钥"))
            Spacer(minLength: 16)
            InlineSecureKeyField(
                isConfigured: model.hasConfiguredKey(for: kind),
                placeholder: UIText.t("粘贴 API 密钥…"),
                clearTooltip: UIText.t("清除"),
                onDraftChange: { keyDraftBox.drafts[kind] = $0 },
                onSave: { model.saveKey($0, for: kind) },
                onClear: { model.deleteKey(kind) }
            )
            .id(kind)
            .frame(width: 240, height: 22)
        }
    }

    @ViewBuilder private func compatibilityControls(for kind: ProviderKind) -> some View {
        let config = configuration(kind)
        Picker(UIText.t("协议"), selection: config.apiProtocol) {
            Text(UIText.t("OpenAI 兼容")).tag(ProviderProtocol.chatCompletions)
            Text("Claude Messages").tag(ProviderProtocol.anthropicMessages)
        }
        if config.wrappedValue.apiProtocol == .chatCompletions {
            Picker(UIText.t("JSON 格式"), selection: config.responseMode) {
                Text(UIText.t("自动")).tag(JSONResponseMode.automatic)
                Text("JSON Schema").tag(JSONResponseMode.schema)
                Text("JSON Object").tag(JSONResponseMode.object)
                Text(UIText.t("仅提示词")).tag(JSONResponseMode.prompt)
            }
            Picker(UIText.t("长度参数"), selection: config.tokenParameter) {
                Text(UIText.t("自动")).tag(TokenParameter.automatic)
                Text("max_tokens").tag(TokenParameter.maxTokens)
                Text("max_completion_tokens").tag(TokenParameter.maxCompletionTokens)
            }
        }
        Toggle(UIText.t("自定义随机度"), isOn: Binding(
            get: { config.wrappedValue.temperature != nil },
            set: { config.wrappedValue.temperature = $0 ? 0.3 : nil }
        ))
        if config.wrappedValue.temperature != nil {
            LabeledContent(UIText.t("随机度数值")) {
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { config.wrappedValue.temperature ?? 0.3 },
                            set: { config.wrappedValue.temperature = $0 }
                        ),
                        in: 0...1,
                        step: 0.05
                    )
                    .frame(width: 150)
                    Text(String(format: "%.2f", config.wrappedValue.temperature ?? 0.3))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                }
            }
        }
    }

    @ViewBuilder private func pageContent(_ page: SettingsPage) -> some View {
        switch page {
        case .general:
            Section {
                LabeledContent(UIText.t("检查当前句")) {
                    ShortcutRecorderButton(
                        shortcut: standaloneControls.checkShortcut,
                        isRecording: recordingSlot == .check,
                        onStart: { startRecording(.check) },
                        onCancel: { stopRecording() },
                        onRecord: { handleRecordedShortcut($0, for: .check) }
                    )
                }
                LabeledContent(UIText.t("全选并检查")) {
                    ShortcutRecorderButton(
                        shortcut: standaloneControls.selectShortcut,
                        isRecording: recordingSlot == .select,
                        onStart: { startRecording(.select) },
                        onCancel: { stopRecording() },
                        onRecord: { handleRecordedShortcut($0, for: .select) }
                    )
                }
            } header: {
                Text(UIText.t("全局快捷键"))
            } footer: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if !shortcutError.isEmpty {
                        Text(shortcutError).font(.caption).foregroundStyle(.red)
                    } else {
                        Text(UIText.t("有选区查选区，否则查光标所在句。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if standaloneControls.checkShortcut != .check || standaloneControls.selectShortcut != .selectAndCheck {
                        Button(UIText.t("恢复默认")) {
                            stopRecording()
                            shortcutError = standaloneControls.onUpdateShortcuts?(.check, .selectAndCheck) ?? ""
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }
            }
            Section {
                LabeledContent(UIText.t("辅助功能权限")) {
                    HStack(spacing: 8) {
                        statusBadge(
                            ok: standaloneControls.accessibilityGranted,
                            okText: UIText.t("已授权"),
                            warnText: UIText.t("未授权"),
                            warnSymbol: "exclamationmark.triangle.fill"
                        )
                        if !standaloneControls.accessibilityGranted {
                            Button(UIText.t("打开设置…")) {
                                standaloneControls.onOpenAccessibilitySettings?()
                            }
                        }
                    }
                }
                Toggle(UIText.t("登录时自动启动"), isOn: Binding(
                    get: { standaloneControls.launchAtLogin },
                    set: { enabled in
                        if let err = standaloneControls.onToggleLaunchAtLogin?(enabled) {
                            model.settingsMessage = err
                        }
                    }
                ))
            } header: {
                Text(UIText.t("系统与权限"))
            } footer: {
                if !standaloneControls.accessibilityGranted {
                    sectionFooter(UIText.t("用于读取选中文本并原位替换。"))
                }
            }
            Section {
                Picker(UIText.t("界面语言"), selection: $model.settings.interfaceLanguage) {
                    ForEach(InterfaceLanguage.allCases, id: \.self) { language in Text(language.title).tag(language) }
                }
                Toggle(UIText.t("记录改写历史"), isOn: $model.settings.recordHistory)
            } header: {
                Text(UIText.t("界面与历史"))
            } footer: {
                sectionFooter(UIText.t("仅保存已采纳的改写；仅在按快捷键时发送当前句（最多 200 字）。"))
            }
        case .provider:
            let activeKind = model.settings.provider
            let activeConfig = configuration(activeKind)
            let defaultURL = activeKind.defaultConfiguration.baseURL
            let urlPrompt = defaultURL.isEmpty ? "https://api.example.com/v1" : defaultURL
            let trimmedURL = activeConfig.wrappedValue.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let isHTTP = trimmedURL.lowercased().hasPrefix("http://")
            let hasCustomBuiltinURL = activeKind != .custom && trimmedURL != defaultURL
            Section {
                Picker(UIText.t("服务商"), selection: $model.settings.provider) {
                    ForEach(ProviderKind.allCases, id: \.self) { kind in Text(kind.title).tag(kind) }
                }
                TextField(UIText.t("接口地址"), text: activeConfig.baseURL, prompt: Text(verbatim: urlPrompt))
                TextField(UIText.t("API 模型 ID"), text: activeConfig.fastModel, prompt: Text(UIText.t("例如 %@", activeKind.exampleModelID)))
                if activeKind == .qwen || activeKind == .deepSeek {
                    Toggle(UIText.t("非思考模式"), isOn: activeConfig.disableThinking)
                }
            } header: {
                Text(UIText.t("服务商与模型"))
            } footer: {
                if isHTTP || hasCustomBuiltinURL {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        if isHTTP {
                            Text(UIText.t("HTTP 为明文传输，仅建议用于本机或可信局域网。"))
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Spacer(minLength: 8)
                        if hasCustomBuiltinURL {
                            Button(UIText.t("恢复默认地址")) {
                                activeConfig.wrappedValue.baseURL = defaultURL
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        }
                    }
                }
            }
            let configured = model.hasConfiguredKey(for: activeKind)
            let hasURL = !trimmedURL.isEmpty
            let hasModel = !activeConfig.wrappedValue.fastModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasKey = configured
            let isTesting = model.connectionTestState == .testing
            let canTest = hasURL && hasModel && !isTesting
            let prerequisiteHint: String = {
                if !hasURL { return UIText.t("请先填写接口地址") }
                if !hasModel { return UIText.t("请先填写模型 ID") }
                if !hasKey { return UIText.t("请先配置密钥") }
                return ""
            }()
            Section {
                apiKeyRow(for: activeKind)
                LabeledContent(UIText.t("连接测试")) {
                    HStack(spacing: 8) {
                        if !prerequisiteHint.isEmpty {
                            Text(prerequisiteHint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else {
                            switch model.connectionTestState {
                            case .idle:
                                EmptyView()
                            case .testing:
                                HStack(spacing: 5) {
                                    ProgressView().controlSize(.small)
                                    Text(UIText.t("正在测试…"))
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            case .succeeded(let seconds):
                                HStack(spacing: 4) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                    Text(String(format: UIText.t("连接成功（%.2f 秒）"), seconds))
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                        .lineLimit(1)
                                }
                            case .failed:
                                HStack(spacing: 4) {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.red)
                                    Text(UIText.t("连接失败"))
                                        .font(.callout)
                                        .foregroundStyle(.red)
                                        .lineLimit(1)
                                }
                            }
                        }
                        Button(UIText.t("测试")) {
                            NSApp.windows.forEach { window in
                                if window.firstResponder != nil && window.firstResponder !== window {
                                    _ = window.makeFirstResponder(nil)
                                }
                            }
                            commitAllKeyDrafts()
                            guard model.hasConfiguredKey(for: activeKind) else { return }
                            model.testConnection()
                        }
                        .disabled(!canTest)
                    }
                }
            } header: {
                Text(UIText.t("密钥与连接"))
            } footer: {
                if !model.settingsMessage.isEmpty {
                    sectionFooter(model.settingsMessage, color: .red)
                } else if case .failed(let diagnostics) = model.connectionTestState, prerequisiteHint.isEmpty {
                    sectionFooter(diagnostics.message, color: .red)
                } else {
                    sectionFooter(UIText.t("密钥在本机加密保存，更新应用免输系统密码。"))
                }
            }
        case .languages:
            Section {
                Picker(UIText.t("检查语言"), selection: Binding(get: { model.settings.autoLanguage ? "auto" : model.settings.language.rawValue }, set: { value in
                    model.settings.autoLanguage = value == "auto"
                    if let language = SuggestionLanguage(rawValue: value) { model.settings.language = language }
                })) {
                    Text(UIText.t("自动")).tag("auto")
                    ForEach(SuggestionLanguage.available, id: \.self) { language in Text(language.title).tag(language.rawValue) }
                }
                if model.settings.autoLanguage {
                    Picker(UIText.t("默认回退语言"), selection: $model.settings.language) {
                        ForEach(SuggestionLanguage.available, id: \.self) { language in Text(language.title).tag(language) }
                    }
                }
            } header: {
                Text(UIText.t("目标语言"))
            } footer: {
                if model.settings.autoLanguage {
                    sectionFooter(UIText.t("自动识别每句语种；纯汉字短句等难以区分时按回退语言处理。"))
                }
            }
            Section {
                Picker(UIText.t("AI解释语言"), selection: $model.settings.explanationLanguage) {
                    ForEach(InterfaceLanguage.allCases, id: \.self) { language in Text(language.title).tag(language) }
                }
            } header: {
                Text(UIText.t("解释语言"))
            } footer: {
                sectionFooter(UIText.t("用于原句释义、原意核对与修改说明。"))
            }
        case .suggestions:
            Section {
                Picker(UIText.t("语体"), selection: $model.settings.registerPreference) {
                    Text(UIText.t("口语与礼貌")).tag(RegisterPreference.both)
                    Text(UIText.t("仅口语")).tag(RegisterPreference.friendsCasual)
                    Text(!model.settings.autoLanguage && model.settings.language == .japanese ? UIText.t("仅敬语") : UIText.t("仅礼貌")).tag(RegisterPreference.politeCasual)
                }
                if model.settings.registerPreference != .politeCasual {
                    Toggle(UIText.t("原句通顺时也给口语版"), isOn: $model.settings.casualForCorrectDrafts)
                }
                Picker(UIText.t("网络用语"), selection: $model.settings.slangLevel) {
                    Text(UIText.t("无")).tag(SlangLevel.off); Text(UIText.t("轻度")).tag(SlangLevel.light); Text(UIText.t("流行")).tag(SlangLevel.trendy)
                }
                if model.settings.language == .japanese || model.settings.autoLanguage {
                    Picker(UIText.t("日语方言"), selection: $model.settings.dialect) {
                        ForEach(Dialect.allCases, id: \.self) { dialect in Text(dialect.title).tag(dialect) }
                    }
                }
            } header: {
                Text(UIText.t("表达风格"))
            } footer: {
                if model.settings.registerPreference != .politeCasual {
                    sectionFooter(UIText.t("原句已通顺时默认仅提供更礼貌的说法。"))
                }
            }
            Section(UIText.t("候选显示")) {
                Toggle(UIText.t("标出改动"), isOn: $model.settings.highlightChanges)
                LabeledContent(UIText.t("建议数量上限")) {
                    HStack(spacing: 8) {
                        Text("\(model.settings.suggestionLimit)")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 18, alignment: .trailing)
                        Stepper("", value: $model.settings.maximumSuggestions, in: SuggestionSettings.suggestionCountRange)
                            .labelsHidden()
                    }
                }
            }
        case .advanced:
            Section {
                Toggle(UIText.t("增强浏览器与 Electron 应用定位"), isOn: $model.settings.enableManualAccessibility)
            } header: {
                Text(UIText.t("取词与定位"))
            } footer: {
                sectionFooter(UIText.t("改善 Chrome、VS Code 等应用的取词定位，可能触发无障碍提示。"))
            }
            Section {
                Toggle(UIText.t("限制每日请求数"), isOn: Binding(
                    get: { model.settings.dailyCap > 0 },
                    set: { enabled in
                        if enabled {
                            let restored = max(1, lastNonZeroCap)
                            model.settings.dailyCap = restored
                            dailyCapText = String(restored)
                        } else {
                            model.settings.dailyCap = 0
                        }
                    }
                ))
                if model.settings.dailyCap > 0 {
                    LabeledContent(UIText.t("每日上限")) {
                        HStack(spacing: 6) {
                            TextField("", text: $dailyCapText)
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 68)
                                .onChange(of: dailyCapText) { value in
                                    let filtered = value.filter(\.isNumber)
                                    if filtered != value {
                                        dailyCapText = filtered
                                        return
                                    }
                                    guard let parsed = Int(filtered) else { return }
                                    let clamped = min(100_000, max(1, parsed))
                                    if model.settings.dailyCap != clamped {
                                        model.settings.dailyCap = clamped
                                    }
                                }
                            Stepper("", value: $model.settings.dailyCap, in: 10...100_000, step: 50)
                                .labelsHidden()
                        }
                    }
                }
            } header: {
                Text(UIText.t("请求限额"))
            } footer: {
                sectionFooter(UIText.t("今日已用 %@ 次", "\(model.dailyRequestsUsed)"))
            }
            let comparisonKind = model.settings.comparisonProvider
            let comparisonConfig = configuration(comparisonKind)
            let compDefaultURL = comparisonKind.defaultConfiguration.baseURL
            let compIsHTTP = model.settings.qualityMode && comparisonConfig.wrappedValue.baseURL.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("http://")
            Section {
                Toggle(UIText.t("双模型评选"), isOn: $model.settings.qualityMode)
                if model.settings.qualityMode {
                    Picker(UIText.t("对比服务商"), selection: Binding(
                        get: { model.settings.comparisonProvider },
                        set: { model.settings.qualityPartner = $0 }
                    )) {
                        ForEach(ProviderKind.allCases.filter { $0 != model.settings.provider }, id: \.self) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    TextField(UIText.t("对比接口地址"), text: comparisonConfig.baseURL, prompt: Text(verbatim: compDefaultURL.isEmpty ? "https://api.example.com/v1" : compDefaultURL))
                    TextField(UIText.t("对比模型 ID"), text: comparisonConfig.fastModel, prompt: Text(UIText.t("例如 %@", comparisonKind.exampleModelID)))
                    apiKeyRow(for: comparisonKind)
                    if comparisonKind == .qwen || comparisonKind == .deepSeek {
                        Toggle(UIText.t("非思考模式"), isOn: comparisonConfig.disableThinking)
                    }
                    TextField(UIText.t("评选模型 ID"), text: configuration(model.settings.provider).qualityModel, prompt: Text(UIText.t("留空则使用主模型")))
                }
            } header: {
                Text(UIText.t("多模型对比"))
            } footer: {
                if compIsHTTP {
                    sectionFooter(UIText.t("HTTP 为明文传输，仅建议用于本机或可信局域网。"), color: .orange)
                } else {
                    sectionFooter(UIText.t("同时请求两家服务商并择优，每次最多 3 个请求。"))
                }
            }
            let activeCompatTarget: ProviderKind = {
                if model.settings.qualityMode, let target = compatibilityTarget,
                   target == model.settings.provider || target == comparisonKind {
                    return target
                }
                return model.settings.provider
            }()
            Section {
                if model.settings.qualityMode {
                    Picker(UIText.t("适用服务商"), selection: Binding(
                        get: { activeCompatTarget },
                        set: { compatibilityTarget = $0 }
                    )) {
                        Text(model.settings.provider.title).tag(model.settings.provider)
                        Text(comparisonKind.title).tag(comparisonKind)
                    }
                }
                compatibilityControls(for: activeCompatTarget)
            } header: {
                Text(model.settings.qualityMode ? UIText.t("接口兼容") : UIText.t("接口兼容（%@）", model.settings.provider.title))
            }
        }
    }
}
