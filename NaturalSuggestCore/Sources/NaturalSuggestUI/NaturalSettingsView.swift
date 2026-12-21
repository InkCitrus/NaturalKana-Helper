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

#if os(macOS)
@MainActor
public final class StandaloneAppControls: ObservableObject {
    @Published public var isConfigured: Bool
    @Published public var launchAtLogin: Bool
    @Published public var shortcutsSummary: String
    public var onToggleLaunchAtLogin: ((Bool) -> String?)?
    public var onOpenShortcutSettings: (() -> Void)?
    public var onRefresh: (() -> Void)?

    public init(
        isConfigured: Bool = false,
        launchAtLogin: Bool = false,
        shortcutsSummary: String = "",
        onToggleLaunchAtLogin: ((Bool) -> String?)? = nil,
        onOpenShortcutSettings: (() -> Void)? = nil,
        onRefresh: (() -> Void)? = nil
    ) {
        self.isConfigured = isConfigured
        self.launchAtLogin = launchAtLogin
        self.shortcutsSummary = shortcutsSummary
        self.onToggleLaunchAtLogin = onToggleLaunchAtLogin
        self.onOpenShortcutSettings = onOpenShortcutSettings
        self.onRefresh = onRefresh
    }
}
#endif

public struct NaturalSettingsView: View {
    @ObservedObject private var model: SuggestionModel
    #if os(macOS)
    @ObservedObject private var standaloneControls: StandaloneAppControls
    #endif
    @State private var hasLoadedSettings = false
    @State private var clearedWordMemory = false
    @State private var providerKeys: [ProviderKind: String] = [:]
    private let page: SettingsPage?
    /// On the Mac, `page` shows one settings page (a toolbar tab of the helper's window); nil shows every page in tabs.
    public init(model: SuggestionModel, page: SettingsPage? = nil) {
        self.model = model
        self.page = page
        #if os(macOS)
        self.standaloneControls = StandaloneAppControls()
        #endif
    }
    #if os(macOS)
    public init(model: SuggestionModel, page: SettingsPage? = nil, standaloneControls: StandaloneAppControls) {
        self.model = model
        self.page = page
        self.standaloneControls = standaloneControls
    }
    #endif
    /// The menu-bar helper on its own: input-method options (Control+number, typing pauses) do not apply.
    private var standalone: Bool { Bundle.main.object(forInfoDictionaryKey: "NaturalKanaStandalone") as? Bool == true }
    private func save() -> Bool {
        guard model.save(providerKeys: providerKeys) else { return false }
        providerKeys = [:]; return true
    }
    private func configuration(_ kind: ProviderKind) -> Binding<ProviderConfiguration> {
        Binding(get: { model.settings.configuration(for: kind) }, set: { model.settings.setConfiguration($0, for: kind) })
    }
    private func key(_ kind: ProviderKind) -> Binding<String> {
        Binding(get: { providerKeys[kind] ?? "" }, set: { providerKeys[kind] = $0 })
    }
    @ViewBuilder private func providerFields(_ kind: ProviderKind) -> some View {
        let config = configuration(kind)
        TextField(UIText.t("接口地址"), text: config.baseURL)
        if config.wrappedValue.baseURL.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("http://") {
            Text(UIText.t("HTTP 不加密：草稿和密钥会以明文发送，只适合本机或可信局域网中的模型服务。公网地址请使用 HTTPS。"))
                .font(.caption).foregroundStyle(.orange)
        }
        TextField(UIText.t("API 模型 ID"), text: config.fastModel)
        SecureField(UIText.t("%@ 密钥（留空保留）", "\(kind.title)"), text: key(kind))
        if kind == .qwen || kind == .deepSeek { Toggle(UIText.t("非思考模式"), isOn: config.disableThinking) }
        if model.settings.qualityMode { TextField(UIText.t("评选模型 ID（留空使用上面的模型）"), text: config.qualityModel) }
        DisclosureGroup(UIText.t("接口兼容")) {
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
                Picker(UIText.t("输出长度参数"), selection: config.tokenParameter) {
                    Text(UIText.t("自动")).tag(TokenParameter.automatic)
                    Text("max_tokens").tag(TokenParameter.maxTokens)
                    Text("max_completion_tokens").tag(TokenParameter.maxCompletionTokens)
                }
            }
            Toggle(UIText.t("设置随机度"), isOn: Binding(get: { config.wrappedValue.temperature != nil }, set: { config.wrappedValue.temperature = $0 ? 0.3 : nil }))
            if config.wrappedValue.temperature != nil {
                Slider(value: Binding(get: { config.wrappedValue.temperature ?? 0.3 }, set: { config.wrappedValue.temperature = $0 }), in: 0...1)
            }
        }
    }
    /// Languages the NaturalKana keyboard or input method can type itself.
    private func typedByNaturalKana(_ language: SuggestionLanguage) -> Bool {
        #if os(iOS)
        if model.settings.enabledKeyboardLayouts.contains(where: { $0.rawValue == language.rawValue }) { return true }
        #endif
        return SuggestionLanguage.inputMethodLanguages.contains(language)
    }
    #if os(iOS)
    private var keyboardSwitchSettings: some View {
        Form {
            Section {
                ForEach(model.settings.keyboardSwitchLanguages, id: \.self) { language in
                    HStack {
                        Text(language.title)
                        Spacer()
                        Button { model.settings.moveQuickSwitchLanguage(language, by: -1) } label: {
                            Image(systemName: "arrow.up")
                        }.buttonStyle(.borderless)
                            .accessibilityLabel(UIText.t("上移%@", language.title))
                            .disabled(model.settings.keyboardSwitchLanguages.first == language)
                        Button { model.settings.moveQuickSwitchLanguage(language, by: 1) } label: {
                            Image(systemName: "arrow.down")
                        }.buttonStyle(.borderless)
                            .accessibilityLabel(UIText.t("下移%@", language.title))
                            .disabled(model.settings.keyboardSwitchLanguages.last == language)
                    }
                }
            } header: { Text(UIText.t("切换顺序")) }
            Section {
                ForEach(model.settings.availableKeyboardLanguages, id: \.self) { language in
                    Toggle(language.title, isOn: Binding(
                        get: { model.settings.keyboardSwitchLanguages.contains(language) },
                        set: { model.settings.setQuickSwitchLanguage(language, enabled: $0) }
                    )).disabled(model.settings.keyboardSwitchLanguages == [language])
                }
                Button(UIText.t("使用全部已开启语言")) { model.settings.keyboardSwitchOrder = nil }
            } footer: {
                Text(UIText.t("至少保留一种。未加入快捷切换的语言仍可通过长按选择。改动立即生效。"))
            }
        }.navigationTitle(UIText.t("快捷切换语言"))
    }
    #endif
    #if os(iOS)
    public var body: some View {
        Form {
            Section {
                // Applies and is stored immediately, so a user who cannot read the current language is never stuck.
                Picker(UIText.t("界面语言"), selection: $model.settings.interfaceLanguage) {
                    ForEach(InterfaceLanguage.allCases, id: \.self) { language in Text(language.title).tag(language) }
                }
                Picker(UIText.t("AI解释语言"), selection: $model.settings.explanationLanguage) {
                    ForEach(InterfaceLanguage.allCases, id: \.self) { language in Text(language.title).tag(language) }
                }
                Text(UIText.t("控制原句释义、原意核对与修改原因的语言；润色句子保持原文语言。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle(UIText.t("允许发送当前句子"), isOn: $model.settings.consent)
                Toggle(UIText.t("表达建议"), isOn: $model.settings.enabled).disabled(!model.settings.consent)
            } footer: {
                Text(UIText.t("最多发送当前句子 200 字及命中的词库参考。iPhone 需允许键盘完全访问。"))
            }
            Section(UIText.t("服务")) {
                Picker(UIText.t("服务商"), selection: $model.settings.provider) {
                    ForEach(ProviderKind.allCases, id: \.self) { kind in Text(kind.title).tag(kind) }
                }
                providerFields(model.settings.provider)
                if model.settings.qualityMode {
                    Picker(UIText.t("对比服务商"), selection: Binding(get: { model.settings.comparisonProvider }, set: { model.settings.qualityPartner = $0 })) {
                        ForEach(ProviderKind.allCases.filter { $0 != model.settings.provider }, id: \.self) { kind in Text(kind.title).tag(kind) }
                    }
                    DisclosureGroup(model.settings.comparisonProvider.title) { providerFields(model.settings.comparisonProvider) }
                }
            }
            Section {
                ForEach(SuggestionLanguage.available, id: \.self) { language in
                    Toggle(language.title, isOn: Binding(
                        get: { model.settings.suggestionsEnabled(for: language) },
                        set: { model.settings.setSuggestions($0, for: language) }
                    ))
                }
            } header: {
                Text(UIText.t("按语言开启联网建议"))
            } footer: {
                Text(UIText.t("关闭的语言不会发送句子，也不消耗额度；离线候选和词语记忆照常使用。iPhone 跟随当前键盘语言。"))
            }
            Section(UIText.t("表达")) {
                Picker(UIText.t("建议语言"), selection: Binding(get: { model.settings.autoLanguage ? "auto" : model.settings.language.rawValue }, set: { value in
                    model.settings.autoLanguage = value == "auto"
                    if let language = SuggestionLanguage(rawValue: value) { model.settings.language = language }
                })) {
                    Text(UIText.t("自动")).tag("auto")
                    ForEach(SuggestionLanguage.available, id: \.self) { language in Text(language.title).tag(language.rawValue) }
                }
                .id(model.settings.interfaceLanguage)
                if model.settings.autoLanguage {
                    Picker(UIText.t("主要语言"), selection: $model.settings.language) {
                        ForEach(SuggestionLanguage.available, id: \.self) { language in Text(language.title).tag(language) }
                    }
                    Text(UIText.t("按每一句自动判断是哪种语言；分不清时（例如只有汉字的短句）按主要语言处理。")).font(.caption).foregroundStyle(.secondary)
                }
                // Other languages may need a system keyboard or the Mac helper.
                if !typedByNaturalKana(model.settings.language) || model.settings.autoLanguage {
                    #if os(macOS)
                    Text(UIText.t("日语、英语以外的句子请用菜单栏小助手检查：用任何输入法打完一句，按 ⌃⌥J。")).font(.caption).foregroundStyle(.secondary)
                    #else
                    Text(UIText.t("未开启对应布局的语言：用系统键盘打完一句后，切换到 NaturalKana 键盘即可看到建议。")).font(.caption).foregroundStyle(.secondary)
                    #endif
                }
                #if os(iOS)
                ForEach(ExtraKeyboardLayout.allCases, id: \.self) { layout in
                    Toggle(UIText.t("键盘加入%@布局", layout.title), isOn: Binding(
                        get: { model.settings.enabledKeyboardLayouts.contains(layout) },
                        set: { model.settings.setKeyboardLayout(layout, enabled: $0) }
                    ))
                }
                Toggle(UIText.t("固定键盘顶部标签栏"), isOn: $model.settings.pinKeyboardTabBar)
                Text(UIText.t("固定显示“扩展 → 编辑标签栏”里的全部项目。标签在左、候选在右，左右滑动可查看更多，键盘高度不变。")).font(.caption).foregroundStyle(.secondary)
                Toggle(UIText.t("记住键盘常用词"), isOn: $model.settings.keyboardWordLearning)
                Text(UIText.t("法语、俄语、韩语可离线补全词语，中文可离线把拼音转成汉字；记忆只保存在本机，关闭后只使用内置词库。")).font(.caption).foregroundStyle(.secondary)
                Button(UIText.t("清空键盘词语记忆")) { model.clearKeyboardWordMemory(); clearedWordMemory = true }
                if clearedWordMemory { Text(UIText.t("键盘词语记忆已清空")).font(.caption).foregroundStyle(.secondary) }
                NavigationLink(UIText.t("快捷切换语言")) {
                    keyboardSwitchSettings
                }
                Text(UIText.t("点语言键按自选顺序切换；长按打开列表，再点选任一已开启的语言。选两种就来回切，选五种就五种循环。")).font(.caption).foregroundStyle(.secondary)
                if !model.settings.enabledKeyboardLayouts.isEmpty {
                    Text(UIText.t("法语用 QWERTY，长按字母后右滑选重音字母或大写；俄语用 ЙЦУКЕН，长按 е 选 ё、ь 选 ъ，各字母长按可选大写。")).font(.caption).foregroundStyle(.secondary)
                }
                if model.settings.enabledKeyboardLayouts.contains(.chinese) {
                    Text(UIText.t("中文用全拼：打拼音后在键盘上方选字词，空格选第一个，回车保留字母；ü 用 v 打。")).font(.caption).foregroundStyle(.secondary)
                }
                if model.settings.enabledKeyboardLayouts.contains(.korean) {
                    Text(UIText.t("韩语长按 ㅂㅈㄷㄱㅅ 后右滑输入 ㅃㅉㄸㄲㅆ，长按 ㅐㅔ 后右滑输入 ㅒㅖ。")).font(.caption).foregroundStyle(.secondary)
                }
                #endif
                Picker(UIText.t("语体"), selection: $model.settings.registerPreference) {
                    Text(UIText.t("口语")).tag(RegisterPreference.friendsCasual)
                    Text(model.settings.language == .japanese ? UIText.t("敬语") : UIText.t("礼貌")).tag(RegisterPreference.politeCasual)
                    Text(UIText.t("两种")).tag(RegisterPreference.both)
                }
                if model.settings.registerPreference != .politeCasual {
                    Toggle(UIText.t("原句正确时也给口语说法"), isOn: $model.settings.casualForCorrectDrafts)
                    Text(UIText.t("原句已经正确时，默认只给更礼貌的说法；打开后，礼貌的原句也会给出口语版，会多用一些 token。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker(UIText.t("网络用语"), selection: $model.settings.slangLevel) {
                    Text(UIText.t("关闭")).tag(SlangLevel.off); Text(UIText.t("轻度")).tag(SlangLevel.light); Text(UIText.t("流行")).tag(SlangLevel.trendy)
                }
                if model.settings.language == .japanese || model.settings.autoLanguage {
                    Picker(UIText.t("方言"), selection: $model.settings.dialect) {
                        ForEach(Dialect.allCases, id: \.self) { dialect in Text(dialect.title).tag(dialect) }
                    }
                }
                Toggle(UIText.t("标出改动"), isOn: $model.settings.highlightChanges)
                Stepper(UIText.t("建议上限：%@ 条", "\(model.settings.suggestionLimit)"), value: $model.settings.maximumSuggestions, in: SuggestionSettings.suggestionCountRange)
                Stepper(UIText.t("停顿：%@ 毫秒", "\(model.settings.debounceMilliseconds)"), value: $model.settings.debounceMilliseconds, in: 100...2000, step: 100)
            }
            Section {
                DisclosureGroup(UIText.t("高级设置")) {
                    Button(UIText.t("使用快速设置")) { model.useResponsiveSettings() }
                    Stepper(UIText.t("最少字符：%@", "\(model.settings.minimumLength)"), value: $model.settings.minimumLength, in: 1...30)
                    Stepper(UIText.t("每日请求上限：%@", "\(model.settings.dailyCap)"), value: $model.settings.dailyCap, in: 0...10000, step: 50)
                    Text(UIText.t("0 表示不限。请求仍按服务商规则计费。")).font(.caption).foregroundStyle(.secondary)
                    Toggle(UIText.t("双模型评选"), isOn: $model.settings.qualityMode)
                    Text(UIText.t("同时发送给两家服务商，每次最多 3 个请求。")).font(.caption).foregroundStyle(.secondary)
                    #if os(macOS)
                    TextField(UIText.t("禁用应用 Bundle ID"), text: Binding(get: { model.settings.blockedApps.joined(separator: ",") }, set: { model.settings.blockedApps = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }))
                    TextField(UIText.t("第一个候选：Control +"), text: Binding(get: { model.settings.acceptKeys.first ?? "1" }, set: { model.settings.acceptKeys[0] = String($0.prefix(1)) }))
                    TextField(UIText.t("第二个候选：Control +"), text: Binding(get: { model.settings.acceptKeys.count > 1 ? model.settings.acceptKeys[1] : "2" }, set: { model.settings.acceptKeys[1] = String($0.prefix(1)) }))
                    #endif
                    #if os(iOS)
                    Button(UIText.t("检查共享权限")) { model.refreshSharingDiagnostics() }
                    if !model.sharingMessage.isEmpty { Text(model.sharingMessage).font(.caption).foregroundStyle(.secondary) }
                    #endif
                    Button(UIText.t("删除当前服务商密钥"), role: .destructive) { model.deleteKey(model.settings.provider) }
                }
            }
            Section {
                Button(UIText.t("保存设置")) { _ = save() }.buttonStyle(.borderedProminent)
                Button(UIText.t("测试连接")) {
                    if save() { model.testSuggestion() }
                }.disabled(!model.settings.enabled || !model.settings.consent || model.status == .requesting)
                if !model.settingsMessage.isEmpty { Text(model.settingsMessage).font(.caption).foregroundStyle(.secondary) }
                Text(model.statusText).font(.caption).foregroundStyle(.secondary)
                if !model.timingText.isEmpty { Text(model.timingText).font(.caption).foregroundStyle(.secondary) }
                if let reading = model.draftReading, !reading.isEmpty { Text(reading).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                ForEach(Array(model.suggestions.enumerated()), id: \.offset) { _, item in HighlightedSuggestion.text(item.text, original: model.suggestionDraft, enabled: model.settings.highlightChanges, segments: item.segments, language: model.suggestionLanguage).textSelection(.enabled) }
            } footer: {
                Text(UIText.t("密钥保存在设备钥匙串。测试连接会发送一条固定例句。"))
            }
        }.formStyle(.grouped).onAppear {
            // Returning from a settings subpage must preserve unsaved edits.
            if !hasLoadedSettings { model.reload(); hasLoadedSettings = true }
        }
    }
    #else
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
    /// One page sized to its content, so the window grows and shrinks with it.
    private func pageView(_ page: SettingsPage) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Form { pageContent(page) }.formStyle(.grouped).scrollDisabled(true)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                if !model.settingsMessage.isEmpty {
                    Text(model.settingsMessage).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                Button(UIText.t("保存设置")) { _ = save() }.buttonStyle(.borderedProminent).keyboardShortcut("s")
            }.padding(.horizontal, 20).padding(.bottom, 18)
        }
        .frame(width: 540)
        .onAppear {
            if !hasLoadedSettings { model.reload(); hasLoadedSettings = true }
            standaloneControls.onRefresh?()
        }
    }
    private func footnote(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func pageContent(_ page: SettingsPage) -> some View {
        switch page {
        case .general:
            Section {
                // Applies and is stored immediately, so a user who cannot read the current language is never stuck.
                Picker(UIText.t("界面语言"), selection: $model.settings.interfaceLanguage) {
                    ForEach(InterfaceLanguage.allCases, id: \.self) { language in Text(language.title).tag(language) }
                }
                Picker(UIText.t("AI解释语言"), selection: $model.settings.explanationLanguage) {
                    ForEach(InterfaceLanguage.allCases, id: \.self) { language in Text(language.title).tag(language) }
                }
                Text(UIText.t("控制原句释义、原意核对与修改原因的语言；润色句子保持原文语言。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle(UIText.t("允许发送当前句子"), isOn: $model.settings.consent)
                Toggle(UIText.t("表达建议"), isOn: $model.settings.enabled).disabled(!model.settings.consent)
            } footer: {
                footnote(UIText.t("最多发送当前句子 200 字及命中的词库参考。"))
            }
            if standalone {
                Section {
                    Toggle(UIText.t("记录已采纳的改写历史"), isOn: $model.settings.recordHistory)
                    Text(UIText.t("仅在采纳并替换建议时保存到本机 history.json，方便后续复盘或制作 Anki 卡片。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if standaloneControls.isConfigured {
                    Section {
                        Toggle(UIText.t("登录时自动启动"), isOn: Binding(
                            get: { standaloneControls.launchAtLogin },
                            set: { enabled in
                                if let err = standaloneControls.onToggleLaunchAtLogin?(enabled) {
                                    model.settingsMessage = err
                                }
                            }
                        ))
                        LabeledContent(UIText.t("全局快捷键")) {
                            HStack(spacing: 10) {
                                Text(standaloneControls.shortcutsSummary)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                Button(UIText.t("修改…")) {
                                    standaloneControls.onOpenShortcutSettings?()
                                }
                            }
                        }
                    }
                }
            }
        case .provider:
            Section {
                Picker(UIText.t("服务商"), selection: $model.settings.provider) {
                    ForEach(ProviderKind.allCases, id: \.self) { kind in Text(kind.title).tag(kind) }
                }
                providerFields(model.settings.provider)
            }
            if model.supportsLocalCredentialStorage {
                Section {
                    Picker(UIText.t("密钥存储"), selection: Binding(
                        get: { model.settings.credentialStorage },
                        set: { model.switchCredentialStorage(to: $0) }
                    )) {
                        ForEach(CredentialStorageMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .id(model.settings.interfaceLanguage)
                    Text(model.settings.credentialStorage == .localEncrypted
                         ? UIText.t("密钥以 AES-GCM 加密保存在本机（0600 权限，排除备份），应用更新后无需重复输入系统密码。")
                         : UIText.t("密钥保存在系统钥匙串；无开发者签名的版本在更新后可能需要重新输入系统密码。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle(UIText.t("双模型评选"), isOn: $model.settings.qualityMode)
                if model.settings.qualityMode {
                    Picker(UIText.t("对比服务商"), selection: Binding(get: { model.settings.comparisonProvider }, set: { model.settings.qualityPartner = $0 })) {
                        ForEach(ProviderKind.allCases.filter { $0 != model.settings.provider }, id: \.self) { kind in Text(kind.title).tag(kind) }
                    }
                    DisclosureGroup(model.settings.comparisonProvider.title) { providerFields(model.settings.comparisonProvider) }
                }
            } footer: {
                footnote(UIText.t("同时发送给两家服务商，每次最多 3 个请求。"))
            }
            Section {
                HStack {
                    Button(UIText.t("测试连接")) {
                        if save() { model.testSuggestion() }
                    }.disabled(!model.settings.enabled || !model.settings.consent || model.status == .requesting)
                    Spacer()
                    Button(UIText.t("删除当前服务商密钥"), role: .destructive) { model.deleteKey(model.settings.provider) }
                }
                if model.status != .idle { Text(model.statusText).font(.caption).foregroundStyle(.secondary) }
                if !model.timingText.isEmpty { Text(model.timingText).font(.caption).foregroundStyle(.secondary) }
                if let reading = model.draftReading, !reading.isEmpty { Text(reading).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                ForEach(Array(model.suggestions.enumerated()), id: \.offset) { _, item in HighlightedSuggestion.text(item.text, original: model.suggestionDraft, enabled: model.settings.highlightChanges, segments: item.segments, language: model.suggestionLanguage).textSelection(.enabled) }
            } footer: {
                footnote(model.usesLocalEncryptedStorage
                         ? UIText.t("密钥已加密保存在本机。测试连接会发送一条固定例句。")
                         : UIText.t("密钥保存在设备钥匙串。测试连接会发送一条固定例句。"))
            }
        case .languages:
            Section {
                Picker(UIText.t("建议语言"), selection: Binding(get: { model.settings.autoLanguage ? "auto" : model.settings.language.rawValue }, set: { value in
                    model.settings.autoLanguage = value == "auto"
                    if let language = SuggestionLanguage(rawValue: value) { model.settings.language = language }
                })) {
                    Text(UIText.t("自动")).tag("auto")
                    ForEach(SuggestionLanguage.available, id: \.self) { language in Text(language.title).tag(language.rawValue) }
                }
                .id(model.settings.interfaceLanguage)
                if model.settings.autoLanguage {
                    Picker(UIText.t("主要语言"), selection: $model.settings.language) {
                        ForEach(SuggestionLanguage.available, id: \.self) { language in Text(language.title).tag(language) }
                    }
                    Text(UIText.t("按每一句自动判断是哪种语言；分不清时（例如只有汉字的短句）按主要语言处理。")).font(.caption).foregroundStyle(.secondary)
                }
                if !standalone && (!typedByNaturalKana(model.settings.language) || model.settings.autoLanguage) {
                    Text(UIText.t("日语、英语以外的句子请用菜单栏小助手检查：用任何输入法打完一句，按 ⌃⌥J。")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(SuggestionLanguage.available, id: \.self) { language in
                    Toggle(language.title, isOn: Binding(
                        get: { model.settings.suggestionsEnabled(for: language) },
                        set: { model.settings.setSuggestions($0, for: language) }
                    ))
                }
            } header: {
                Text(UIText.t("按语言开启联网建议"))
            } footer: {
                footnote(UIText.t("关闭的语言不会发送句子，也不消耗额度。"))
            }
        case .suggestions:
            Section {
                Picker(UIText.t("语体"), selection: $model.settings.registerPreference) {
                    Text(UIText.t("口语")).tag(RegisterPreference.friendsCasual)
                    Text(model.settings.language == .japanese ? UIText.t("敬语") : UIText.t("礼貌")).tag(RegisterPreference.politeCasual)
                    Text(UIText.t("两种")).tag(RegisterPreference.both)
                }
                if model.settings.registerPreference != .politeCasual {
                    Toggle(UIText.t("原句正确时也给口语说法"), isOn: $model.settings.casualForCorrectDrafts)
                    Text(UIText.t("原句已经正确时，默认只给更礼貌的说法；打开后，礼貌的原句也会给出口语版，会多用一些 token。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker(UIText.t("网络用语"), selection: $model.settings.slangLevel) {
                    Text(UIText.t("关闭")).tag(SlangLevel.off); Text(UIText.t("轻度")).tag(SlangLevel.light); Text(UIText.t("流行")).tag(SlangLevel.trendy)
                }
                if model.settings.language == .japanese || model.settings.autoLanguage {
                    Picker(UIText.t("方言"), selection: $model.settings.dialect) {
                        ForEach(Dialect.allCases, id: \.self) { dialect in Text(dialect.title).tag(dialect) }
                    }
                }
            } header: {
                Text(UIText.t("表达"))
            }
            Section {
                Toggle(UIText.t("标出改动"), isOn: $model.settings.highlightChanges)
                Stepper(UIText.t("建议上限：%@ 条", "\(model.settings.suggestionLimit)"), value: $model.settings.maximumSuggestions, in: SuggestionSettings.suggestionCountRange)
            } header: {
                Text(UIText.t("显示"))
            }
        case .advanced:
            Section {
                Stepper(UIText.t("每日请求上限：%@", "\(model.settings.dailyCap)"), value: $model.settings.dailyCap, in: 0...10000, step: 50)
                Text(UIText.t("0 表示不限。请求仍按服务商规则计费。")).font(.caption).foregroundStyle(.secondary)
                Stepper(UIText.t("最少字符：%@", "\(model.settings.minimumLength)"), value: $model.settings.minimumLength, in: 1...30)
                if !standalone {
                    Stepper(UIText.t("停顿：%@ 毫秒", "\(model.settings.debounceMilliseconds)"), value: $model.settings.debounceMilliseconds, in: 100...2000, step: 100)
                }
                Button(UIText.t("使用快速设置")) { model.useResponsiveSettings() }
            }
            Section {
                Toggle(UIText.t("增强浏览器与 Electron 应用定位"), isOn: $model.settings.enableManualAccessibility)
                Text(UIText.t("按快捷键时为 Chrome、Electron 等应用启用 AXManualAccessibility，以便获取文字位置与光标所在句；可能略微增加目标应用开销，或在 VS Code 系编辑器中触发屏幕阅读器提示。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                TextField(UIText.t("禁用应用 Bundle ID"), text: Binding(get: { model.settings.blockedApps.joined(separator: ",") }, set: { model.settings.blockedApps = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }))
                if !standalone {
                    TextField(UIText.t("第一个候选：Control +"), text: Binding(get: { model.settings.acceptKeys.first ?? "1" }, set: { model.settings.acceptKeys[0] = String($0.prefix(1)) }))
                    TextField(UIText.t("第二个候选：Control +"), text: Binding(get: { model.settings.acceptKeys.count > 1 ? model.settings.acceptKeys[1] : "2" }, set: { model.settings.acceptKeys[1] = String($0.prefix(1)) }))
                }
            }
        }
    }
    #endif
}
