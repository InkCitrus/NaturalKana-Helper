#if os(macOS)
import AppKit
import Carbon
import Combine
import ServiceManagement
import SwiftUI
import NaturalSuggestCore
import NaturalSuggestUI

/// Menu-bar helper: press ⌃⌥J in any app, with any input method, to check the sentence at the cursor.
/// It shares settings and the daily budget with the NaturalKana input method through the app group.
@MainActor final class HelperApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var checkShortcut = HelperShortcut.check
    private var selectShortcut = HelperShortcut.selectAndCheck
    private var shortcut: String { checkShortcut.label }
    private var selectHotkey: GlobalHotkey?
    private var operation: Task<Void, Never>?
    private let model = SuggestionModel()
    private lazy var settingsModel = SuggestionModel()
    private lazy var standaloneControls: StandaloneAppControls = StandaloneAppControls(
        isConfigured: true,
        launchAtLogin: SMAppService.mainApp.status == .enabled,
        shortcutsSummary: "\(checkShortcut.label) · \(selectShortcut.label)",
        checkShortcut: checkShortcut,
        selectShortcut: selectShortcut,
        accessibilityGranted: AXIsProcessTrusted(),
        onToggleLaunchAtLogin: { [weak self] enabled in
            guard let self else { return nil }
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                self.refreshStandaloneControls()
                return nil
            } catch {
                self.refreshStandaloneControls()
                return UIText.t("无法更改登录项，请在“系统设置 → 通用 → 登录项”里手动添加。")
            }
        },
        onOpenShortcutSettings: { [weak self] in
            self?.openGeneralSettings()
        },
        onUpdateShortcuts: { [weak self] check, select in
            self?.saveShortcuts(check, select)
        },
        onSetShortcutRecording: { [weak self] recording in
            self?.setShortcutRecording(recording)
        },
        onOpenAccessibilitySettings: { [weak self] in
            self?.openAccessibilitySettings()
        },
        onRefresh: { [weak self] in
            self?.refreshStandaloneControls()
        }
    )
    private var settingsWindow: NSWindow?
    private var settingsTabs: NSTabViewController?
    private var settingsLanguage: AnyCancellable?
    private var settingsKeyObserver: NSObjectProtocol?
    private var settingsCloseObserver: NSObjectProtocol?
    private var isRecordingShortcut = false
    private var historyWindow: NSWindow?
    private lazy var historyViewModel = HistoryViewModel()
    private var historyKeyObserver: NSObjectProtocol?
    private var statusItem: NSStatusItem?
    private var hotkey: GlobalHotkey?
    private let panel = HelperPanel()
    private var session: Session?
    private var changes: AnyCancellable?
    private var checkingUpdates = false
    /// Process IDs for which `AXManualAccessibility` has already been requested in this session.
    private var manualAccessibilityPIDs: Set<pid_t> = []

    /// Where the checked sentence came from, which decides how a suggestion is put back.
    private enum Source {
        case native(FocusedField, NativeTextSelection?, NativeTextSelection?) // native clipboard and opaque DOM markers only
        case field(FocusedField, NSRange)   // read and replaced through Accessibility
        case selection(FocusedField?, NSRange?)        // selected text only; replaced by typing over the selection
        case copied(FocusedField?)           // copied with ⌘C; replaced by pasting over the selection
    }
    private struct Session {
        let app: NSRunningApplication?
        let source: Source
        let snapshot: DraftSnapshot
        /// The exact selected or copied text, and the spaces and line breaks around the checked part of it.
        var selected = "", lead = "", trail = ""
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unlike the input method, the helper can read text typed with any IME, so it checks Chinese too.
        model.languages = SuggestionLanguage.allCases
        installMainMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "text.bubble", accessibilityDescription: "NaturalKana")
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        statusItem = item
        if let data = UserDefaults.standard.data(forKey: "helper.checkShortcut"), let value = try? JSONDecoder().decode(HelperShortcut.self, from: data), value.isValid { checkShortcut = value }
        if let data = UserDefaults.standard.data(forKey: "helper.selectShortcut"), let value = try? JSONDecoder().decode(HelperShortcut.self, from: data), value.isValid, value != checkShortcut { selectShortcut = value }
        registerShortcuts()
        changes = model.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.panel.fit() }
        }
        if !AXIsProcessTrusted() { requestAccessibility() }
        if !UserDefaults.standard.bool(forKey: "helper.shownShortcutSettings") {
            openSettings()
            UserDefaults.standard.set(true, forKey: "helper.shownShortcutSettings")
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    // MARK: - Menu (rebuilt each time so it follows the interface language)

    private func applyShortcut(_ shortcut: HelperShortcut, to item: NSMenuItem) {
        guard let key = shortcut.keyLabel?.lowercased() else { return }
        item.keyEquivalent = key
        var mask: NSEvent.ModifierFlags = []
        if shortcut.modifiers & HelperShortcut.control != 0 { mask.insert(.control) }
        if shortcut.modifiers & HelperShortcut.option != 0 { mask.insert(.option) }
        if shortcut.modifiers & HelperShortcut.shift != 0 { mask.insert(.shift) }
        if shortcut.modifiers & HelperShortcut.command != 0 { mask.insert(.command) }
        item.keyEquivalentModifierMask = mask
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.reload()
        menu.removeAllItems()

        // Section 1: Checking actions with native right-aligned shortcuts.
        let checkItem = NSMenuItem(title: UIText.t("检查当前句子"), action: #selector(checkFromMenu), keyEquivalent: "")
        applyShortcut(checkShortcut, to: checkItem)
        menu.addItem(checkItem)
        let selectItem = NSMenuItem(title: UIText.t("全选输入框并检查"), action: #selector(selectFromMenu), keyEquivalent: "")
        applyShortcut(selectShortcut, to: selectItem)
        menu.addItem(selectItem)
        if hotkey == nil || selectHotkey == nil {
            let warning = NSMenuItem(title: UIText.t("快捷键 %@ 被其他软件占用了，只能从这里检查。", hotkey == nil ? checkShortcut.label : selectShortcut.label),
                                     action: nil, keyEquivalent: "")
            warning.isEnabled = false
            menu.addItem(warning)
        }

        menu.addItem(.separator())

        // Section 2: History, permissions & preferences.
        let pending = HistoryStore().pendingCount()
        let historyTitle = pending > 0 ? UIText.t("历史记录… (%@)", "\(pending)") : UIText.t("历史记录…")
        menu.addItem(.init(title: historyTitle, action: #selector(openHistory), keyEquivalent: "y"))
        if !AXIsProcessTrusted() {
            menu.addItem(.init(title: UIText.t("允许“辅助功能”权限…"), action: #selector(requestAccessibility), keyEquivalent: ""))
        }
        menu.addItem(.init(title: UIText.t("设置…"), action: #selector(openSettings), keyEquivalent: ","))

        menu.addItem(.separator())

        // Section 3: Help submenu (including updates) and About panel.
        let helpMenu = NSMenu(title: UIText.t("帮助"))
        helpMenu.addItem(.init(title: UIText.t("使用指南"), action: #selector(openHelp), keyEquivalent: ""))
        helpMenu.addItem(.init(title: UIText.t("更新日志"), action: #selector(openChangelog), keyEquivalent: ""))
        let updateItem = NSMenuItem(title: checkingUpdates ? UIText.t("正在检查更新…") : UIText.t("检查更新…"),
                                    action: checkingUpdates ? nil : #selector(checkForUpdates), keyEquivalent: "")
        updateItem.isEnabled = !checkingUpdates
        helpMenu.addItem(updateItem)
        helpMenu.addItem(.init(title: UIText.t("反馈问题…"), action: #selector(openIssues), keyEquivalent: ""))
        helpMenu.addItem(.separator())
        helpMenu.addItem(.init(title: UIText.t("打开“辅助功能”设置…"), action: #selector(openAccessibilitySettings), keyEquivalent: ""))
        for subitem in helpMenu.items where subitem.action != nil { subitem.target = self }
        let helpItem = NSMenuItem(title: UIText.t("帮助"), action: nil, keyEquivalent: "")
        helpItem.submenu = helpMenu
        menu.addItem(helpItem)

        menu.addItem(.init(title: UIText.t("关于 NaturalKana Helper"), action: #selector(openAbout), keyEquivalent: ""))

        menu.addItem(.separator())

        // Section 4: Quit.
        menu.addItem(.init(title: UIText.t("退出"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        for item in menu.items where item.action != nil && item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
    }
    private func runOperation(_ action: @escaping @MainActor () async -> Void) {
        let previous = operation
        previous?.cancel()
        operation = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await action()
        }
    }
    private func startCheck(selectAll: Bool = false) {
        runOperation { [weak self] in await self?.check(selectAll: selectAll) }
    }
    private func setShortcutRecording(_ recording: Bool) {
        guard isRecordingShortcut != recording else { return }
        isRecordingShortcut = recording
        if recording {
            hotkey = nil
            selectHotkey = nil
        } else {
            registerShortcuts()
        }
    }
    private func registerShortcuts() {
        hotkey = GlobalHotkey(id: 1, keyCode: checkShortcut.keyCode, modifiers: checkShortcut.modifiers) { [weak self] in self?.startCheck() }
        selectHotkey = GlobalHotkey(id: 2, keyCode: selectShortcut.keyCode, modifiers: selectShortcut.modifiers) { [weak self] in self?.startCheck(selectAll: true) }
    }
    private func saveShortcuts(_ check: HelperShortcut, _ select: HelperShortcut) -> String? {
        guard check.isValid, select.isValid else { return UIText.t("请选择字母或数字，并搭配 Control、Option 或 Command；不要使用常用编辑快捷键。") }
        guard check != select else { return UIText.t("两个快捷键不能相同。") }
        hotkey = nil; selectHotkey = nil
        let oldCheck = checkShortcut, oldSelect = selectShortcut
        checkShortcut = check; selectShortcut = select
        registerShortcuts()
        if hotkey == nil || selectHotkey == nil {
            let failed = hotkey == nil ? check.label : select.label
            hotkey = nil; selectHotkey = nil
            checkShortcut = oldCheck; selectShortcut = oldSelect
            registerShortcuts()
            return UIText.t("快捷键 %@ 已被其他软件占用，请换一个。", failed)
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(check), forKey: "helper.checkShortcut")
        UserDefaults.standard.set(try? JSONEncoder().encode(select), forKey: "helper.selectShortcut")
        refreshStandaloneControls()
        return nil
    }
    private func refreshStandaloneControls() {
        if !standaloneControls.isConfigured { standaloneControls.isConfigured = true }
        let loginEnabled = SMAppService.mainApp.status == .enabled
        if standaloneControls.launchAtLogin != loginEnabled { standaloneControls.launchAtLogin = loginEnabled }
        if standaloneControls.checkShortcut != checkShortcut { standaloneControls.checkShortcut = checkShortcut }
        if standaloneControls.selectShortcut != selectShortcut { standaloneControls.selectShortcut = selectShortcut }
        let summary = "\(checkShortcut.label) · \(selectShortcut.label)"
        if standaloneControls.shortcutsSummary != summary { standaloneControls.shortcutsSummary = summary }
        let trusted = AXIsProcessTrusted()
        if standaloneControls.accessibilityGranted != trusted { standaloneControls.accessibilityGranted = trusted }
    }
    private func openGeneralSettings() {
        openSettings()
        settingsTabs?.selectedTabViewItemIndex = 0
    }
    @objc private func openShortcutSettings() {
        openGeneralSettings()
    }
    @objc private func checkFromMenu() { startCheck() }
    @objc private func selectFromMenu() { startCheck(selectAll: true) }
    @objc private func requestAccessibility() {
        // Shows the system prompt that leads to System Settings > Privacy & Security > Accessibility.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
    @objc private func openSettings() {
        refreshStandaloneControls()
        if settingsWindow == nil {
            settingsModel.languages = SuggestionLanguage.allCases
            // Toolbar tabs like the system apps' settings; each page sizes the window to its content.
            let tabs = NSTabViewController()
            tabs.tabStyle = .toolbar
            tabs.transitionOptions = []
            for page in SettingsPage.allCases {
                let controller = NSHostingController(rootView: NaturalSettingsView(model: settingsModel, page: page, standaloneControls: standaloneControls))
                controller.preferredContentSize = NSSize(width: 560, height: 480)
                controller.title = page.title
                let item = NSTabViewItem(viewController: controller)
                item.label = page.title
                item.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: page.title)
                tabs.addTabViewItem(item)
            }
            let window = NSWindow(contentViewController: tabs)
            window.styleMask = [.titled, .closable]
            window.toolbarStyle = .preference
            window.setContentSize(NSSize(width: 560, height: 480))
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window; settingsTabs = tabs
            settingsKeyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refreshStandaloneControls()
                    self?.settingsModel.reload()
                }
            }
            settingsCloseObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.settingsWindow?.makeFirstResponder(nil)
                    self?.setShortcutRecording(false)
                }
            }
            // Tab names follow the interface language, which applies as soon as it is picked.
            settingsLanguage = settingsModel.$settings.map(\.interfaceLanguage).removeDuplicates().dropFirst().sink { [weak self] _ in
                DispatchQueue.main.async { self?.relabelSettingsTabs() }
            }
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    private func installMainMenu() {
        let mainMenu = NSMenu()

        // App submenu (invisible in `.accessory` policy, enables responder-chain shortcuts).
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "NaturalKana Helper")
        let settingsItem = NSMenuItem(title: UIText.t("设置…"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        let historyItem = NSMenuItem(title: UIText.t("历史记录…"), action: #selector(openHistory), keyEquivalent: "y")
        historyItem.target = self
        appMenu.addItem(historyItem)
        appMenu.addItem(.separator())
        appMenu.addItem(.init(title: UIText.t("退出"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File submenu (`⌘W` closes the key window).
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(.init(title: UIText.t("关闭窗口"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit submenu (`⌘Z`/`⇧⌘Z`/`⌘X`/`⌘C`/`⌘V`/`⌘A` inside History & Settings text fields).
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: UIText.t("编辑"))
        editMenu.addItem(.init(title: UIText.t("撤销"), action: Selector(("undo:")), keyEquivalent: "z"))
        let redoItem = NSMenuItem(title: UIText.t("重做"), action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(.init(title: UIText.t("剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(.init(title: UIText.t("复制"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(.init(title: UIText.t("粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(.init(title: UIText.t("全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private final class HistoryWindow: NSWindow {
        var onSearch: (() -> Void)?
        var onSwitchTab: ((Int) -> Void)?
        var onSelectAll: (() -> Bool)?
        var onUndo: (() -> Bool)?
        var onHandleEscape: (() -> Bool)?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == [.command], let key = event.charactersIgnoringModifiers?.lowercased() {
                switch key {
                case "f":
                    onSearch?()
                    return true
                case "1":
                    onSwitchTab?(0)
                    return true
                case "2":
                    onSwitchTab?(1)
                    return true
                case "3":
                    onSwitchTab?(2)
                    return true
                case "a":
                    if !(firstResponder is NSTextView), onSelectAll?() == true {
                        return true
                    }
                case "z":
                    if !(firstResponder is NSTextView), onUndo?() == true {
                        return true
                    }
                default:
                    break
                }
            }
            return super.performKeyEquivalent(with: event)
        }

        override func cancelOperation(_ sender: Any?) {
            if let textView = firstResponder as? NSTextView, textView.hasMarkedText() {
                return
            }
            if onHandleEscape?() == true {
                return
            }
            if firstResponder is NSTextView {
                makeFirstResponder(nil)
                return
            }
            performClose(nil)
        }
    }

    @objc private func openHistory() {
        if historyWindow == nil {
            let controller = NSHostingController(rootView: HistoryView(viewModel: historyViewModel))
            let window = HistoryWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 430),
                                       styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                       backing: .buffered,
                                       defer: false)
            window.contentViewController = controller
            window.onSearch = { [weak self] in
                self?.historyViewModel.requestedSearchFocus = true
            }
            window.onSwitchTab = { [weak self] index in
                self?.historyViewModel.activeTabIndex = index
            }
            window.onSelectAll = { [weak self] in
                guard let self, self.historyViewModel.activeTabIndex == 0 else { return false }
                self.historyViewModel.toggleSelectAllVisible()
                return true
            }
            window.onUndo = { [weak self] in
                guard let self, self.historyViewModel.canUndo else { return false }
                self.historyViewModel.undo()
                return true
            }
            window.onHandleEscape = { [weak self] in
                self?.historyViewModel.handleEscape() ?? false
            }
            window.title = UIText.t("历史记录")
            window.titlebarAppearsTransparent = true
            window.backgroundColor = .textBackgroundColor
            window.setContentSize(NSSize(width: 600, height: 430))
            window.contentMinSize = NSSize(width: 560, height: 320)
            window.isReleasedWhenClosed = false
            window.center()
            historyWindow = window
            historyKeyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.historyViewModel.reload() }
            }
        }
        historyViewModel.reload()
        historyWindow?.title = UIText.t("历史记录")
        historyWindow?.makeKeyAndOrderFront(nil)
        if historyViewModel.query.isEmpty {
            historyWindow?.makeFirstResponder(nil)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.historyViewModel.query.isEmpty else { return }
                self.historyWindow?.makeFirstResponder(nil)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }
    private func relabelSettingsTabs() {
        guard let tabs = settingsTabs else { return }
        for (item, page) in zip(tabs.tabViewItems, SettingsPage.allCases) {
            item.label = page.title; item.viewController?.title = page.title
        }
        settingsWindow?.title = tabs.tabViewItems[tabs.selectedTabViewItemIndex].label
        historyWindow?.title = UIText.t("历史记录")
    }
    private var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.9"
    }
    private var appBuild: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
    }
    @objc private func openHelp() {
        model.reload()
        NSWorkspace.shared.open(UpdateChecker.documentationURL(for: model.settings.interfaceLanguage))
    }
    @objc private func openChangelog() {
        NSWorkspace.shared.open(UpdateChecker.changelogURL)
    }
    @objc private func openIssues() {
        NSWorkspace.shared.open(UpdateChecker.issuesURL)
    }
    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
           NSWorkspace.shared.open(url) { return }
        requestAccessibility()
    }
    @objc private func openAbout() {
        model.reload()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 3
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph
        ]
        let linkAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
            .link: UpdateChecker.repositoryURL,
            .paragraphStyle: paragraph
        ]
        let credits = NSMutableAttributedString(string: UIText.t("轻量级 macOS 菜单栏 AI 润色小助手") + "\n", attributes: baseAttrs)
        credits.append(NSAttributedString(string: "github.com/InkCitrus/NaturalKana-Helper\n", attributes: linkAttrs))
        credits.append(NSAttributedString(string: "MIT License · Derived from NaturalKana / azooKey", attributes: baseAttrs))
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "NaturalKana Helper",
            .applicationVersion: appVersion,
            .version: appBuild,
            .credits: credits
        ])
    }
    @objc private func checkForUpdates() {
        guard !checkingUpdates else { return }
        model.reload()
        checkingUpdates = true
        let currentVersion = appVersion
        let currentBuild = appBuild
        Task { [weak self] in
            guard let self else { return }
            defer { self.checkingUpdates = false }
            let alert = NSAlert()
            alert.alertStyle = .informational
            do {
                switch try await UpdateChecker().check(currentVersion: currentVersion) {
                case .updateAvailable(let current, let latest):
                    alert.messageText = UIText.t("发现新版本 %@", latest.tag)
                    var info = UIText.t("当前版本：%@（构建 %@）", current, currentBuild) + "\n" + UIText.t("最新版本：%@", latest.tag)
                    if !latest.notes.isEmpty { info += "\n\n" + latest.notes }
                    alert.informativeText = info
                    alert.addButton(withTitle: UIText.t("前往下载"))
                    alert.addButton(withTitle: UIText.t("稍后"))
                    NSApp.activate(ignoringOtherApps: true)
                    if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(latest.url) }
                case .upToDate(let current, let latest):
                    alert.messageText = UIText.t("已是最新版本")
                    alert.informativeText = UIText.t("当前版本 %@（构建 %@）已是最新正式版。", current, currentBuild)
                    alert.addButton(withTitle: UIText.t("好"))
                    alert.addButton(withTitle: UIText.t("查看发布页"))
                    NSApp.activate(ignoringOtherApps: true)
                    if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(latest.url) }
                }
            } catch {
                alert.alertStyle = .warning
                alert.messageText = UIText.t("检查更新失败")
                alert.informativeText = UIText.t("无法连接 GitHub 获取最新版本，请检查网络后重试，或直接打开发布页查看。")
                alert.addButton(withTitle: UIText.t("打开发布页"))
                alert.addButton(withTitle: UIText.t("关闭"))
                NSApp.activate(ignoringOtherApps: true)
                if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(UpdateChecker.releasesPageURL) }
            }
        }
    }

    // MARK: - Checking

    func check(selectAll: Bool = false) async {
        panel.close(); session = nil; model.invalidate()
        guard AXIsProcessTrusted() else {
            requestAccessibility()
            panel.show(notice: UIText.t("请先在“系统设置 → 隐私与安全性 → 辅助功能”里允许 NaturalKana Helper，再按 %@。", shortcut), near: nil)
            return
        }
        await Keystrokes.waitForModifiersReleased()
        guard !Task.isCancelled else { return }
        model.reload()
        let app = NSWorkspace.shared.frontmostApplication
        var field = FocusedField.current()
        if field?.isSecure == true || IsSecureEventInputEnabled() {
            panel.show(notice: UIText.t("这是密码输入框，不会检查。"), near: nil); return
        }
        let usesNativeSelection = app?.bundleIdentifier == "abnerworks.Typora"
        if model.settings.enableManualAccessibility, !usesNativeSelection, let pid = app?.processIdentifier,
           !FocusedField.isTextAccessible(field), !manualAccessibilityPIDs.contains(pid) {
            if manualAccessibilityPIDs.count >= 64 { manualAccessibilityPIDs.removeAll() }
            manualAccessibilityPIDs.insert(pid)
            if FocusedField.enableManualAccessibility(for: pid) {
                for _ in 0..<6 {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                    field = FocusedField.current()
                    if FocusedField.isTextAccessible(field) { break }
                }
                if field?.isSecure == true || IsSecureEventInputEnabled() {
                    panel.show(notice: UIText.t("这是密码输入框，不会检查。"), near: nil); return
                }
            }
        }
        if selectAll {
            guard let app else { return }
            if !usesNativeSelection, let field, let value = field.value, !value.isEmpty,
               field.select(NSRange(location: 0, length: value.utf16.count)), field.selectedText == value {
                // Accessibility can select exactly this input field.
            } else {
                guard await Keystrokes.selectAll(in: app.processIdentifier) else { return }
            }
            field = FocusedField.current()
        }
        guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == app?.processIdentifier else { return }
        var found: (text: String, source: Source, anchor: NSRect?)?
        var fieldHasText = false
        // Web editors such as Typora can report a value or selection offsets that do not match what is on screen.
        // Offsets are trusted only when they select the same text the field (or a copy) reports as selected.
        var trustedSelection: NSRange?
        // Copying is a fallback and a cross-check; do it at most once per check.
        var copy: String??
        func copySelection() async -> String? {
            if copy == nil { copy = .some(await Keystrokes.copySelection(in: app?.processIdentifier)) }
            return copy ?? nil
        }
        if usesNativeSelection, let app, let field {
            // Even AXSelectedText is wrong in Typora after math or tables: only the app's
            // native copy is authoritative. Save opaque markers to survive panel focus.
            var marker = NativeTextSelection.current(in: field)
            let initial = marker
            let hadSelection = marker?.text.map { !$0.isEmpty } ?? (field.selectedRange.map { $0.length > 0 } ?? false)
            var copied: String?
            if hadSelection || selectAll {
                copied = await Keystrokes.copySelection(in: app.processIdentifier)
            } else {
                guard let sentence = marker?.sentence(), let expected = sentence.text, sentence.select() else {
                    panel.show(notice: UIText.t("请先选中要检查的那一句，再按 %@。", shortcut), near: nil); return
                }
                copied = await Keystrokes.copySelection(in: app.processIdentifier)
                guard copied == expected else {
                    if field.isFocused { _ = initial?.select() }
                    panel.show(notice: UIText.t("请先选中要检查的那一句，再按 %@。", shortcut), near: sentence.bounds); return
                }
                marker = sentence
            }
            if let copied, !copied.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                found = (copied, .native(field, marker, hadSelection ? nil : initial), marker?.bounds ?? anchor(field, nil))
            }
        }
        if !usesNativeSelection, let field, let value = field.value, let selection = field.selectedRange {
            fieldHasText = !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let length = (value as NSString).length
            let inBounds = selection.location != NSNotFound && selection.location >= 0 && selection.location <= length && selection.length >= 0 && selection.length <= length - selection.location
            var agrees = selection.length == 0
            if !agrees, inBounds {
                var reported = field.selectedText
                if reported == nil { reported = await copySelection() }
                agrees = reported == (value as NSString).substring(with: selection)
            }
            if agrees {
                trustedSelection = selection
                switch FieldDraft.make(value: value, selection: selection) {
                case .success(let draft):
                    found = (draft.text, .field(field, draft.range), anchor(field, draft.range))
                case .failure(let problem) where selection.length == 0 && problem != .empty:
                    panel.show(notice: message(problem), near: anchor(field, selection)); return
                case .failure:
                    // An empty or partial value, or an unusable selection: fall through to the selected text
                    // and then to a copy before giving up.
                    break
                }
            }
        }
        if !usesNativeSelection, found == nil, let field, let selected = field.selectedText, !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            found = (selected, .selection(field, trustedSelection), anchor(field, field.selectedRange))
        }
        if !usesNativeSelection, found == nil, let copied = await copySelection(), !copied.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            found = (copied, .copied(field), anchor(field, field?.selectedRange))
        }
        guard let found else {
            panel.show(notice: fieldHasText ? message(.empty) : UIText.t("这个 App 不提供输入框里的文字。请先选中要检查的那一句，再按 %@。", shortcut), near: anchor(field, field?.selectedRange))
            return
        }
        let source = found.source, anchor = found.anchor
        // A selected paragraph often carries its line break (Typora and other web editors): check the text
        // inside it, and put the surrounding spaces and line breaks back when replacing.
        let lead = String(found.text.prefix(while: \.isWhitespace)), trail = String(found.text.reversed().prefix(while: \.isWhitespace).reversed())
        let text: String
        if case .field = source { text = found.text } else { text = String(found.text.dropFirst(lead.count).dropLast(trail.count)) }
        guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == app?.processIdentifier else { return }
        guard !text.contains(where: \.isNewline) else { panel.show(notice: message(.multiline), near: anchor); return }
        guard text.count <= 200 else { panel.show(notice: message(.tooLong), near: anchor); return }
        let snapshot = DraftSnapshot(text: text, fieldID: "helper-" + UUID().uuidString, appID: app?.bundleIdentifier ?? "")
        session = Session(app: app, source: source, snapshot: snapshot, selected: found.text, lead: lead, trail: trail)
        panel.show(model: model, original: text, near: anchor, accept: { [weak self] index in
                       self?.runOperation { [weak self] in await self?.accept(index) }
                   },
                   explain: { [weak self] index in self?.model.explainActive(index) },
                   dismiss: { [weak self] in self?.dismiss() },
                   retry: { [weak self] in self?.retryCurrent() },
                   dismissOnOutsideClick: { [weak self] in self?.dismiss(restoreFocus: false) })
        model.update(snapshot, explicit: true)
    }

    private func retryCurrent() {
        guard let session else { return }
        model.update(session.snapshot, explicit: true)
    }

    /// Where the panel goes for text in `field`: first `AXBoundsForRange` (with single-character boundary fallback),
    /// then `AXSelectedTextMarkerRange` / `AXBoundsForTextMarkerRange` (for WebKit, Safari, Chromium, and Electron),
    /// then a compact field's frame, and finally the mouse pointer when the app does not expose text geometry.
    private func anchor(_ field: FocusedField?, _ range: NSRange?) -> NSRect {
        let frame = field?.frame
        let windowFrame = field?.windowFrame
        let screens = NSScreen.screens.map(\.frame)
        let isPlausible: (NSRect) -> Bool = { rect in
            PanelPlacement.isPlausibleTextAnchor(rect, fieldFrame: frame, windowFrame: windowFrame, screens: screens)
        }
        if let field, let range, let rect = field.bounds(for: range, matching: isPlausible) { return rect }
        if let field, let rect = NativeTextSelection.current(in: field, logUnavailable: false)?.bounds, isPlausible(rect) { return rect }
        if let frame, frame.height > 0, frame.height <= 120, isPlausible(frame) { return frame }
        return NSRect(origin: NSEvent.mouseLocation, size: .zero)
    }

    private func message(_ problem: FieldDraft.Problem) -> String {
        switch problem {
        case .empty: UIText.t("光标附近没有可检查的句子。也可以先选中要检查的那一句，再按 %@。", shortcut)
        case .multiline: UIText.t("一次只能检查一行，请缩小选区。")
        case .tooLong: UIText.t("选中的内容或当前句子超过 200 字。请缩小选区后再按 %@。", shortcut)
        }
    }

    private func dismiss(restoreFocus: Bool = true) {
        operation?.cancel()
        panel.close(); model.dismiss()
        if restoreFocus {
            session?.app?.activate()
            if let session, case .native(let field, _, let initial) = session.source,
               field.isFocused, NativeTextSelection.current(in: field)?.text == session.selected { _ = initial?.select() }
        }
        session = nil
    }

    private func accept(_ index: Int) async {
        guard let session, let text = model.acceptActive(index, snapshot: session.snapshot) else { dismiss(); return }
        self.session = nil
        panel.close()
        let original = session.snapshot.text
        guard let app = session.app, !app.isTerminated else { return }
        app.activate()
        let targetField: FocusedField? = switch session.source {
        case .native(let field, _, _), .field(let field, _): field
        case .selection(let field, _), .copied(let field): field
        }
        for _ in 0..<20 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
               targetField?.isFocused != false { break }
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard !Task.isCancelled, Keystrokes.canEdit(app.processIdentifier) else { return }
        switch session.source {
        case .native(let field, let marker, _):
            guard field.isFocused else { replacementFailed(text); return }
            // Prefer the selection still present. Restore an opaque marker only in the
            // same field and only when its text still matches the original snapshot.
            var selected = await Keystrokes.copySelection(in: app.processIdentifier)
            if selected != session.selected, let marker, marker.text == session.selected, marker.select() {
                selected = await Keystrokes.copySelection(in: app.processIdentifier)
            }
            guard selected == session.selected, field.isFocused else { replacementFailed(text); return }
            _ = await Keystrokes.paste(session.lead + text + session.trail, in: app.processIdentifier)
        case .field(let field, let range):
            guard field.isFocused, let value = field.value, NSMaxRange(range) <= value.utf16.count,
                  (value as NSString).substring(with: range) == original else { replacementFailed(text); return }
            if field.replace(range, with: text) { return }
            // A partially successful Accessibility edit must never be pasted a second time.
            guard field.value == value, field.select(range) else { replacementFailed(text); return }
            guard await Keystrokes.copySelection(in: app.processIdentifier) == original else { replacementFailed(text); return }
            _ = await Keystrokes.paste(text, in: app.processIdentifier)
        case .selection(let field, let range):
            guard field?.isFocused != false else { replacementFailed(text); return }
            if let field, let range { _ = field.select(range) }
            await replaceSelection(original: session.selected, with: session.lead + text + session.trail, app: app, field: field)
        case .copied(let field):
            await replaceSelection(original: session.selected, with: session.lead + text + session.trail, app: app, field: field)
        }
    }

    private func replaceSelection(original: String, with text: String, app: NSRunningApplication, field: FocusedField?) async {
        guard field?.isFocused != false else { replacementFailed(text); return }
        var selected = await Keystrokes.copySelection(in: app.processIdentifier)
        if selected != original {
            // Clicking a suggestion can clear WeChat's selection. Restore it only if the entire draft still matches.
            // A field known to hold more than the draft (a document) is never selected as a whole.
            guard field?.value.map({ $0 == original }) ?? true else { replacementFailed(text); return }
            guard await Keystrokes.selectAll(in: app.processIdentifier) else { return }
            selected = await Keystrokes.copySelection(in: app.processIdentifier)
        }
        guard !Task.isCancelled else { return }
        guard selected == original, field?.isFocused != false else { replacementFailed(text); return }
        _ = await Keystrokes.paste(text, in: app.processIdentifier)
    }
    private func replacementFailed(_ text: String) {
        guard !Task.isCancelled else { return }
        copyInstead(text, UIText.t("原句或选区已经变了，未替换。建议已复制，请重新选中原句。"))
    }

    private func copyInstead(_ text: String, _ notice: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        panel.show(notice: notice, near: nil)
    }
}

/// A panel that takes keys (numbers, Esc) without activating the helper, so the target app stays frontmost.
@MainActor final class HelperPanel {
    private final class KeyPanel: NSPanel {
        var onKey: ((NSEvent) -> Bool)?
        var onCancel: (() -> Void)?
        override var canBecomeKey: Bool { true }
        var isEditingText: Bool { (firstResponder as? NSTextView)?.isEditable == true }
        var isComposingText: Bool { (firstResponder as? NSTextView)?.hasMarkedText() == true }
        override func keyDown(with event: NSEvent) {
            if !isEditingText, onKey?(event) == true { return }
            super.keyDown(with: event)
        }
        // Esc exits inline text editing first (never interrupts IME composition), then closes the panel.
        override func cancelOperation(_ sender: Any?) {
            if isComposingText { return }
            if isEditingText { makeFirstResponder(nil); return }
            onCancel?()
        }
        // Accessory apps without an Edit menu still need standard ⌘A/⌘C/⌘V/⌘X/⌘Z inside inline text fields.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard isEditingText, let key = event.charactersIgnoringModifiers?.lowercased() else {
                return super.performKeyEquivalent(with: event)
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == [.command] {
                switch key {
                case "a": if NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self) { return true }
                case "c": if NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self) { return true }
                case "v": if NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self) { return true }
                case "x": if NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self) { return true }
                case "z": if let undo = firstResponder?.undoManager, undo.canUndo { undo.undo(); return true }
                default: break
                }
            } else if flags == [.command, .shift], key == "z", let undo = firstResponder?.undoManager, undo.canRedo {
                undo.redo(); return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }
    private let window: KeyPanel = {
        let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true; panel.level = .popUpMenu; panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = true
        panel.collectionBehavior = [.transient, .fullScreenAuxiliary, .moveToActiveSpace]
        return panel
    }()
    private var anchor: NSRect?
    private var hideTask: Task<Void, Never>?
    private var outsideClick: (() -> Void)?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    /// Where the user dragged the panel, relative to its automatic position; kept across checks.
    private static let offsetKey = "NaturalKanaHelperPanelOffset"
    private var offset: NSSize
    private var automaticOrigin = NSPoint.zero
    /// Chosen once per popup, so the panel never jumps from below the sentence to above it as it grows.
    private var placement: PanelPlacement?
    /// Where the helper itself last put the panel. AppKit reports that move later on the main queue,
    /// so only a move to any other origin is the user's drag.
    private var placedOrigin: NSPoint?
    private var moveObserver: NSObjectProtocol?

    init() {
        let defaults = UserDefaults.standard
        // Earlier builds also recorded the panel's own moves as drags; start from the automatic position once.
        if defaults.integer(forKey: "\(Self.offsetKey).version") < 2 {
            defaults.removeObject(forKey: "\(Self.offsetKey).x"); defaults.removeObject(forKey: "\(Self.offsetKey).y")
            defaults.set(2, forKey: "\(Self.offsetKey).version")
        }
        offset = NSSize(width: defaults.double(forKey: "\(Self.offsetKey).x"), height: defaults.double(forKey: "\(Self.offsetKey).y"))
        moveObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.movedByUser() }
        }
    }
    private func movedByUser() {
        guard window.isVisible else { return }
        // Pixel rounding of the helper's own placement is not a drag.
        if let placedOrigin, abs(window.frame.minX - placedOrigin.x) <= 1, abs(window.frame.minY - placedOrigin.y) <= 1 { return }
        offset = NSSize(width: window.frame.minX - automaticOrigin.x, height: window.frame.minY - automaticOrigin.y)
        UserDefaults.standard.set(offset.width, forKey: "\(Self.offsetKey).x")
        UserDefaults.standard.set(offset.height, forKey: "\(Self.offsetKey).y")
    }
    /// Double-clicking the handle puts the panel back under the sentence.
    func resetPosition() {
        offset = .zero
        UserDefaults.standard.removeObject(forKey: "\(Self.offsetKey).x")
        UserDefaults.standard.removeObject(forKey: "\(Self.offsetKey).y")
        fit()
    }
    var dragHandle: AnyView {
        AnyView(PanelDragHandle { [weak self] in self?.resetPosition() }
            .frame(width: 30, height: 24)
            .overlay { Image(systemName: "line.3.horizontal").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).allowsHitTesting(false) }
            .help(UIText.t("拖动可移动建议框，双击恢复默认位置")))
    }

    func show(model: SuggestionModel, original: String, near anchor: NSRect?, accept: @escaping (Int) -> Void, explain: @escaping (Int) -> Void,
              dismiss: @escaping () -> Void, retry: @escaping () -> Void, dismissOnOutsideClick: @escaping () -> Void) {
        hideTask?.cancel()
        window.onCancel = dismiss
        outsideClick = dismissOnOutsideClick
        window.onKey = { event in
            if event.keyCode == UInt16(kVK_Escape) { dismiss(); return true }
            if let digit = event.charactersIgnoringModifiers.flatMap(Int.init), (1...9).contains(digit), digit <= model.activeSuggestions.count {
                // ⌥ + number asks why; the number alone uses the suggestion.
                if event.modifierFlags.contains(.option) { explain(digit - 1) } else { accept(digit - 1) }
                return true
            }
            return false
        }
        present(near: anchor) { _, width in
            HelperPanelView(model: model, original: original, dragHandle: dragHandle, width: width,
                            accept: accept, explain: explain, dismiss: dismiss, retry: retry,
                            onLayoutChange: { [weak self] in
                                guard let self, self.window.isVisible else { return }
                                self.fit()
                            },
                            onEndEditing: { [weak self] in
                                guard let self, self.window.isVisible else { return }
                                self.window.makeFirstResponder(nil)
                            })
        }
    }
    /// A short message that closes by itself.
    func show(notice: String, near anchor: NSRect?) {
        hideTask?.cancel()
        window.onCancel = { [weak self] in self?.close() }
        outsideClick = { [weak self] in self?.close() }
        window.onKey = { [weak self] _ in self?.close(); return true }
        present(near: anchor) { _, width in NoticeView(text: notice, width: min(360, width)) }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.close() }
        }
    }
    func close() {
        hideTask?.cancel(); window.orderOut(nil)
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        globalClickMonitor = nil; localClickMonitor = nil; outsideClick = nil
    }

    private func watchOutsideClicks() {
        guard globalClickMonitor == nil, localClickMonitor == nil else { return }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            MainActor.assumeIsolated {
                // Clicking a system IME candidate popup while composing in the intent box must not dismiss the card.
                guard let self, !self.window.isComposingText else { return }
                self.outsideClick?()
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window !== self.window { self.outsideClick?() }
            }
            return event
        }
    }

    private func present<Content: View>(near anchor: NSRect?, @ViewBuilder content: (CGFloat, CGFloat) -> Content) {
        let anchor = anchor ?? NSRect(origin: NSEvent.mouseLocation, size: .zero)
        self.anchor = anchor
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor.insetBy(dx: -1, dy: -1)) }?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let placement = PanelPlacement(anchor: anchor, screen: screen, height: PanelPlacement.reservedHeight)
        self.placement = placement
        let maximumHeight = min(640, placement.availableHeight(anchor: anchor, screen: screen))
        window.contentView = PanelContentView(rootView: content(maximumHeight, min(480, screen.width)), maximumHeight: maximumHeight) { [weak self] in
            guard let self, self.window.isVisible else { return }
            self.fit()
        }
        fit()
        window.makeKeyAndOrderFront(nil)
        watchOutsideClicks()
    }
    /// Keeps the panel just below the sentence (above it near the bottom of the screen) as its content changes.
    /// The edge next to the sentence stays put: the waiting pill and the card that replaces it share one position.
    func fit() {
        guard let content = window.contentView, let anchor else { return }
        let size = content.fittingSize
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor.insetBy(dx: -1, dy: -1)) }?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let placement = self.placement ?? PanelPlacement(anchor: anchor, screen: screen, height: size.height)
        self.placement = placement
        automaticOrigin = placement.origin(anchor: anchor, screen: screen, size: size)
        // Old drag offsets and a growing explanation must never push the card over the original sentence.
        let frame = placement.frame(anchor: anchor, screen: screen, size: size, offset: offset)
        placedOrigin = frame.origin
        window.setFrame(frame, display: true)
    }
}

private struct HelperPanelView: View {
    @ObservedObject var model: SuggestionModel
    let original: String
    let dragHandle: AnyView
    let width: CGFloat
    let accept: (Int) -> Void
    let explain: (Int) -> Void
    let dismiss: () -> Void
    let retry: () -> Void
    let onLayoutChange: () -> Void
    let onEndEditing: () -> Void
    var body: some View {
        SuggestionCard(status: model.status, suggestions: model.activeSuggestions, language: model.suggestionLanguage, original: original,
                       highlightChanges: model.settings.highlightChanges, draftIsNatural: model.draftIsNatural,
                       draftReading: model.draftReading, explanations: model.explanations, explainedIndex: model.explainedIndex,
                       intentState: model.intentState, showingIntentSuggestions: model.isShowingIntentSuggestions,
                       canReturnToOriginal: model.isShowingIntentSuggestions && !model.suggestions.isEmpty,
                       dragHandle: dragHandle, width: width, accept: accept, explain: explain, dismiss: dismiss, retry: retry,
                       submitIntent: { model.checkIntent($0) }, clearIntent: { model.clearIntent() },
                       onLayoutChange: onLayoutChange, onEndEditing: onEndEditing)
    }
}

private struct NoticeView: View {
    let text: String
    let width: CGFloat
    var body: some View {
        Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            .padding(12).frame(width: width, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}
#endif
