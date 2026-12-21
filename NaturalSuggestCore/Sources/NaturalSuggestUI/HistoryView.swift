#if os(macOS)
import AppKit
import Combine
import Darwin
import SwiftUI
import NaturalSuggestCore

private final class DirectoryWatcher: @unchecked Sendable {
    private var source: DispatchSourceFileSystemObject?
    private var debounce: DispatchWorkItem?
    private let onChange: @Sendable () -> Void

    init?(directory: URL, onChange: @escaping @Sendable () -> Void) {
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        self.onChange = onChange
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.debounce?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.onChange()
            }
            self.debounce = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
        source.setCancelHandler {
            close(fd)
        }
        self.source = source
        source.resume()
    }

    deinit {
        debounce?.cancel()
        source?.cancel()
    }
}

@MainActor public final class HistoryViewModel: ObservableObject {
    private struct UndoSnapshot {
        let entries: [HistoryEntry]
        let label: String
    }

    private static let maxUndoDepth = 20

    public let store: HistoryStore
    @Published public private(set) var entries: [HistoryEntry] = []
    @Published public var message = ""
    @Published public var query = ""
    @Published public var activeTabIndex: Int = 0
    @Published public var requestedSearchFocus = false
    @Published public var selectedIDs: Set<String> = []
    @Published public private(set) var undoBannerText: String?

    private var undoStack: [UndoSnapshot] = []
    private var bannerTask: Task<Void, Never>?
    private var changeObserver: AnyCancellable?
    private var directoryWatcher: DirectoryWatcher?
    private var browserServer: HistoryBrowserServer?

    public var canUndo: Bool { !undoStack.isEmpty }

    public init(store: HistoryStore = HistoryStore()) {
        self.store = store
        changeObserver = NotificationCenter.default.publisher(for: .naturalKanaHistoryDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reload() }
            }
        reload()
    }

    private func startDirectoryWatcherIfNeeded() {
        guard directoryWatcher == nil,
              FileManager.default.fileExists(atPath: store.directory.path) else { return }
        directoryWatcher = DirectoryWatcher(directory: store.directory) { [weak self] in
            Task { @MainActor [weak self] in
                self?.reload()
            }
        }
    }

    public func reload() {
        do {
            entries = try store.load()
            let pendingIDs = Set(entries.lazy.filter { $0.cardStatus == .pending }.map(\.id))
            let pruned = selectedIDs.intersection(pendingIDs)
            if pruned != selectedIDs {
                selectedIDs = pruned
            }
            message = ""
            startDirectoryWatcherIfNeeded()
        } catch {
            message = UIText.t("无法读取历史记录文件。")
        }
    }

    public func matchesQuery(_ entry: HistoryEntry) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return true }
        let fields: [String?] = [
            entry.originalDraft,
            entry.acceptedText,
            entry.draftReading,
            entry.userIntent,
            entry.intentDifference,
            entry.explanation,
            entry.note,
            entry.ankiModel,
        ]
        return fields.compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(term) }
            || entry.changedSpans.contains { $0.localizedCaseInsensitiveContains(term) }
    }

    public var selectedPendingEntries: [HistoryEntry] {
        entries.filter { $0.cardStatus == .pending && selectedIDs.contains($0.id) }
    }

    public func toggleSelection(_ id: String) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    public func toggleSelectAllVisible() {
        let visiblePending = entries.filter { $0.cardStatus == .pending && matchesQuery($0) }.map(\.id)
        guard !visiblePending.isEmpty else { return }
        let visibleSet = Set(visiblePending)
        if visibleSet.isSubset(of: selectedIDs) {
            selectedIDs.subtract(visibleSet)
        } else {
            selectedIDs.formUnion(visibleSet)
        }
    }

    public func clearSelection() {
        selectedIDs.removeAll()
    }

    private func pushUndo(previous: [HistoryEntry], label: String) {
        undoStack.append(UndoSnapshot(entries: previous, label: label))
        if undoStack.count > Self.maxUndoDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoDepth)
        }
        undoBannerText = label
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.undoBannerText = nil
        }
    }

    public func undo() {
        guard let snapshot = undoStack.popLast() else { return }
        bannerTask?.cancel()
        undoBannerText = nil
        do {
            try store.replaceAll(snapshot.entries)
            reload()
            NotificationCenter.default.post(name: .naturalKanaHistoryDidChange, object: nil)
        } catch {
            undoStack.append(snapshot)
            message = UIText.t("更新历史状态失败。")
        }
    }

    public func handleEscape() -> Bool {
        if !query.isEmpty {
            query = ""
            return true
        }
        if !selectedIDs.isEmpty {
            selectedIDs.removeAll()
            return true
        }
        return false
    }

    public func setStatus(_ entry: HistoryEntry, _ status: HistoryCardStatus) {
        guard entry.cardStatus != status else { return }
        let previous = entries
        do {
            try store.updateStatus(id: entry.id, status: status)
            reload()
            let label: String = switch status {
            case .skipped: UIText.t("已忽略")
            case .created: UIText.t("已标为已制卡")
            case .pending: UIText.t("已移回待挑选")
            }
            pushUndo(previous: previous, label: label)
        } catch {
            message = UIText.t("更新历史状态失败。")
        }
    }

    public func setStatusForSelected(_ status: HistoryCardStatus) {
        let targets = Set(selectedPendingEntries.map(\.id))
        guard !targets.isEmpty else { return }
        let previous = entries
        do {
            try store.updateStatus(ids: targets, status: status)
            selectedIDs.subtract(targets)
            reload()
            pushUndo(previous: previous, label: UIText.t("已批量更新"))
        } catch {
            message = UIText.t("更新历史状态失败。")
        }
    }

    public func delete(_ entry: HistoryEntry) {
        let previous = entries
        do {
            try store.remove(id: entry.id)
            selectedIDs.remove(entry.id)
            reload()
            pushUndo(previous: previous, label: UIText.t("已删除"))
        } catch {
            message = UIText.t("删除历史记录失败。")
        }
    }

    public func deleteSelected() {
        let targets = Set(selectedPendingEntries.map(\.id))
        guard !targets.isEmpty else { return }
        let previous = entries
        do {
            try store.remove(ids: targets)
            selectedIDs.subtract(targets)
            reload()
            pushUndo(previous: previous, label: UIText.t("已删除"))
        } catch {
            message = UIText.t("删除历史记录失败。")
        }
    }

    public func clear(status: HistoryCardStatus) {
        guard entries.contains(where: { $0.cardStatus == status }) else { return }
        let previous = entries
        do {
            try store.clear(status: status)
            reload()
            let label = status == .created ? UIText.t("已清空已制卡") : UIText.t("已清空已忽略")
            pushUndo(previous: previous, label: label)
        } catch {
            message = UIText.t("清空历史记录失败。")
        }
    }

    public func clearAll() {
        guard !entries.isEmpty else { return }
        let previous = entries
        do {
            try store.clearAll()
            selectedIDs.removeAll()
            reload()
            pushUndo(previous: previous, label: UIText.t("历史记录已清空。"))
        } catch {
            message = UIText.t("清空历史记录失败。")
        }
    }

    public func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        message = ""
    }

    public func openInBrowser(initialTab: HistoryCardStatus, selectedIDs: [String]) {
        let server = browserServer ?? HistoryBrowserServer(store: store)
        browserServer = server
        do {
            let url = try server.browserURL(initialTab: initialTab.rawValue, selectedIDs: selectedIDs)
            NSWorkspace.shared.open(url)
            message = ""
        } catch {
            do {
                let fallbackItems = selectedIDs.isEmpty
                    ? entries
                    : entries.filter { selectedIDs.contains($0.id) }
                let url = try store.writeYomitanReviewHTML(entries: fallbackItems)
                NSWorkspace.shared.open(url)
                message = ""
            } catch {
                message = UIText.t("无法在浏览器打开历史页面。")
            }
        }
    }

    public func copyAgentInstruction(forSelected items: [HistoryEntry]) {
        guard !items.isEmpty else { return }
        let cliPath = Bundle.main.url(forResource: "nk_history", withExtension: "py")?.path ?? "tools/nk_history.py"
        let historyPath = store.fileURL.path
        let instruction = HistoryStore.agentCardInstruction(for: items, cliPath: cliPath, historyPath: historyPath)
        copyText(instruction)
    }

    public func copyAgentInstruction() {
        let targets = selectedPendingEntries
        if !targets.isEmpty {
            copyAgentInstruction(forSelected: targets)
        }
    }

    public func copyAgentInstruction(for entry: HistoryEntry) {
        copyAgentInstruction(forSelected: [entry])
    }
}

private enum HistoryPalette {
    private static func blended(
        with target: NSColor,
        lightFraction: CGFloat,
        darkFraction: CGFloat
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let base = NSColor.textBackgroundColor.usingColorSpace(.sRGB)
                ?? NSColor.windowBackgroundColor.usingColorSpace(.sRGB)
                ?? (isDark ? NSColor(srgbRed: 0.12, green: 0.12, blue: 0.12, alpha: 1) : .white)
            let tint = target.usingColorSpace(.sRGB) ?? (isDark ? .white : .black)
            let fraction = isDark ? darkFraction : lightFraction
            return base.blended(withFraction: fraction, of: tint) ?? base
        })
    }

    static let canvas = Color(nsColor: .textBackgroundColor)
    static let hoveredRow = blended(with: .labelColor, lightFraction: 0.038, darkFraction: 0.06)
    static let selectedRow = blended(with: .controlAccentColor, lightFraction: 0.065, darkFraction: 0.11)
    static let selectedHoveredRow = blended(with: .controlAccentColor, lightFraction: 0.095, darkFraction: 0.15)
}

private enum HistoryTab: Int, CaseIterable, Identifiable {
    case pending = 0
    case created = 1
    case skipped = 2

    var id: Self { self }

    var status: HistoryCardStatus {
        switch self {
        case .pending: .pending
        case .created: .created
        case .skipped: .skipped
        }
    }

    var title: String {
        switch self {
        case .pending: UIText.t("待挑选")
        case .created: UIText.t("已制卡")
        case .skipped: UIText.t("已忽略")
        }
    }

    var emptyIcon: String {
        switch self {
        case .pending: "checkmark.circle"
        case .created: "rectangle.stack"
        case .skipped: "eye.slash"
        }
    }

    var emptyTitle: String {
        switch self {
        case .pending: UIText.t("暂无待挑选的句子")
        case .created: UIText.t("暂无已制卡的句子")
        case .skipped: UIText.t("暂无已忽略的句子")
        }
    }

    var emptySubtitle: String {
        switch self {
        case .pending: UIText.t("采纳建议后会自动进入这里；勾选值得记忆的句子，一键交由 Agent 总结错因并制卡。")
        case .created: UIText.t("通过 Agent 或手动标记为已制卡的句子会归档到这里。")
        case .skipped: UIText.t("已忽略的句子不会进入待制卡列表，再次采纳同一句也不会重复出现。")
        }
    }
}

private enum PendingHistoryConfirmation {
    case deleteSingle(HistoryEntry)
    case deleteSelected(Int)
    case clearStatus(HistoryCardStatus, Int)
    case clearAll

    var title: String {
        switch self {
        case .deleteSingle:
            UIText.t("确定删除这条历史记录吗？")
        case .deleteSelected(let count):
            UIText.t("确定删除所选的 %@ 条历史记录吗？", "\(count)")
        case .clearStatus(let status, _):
            status == .created
                ? UIText.t("确定清空全部已制卡记录吗？")
                : UIText.t("确定清空全部已忽略记录吗？")
        case .clearAll:
            UIText.t("确定清空全部历史记录吗？")
        }
    }

    var message: String {
        let safetyNote = UIText.t("此操作只会删除本地 history.json 中的记录，不会影响 Anki 中已创建的卡片。")
        switch self {
        case .deleteSingle(let entry):
            let text = entry.acceptedText
            let preview = text.count > 80 ? String(text.prefix(80)) + "…" : text
            return "\(preview)\n\(safetyNote)"
        case .deleteSelected, .clearStatus, .clearAll:
            return safetyNote
        }
    }

    var confirmButtonTitle: String {
        switch self {
        case .deleteSingle:
            UIText.t("删除")
        case .deleteSelected(let count):
            UIText.t("删除所选 (%@)", "\(count)")
        case .clearStatus(let status, _):
            status == .created ? UIText.t("清空已制卡") : UIText.t("清空已忽略")
        case .clearAll:
            UIText.t("清空全部历史")
        }
    }
}

public struct HistoryView: View {
    @ObservedObject private var viewModel: HistoryViewModel
    @State private var pendingConfirmation: PendingHistoryConfirmation?
    @State private var copiedCount: Int?
    @FocusState private var searchFocused: Bool

    public init(viewModel: HistoryViewModel) {
        self.viewModel = viewModel
    }

    private var activeTab: HistoryTab {
        HistoryTab(rawValue: viewModel.activeTabIndex) ?? .pending
    }

    private var trimmedQuery: String {
        viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func count(for tab: HistoryTab) -> Int {
        viewModel.entries.filter { $0.cardStatus == tab.status && viewModel.matchesQuery($0) }.count
    }

    private func totalCount(for status: HistoryCardStatus) -> Int {
        viewModel.entries.filter { $0.cardStatus == status }.count
    }

    private var createdTotalCount: Int { totalCount(for: .created) }
    private var ignoredTotalCount: Int { totalCount(for: .skipped) }
    private var selectedCount: Int { viewModel.selectedPendingEntries.count }
    private var allVisibleSelected: Bool {
        !filteredEntries.isEmpty && filteredEntries.allSatisfy { viewModel.selectedIDs.contains($0.id) }
    }

    private var filteredEntries: [HistoryEntry] {
        viewModel.entries.filter { $0.cardStatus == activeTab.status && viewModel.matchesQuery($0) }
    }

    private var otherTabMatches: [(HistoryTab, Int)] {
        guard !trimmedQuery.isEmpty else { return [] }
        return HistoryTab.allCases.compactMap { tab in
            guard tab != activeTab else { return nil }
            let hits = count(for: tab)
            return hits > 0 ? (tab, hits) : nil
        }
    }

    private var yomitanTargets: [HistoryEntry] {
        if activeTab == .pending && selectedCount > 0 {
            return viewModel.selectedPendingEntries
        }
        return filteredEntries
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                HStack(spacing: 18) {
                    ForEach(HistoryTab.allCases) { tab in
                        filterTab(tab)
                    }
                }
                .fixedSize()

                Spacer(minLength: 10)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                    TextField(UIText.t("搜索历史…"), text: $viewModel.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .focused($searchFocused)
                    if !viewModel.query.isEmpty {
                        Button {
                            viewModel.query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help(UIText.t("清除搜索"))
                        .accessibilityLabel(UIText.t("清除搜索"))
                    }
                }
                .padding(.horizontal, 9)
                .frame(minWidth: 120, maxWidth: 185)
                .frame(height: 25)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(searchFocused ? 0.065 : 0.045))
                )
                .overlay {
                    if searchFocused {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 0.75)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 10)

            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 0.5)

            if !viewModel.message.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                    Text(viewModel.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 7)

                Rectangle()
                    .fill(Color.primary.opacity(0.07))
                    .frame(height: 0.5)
            }

            ZStack(alignment: .bottom) {
                if filteredEntries.isEmpty {
                    emptyStateView
                } else {
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(filteredEntries.enumerated()), id: \.element.id) { idx, entry in
                                let isSelectable = activeTab == .pending
                                HistoryEntryRow(
                                    entry: entry,
                                    isSelectable: isSelectable,
                                    isSelected: isSelectable && viewModel.selectedIDs.contains(entry.id),
                                    onToggleSelect: {
                                        viewModel.toggleSelection(entry.id)
                                    },
                                    onSetStatus: { status in
                                        viewModel.setStatus(entry, status)
                                    },
                                    onCopySentence: {
                                        viewModel.copyText(entry.acceptedText)
                                    },
                                    onCopyOriginal: {
                                        viewModel.copyText(entry.originalDraft)
                                    },
                                    onCopyLapis: {
                                        viewModel.copyText(entry.highlightedSentenceHTML)
                                    },
                                    onDelete: {
                                        pendingConfirmation = .deleteSingle(entry)
                                    }
                                )
                                if idx + 1 < filteredEntries.count {
                                    Rectangle()
                                        .fill(Color.primary.opacity(0.06))
                                        .frame(height: 0.5)
                                        .padding(.leading, isSelectable ? 47 : 20)
                                        .padding(.trailing, 14)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if let banner = viewModel.undoBannerText {
                    HStack(spacing: 8) {
                        Text(banner)
                            .foregroundStyle(.primary.opacity(0.88))
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Button {
                            viewModel.undo()
                        } label: {
                            Text(UIText.t("撤销"))
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill(Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
                    .padding(.bottom, 10)
                    .fixedSize()
                }
            }

            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 0.5)

            footerBar
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
        }
        .frame(minWidth: 560, minHeight: 320)
        .background(HistoryPalette.canvas)
        .onAppear { viewModel.reload() }
        .onChange(of: viewModel.requestedSearchFocus) { requested in
            if requested {
                searchFocused = true
                viewModel.requestedSearchFocus = false
            }
        }
        .confirmationDialog(
            pendingConfirmation?.title ?? "",
            isPresented: Binding(
                get: { pendingConfirmation != nil },
                set: { if !$0 { pendingConfirmation = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingConfirmation
        ) { confirmation in
            Button(confirmation.confirmButtonTitle, role: .destructive) {
                switch confirmation {
                case .deleteSingle(let entry):
                    viewModel.delete(entry)
                case .deleteSelected:
                    viewModel.deleteSelected()
                case .clearStatus(let status, _):
                    viewModel.clear(status: status)
                case .clearAll:
                    viewModel.clearAll()
                }
            }
            Button(UIText.t("取消"), role: .cancel) {}
        } message: { confirmation in
            Text(confirmation.message)
        }
    }

    private var footerBar: some View {
        HStack(spacing: 6) {
            if activeTab == .pending {
                let hasCopied = copiedCount != nil
                let isEnabled = selectedCount > 0 || hasCopied
                let promptTitle: String = if let count = copiedCount {
                    UIText.t("已复制 (%@)", "\(count)")
                } else if selectedCount > 0 {
                    UIText.t("复制制卡指令 (%@)", "\(selectedCount)")
                } else {
                    UIText.t("复制制卡指令")
                }

                Button {
                    let count = selectedCount
                    guard count > 0 else { return }
                    viewModel.copyAgentInstruction()
                    copiedCount = count
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                        copiedCount = nil
                    }
                } label: {
                    FooterCapsuleLabel(
                        title: promptTitle,
                        leadingIcon: hasCopied ? "checkmark" : "sparkles",
                        prominent: isEnabled,
                        isEnabled: isEnabled,
                        iconTint: hasCopied ? .green : nil
                    )
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
                .opacity(isEnabled ? 1.0 : 0.40)
                .help(selectedCount == 0 && !hasCopied ? UIText.t("请先勾选需要制卡的句子") : "")
            }

            let browserTitle = UIText.t("在浏览器打开")
            let browserEnabled = !viewModel.entries.isEmpty

            Button {
                let selected = activeTab == .pending ? viewModel.selectedPendingEntries.map(\.id) : []
                viewModel.openInBrowser(initialTab: activeTab.status, selectedIDs: selected)
            } label: {
                FooterCapsuleLabel(
                    title: browserTitle,
                    leadingIcon: "safari",
                    prominent: false,
                    isEnabled: browserEnabled
                )
            }
            .buttonStyle(.plain)
            .disabled(!browserEnabled)
            .opacity(browserEnabled ? 1.0 : 0.40)

            Spacer(minLength: 10)

            if activeTab == .pending && !filteredEntries.isEmpty {
                Button {
                    viewModel.toggleSelectAllVisible()
                } label: {
                    FooterCapsuleLabel(
                        title: allVisibleSelected ? UIText.t("取消选择") : UIText.t("全选"),
                        prominent: false,
                        isEnabled: true,
                        horizontalPadding: 10
                    )
                }
                .buttonStyle(.plain)
            }

            let manageEnabled = !viewModel.entries.isEmpty

            Menu {
                switch activeTab {
                case .pending:
                    Button(selectedCount > 0 ? UIText.t("将所选标为已制卡 (%@)", "\(selectedCount)") : UIText.t("将所选标为已制卡")) {
                        viewModel.setStatusForSelected(.created)
                    }
                    .disabled(selectedCount == 0)

                    Button(selectedCount > 0 ? UIText.t("将所选标为已忽略 (%@)", "\(selectedCount)") : UIText.t("将所选标为已忽略")) {
                        viewModel.setStatusForSelected(.skipped)
                    }
                    .disabled(selectedCount == 0)

                    Button(selectedCount > 0 ? UIText.t("删除所选 (%@)…", "\(selectedCount)") : UIText.t("删除所选…"), role: .destructive) {
                        pendingConfirmation = .deleteSelected(selectedCount)
                    }
                    .disabled(selectedCount == 0)
                case .created:
                    Button(UIText.t("清空已制卡…"), role: .destructive) {
                        pendingConfirmation = .clearStatus(.created, createdTotalCount)
                    }
                    .disabled(createdTotalCount == 0)
                case .skipped:
                    Button(UIText.t("清空已忽略…"), role: .destructive) {
                        pendingConfirmation = .clearStatus(.skipped, ignoredTotalCount)
                    }
                    .disabled(ignoredTotalCount == 0)
                }

                Divider()

                Button(UIText.t("清空全部历史…"), role: .destructive) {
                    pendingConfirmation = .clearAll
                }
                .disabled(!manageEnabled)
            } label: {
                FooterCapsuleLabel(
                    title: UIText.t("整理"),
                    trailingIcon: "chevron.down",
                    prominent: false,
                    isEnabled: manageEnabled,
                    horizontalPadding: 10
                )
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(!manageEnabled)
            .opacity(manageEnabled ? 1.0 : 0.38)
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 8) {
            Spacer()
            if trimmedQuery.isEmpty {
                Image(systemName: activeTab.emptyIcon)
                    .font(.system(size: 25, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(activeTab.emptyTitle)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(activeTab.emptySubtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(UIText.t("没有符合筛选条件的记录"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                if !otherTabMatches.isEmpty {
                    VStack(spacing: 6) {
                        Text(UIText.t("其他分类中有匹配项："))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                        HStack(spacing: 6) {
                            ForEach(otherTabMatches, id: \.0) { tab, hits in
                                Button {
                                    viewModel.activeTabIndex = tab.rawValue
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(tab.title)
                                        Text("\(hits)")
                                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.primary.opacity(0.85))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule().fill(Color.primary.opacity(0.055))
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
    }

    private func filterTab(_ tab: HistoryTab) -> some View {
        let selected = activeTab == tab
        let badgeCount = count(for: tab)
        return Button {
            viewModel.activeTabIndex = tab.rawValue
        } label: {
            HStack(spacing: 5) {
                Text(tab.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.65))
                }
            }
            .padding(.bottom, 2)
            .overlay(alignment: .bottom) {
                if selected {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(height: 2)
                        .offset(y: 12)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

}

private struct FooterCapsuleLabel: View {
    let title: String
    var leadingIcon: String? = nil
    var trailingIcon: String? = nil
    let prominent: Bool
    let isEnabled: Bool
    var iconTint: Color? = nil
    var horizontalPadding: CGFloat = 11

    @State private var isHovered = false

    private var activeHover: Bool { isHovered && isEnabled }

    private var fillColor: Color {
        if prominent {
            return Color.accentColor.opacity(activeHover ? 0.17 : 0.12)
        }
        return Color.primary.opacity(activeHover ? 0.095 : 0.055)
    }

    private var strokeColor: Color {
        if prominent {
            return Color.accentColor.opacity(0.22)
        }
        return Color.primary.opacity(activeHover ? 0.16 : 0.10)
    }

    private var labelColor: Color {
        prominent ? Color.accentColor : Color.primary.opacity(0.84)
    }

    var body: some View {
        HStack(spacing: 5) {
            if let leadingIcon {
                Image(systemName: leadingIcon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(iconTint ?? labelColor)
            }
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(labelColor)
                .lineLimit(1)
            if let trailingIcon {
                Image(systemName: trailingIcon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 5)
        .background(Capsule().fill(fillColor))
        .overlay(Capsule().strokeBorder(strokeColor, lineWidth: 0.5))
        .contentShape(Capsule())
        .fixedSize(horizontal: true, vertical: false)
        .onHover { isHovered = $0 }
    }
}

private struct HistoryEntryRow: View {
    let entry: HistoryEntry
    let isSelectable: Bool
    let isSelected: Bool
    let onToggleSelect: () -> Void
    let onSetStatus: (HistoryCardStatus) -> Void
    let onCopySentence: () -> Void
    let onCopyOriginal: () -> Void
    let onCopyLapis: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false
    @State private var copiedPlain = false
    @State private var isExpanded = false

    private var conciseNote: String? {
        if let explanation = entry.explanation, !explanation.isEmpty { return explanation }
        if let diff = entry.intentDifference, !diff.isEmpty { return diff }
        if entry.sourceKind == .intentRewrite, let intent = entry.userIntent, !intent.isEmpty { return intent }
        return nil
    }

    private var extraDetails: [String] {
        var lines: [String] = []
        if let intent = entry.userIntent, !intent.isEmpty, intent != conciseNote {
            lines.append(UIText.t("原意：%@", intent))
        }
        if let diff = entry.intentDifference, !diff.isEmpty, diff != conciseNote {
            lines.append(UIText.t("偏差：%@", diff))
        }
        if let reading = entry.draftReading, !reading.isEmpty {
            lines.append(UIText.t("原句理解：%@", reading))
        }
        if !entry.alternatives.isEmpty {
            let joined = entry.alternatives.map(\.text).joined(separator: " / ")
            lines.append(UIText.t("备选：%@", joined))
        }
        if let note = entry.note, !note.isEmpty {
            lines.append(UIText.t("说明：%@", note))
        }
        return lines
    }

    private var hasExpandableDetails: Bool {
        conciseNote != nil || !extraDetails.isEmpty
    }

    private func compactTime(_ iso: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime]
        guard let date = parser.date(from: iso) else { return "" }
        let display = DateFormatter()
        display.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM/dd"
        return display.string(from: date)
    }

    private var trailingMeta: String {
        let time = compactTime(entry.createdAt)
        if entry.cardStatus == .created {
            if let model = entry.ankiModel?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
                return time.isEmpty ? model : "\(model) · \(time)"
            }
            if entry.ankiNoteID != nil {
                return time.isEmpty ? "Anki" : "Anki · \(time)"
            }
        }
        return time
    }

    private var showActions: Bool {
        isHovered || copiedPlain
    }

    private var rowFill: Color {
        if isSelected {
            return isHovered ? HistoryPalette.selectedHoveredRow : HistoryPalette.selectedRow
        }
        return isHovered ? HistoryPalette.hoveredRow : Color.clear
    }

    private var hoverOverlayFill: Color {
        isSelected ? HistoryPalette.selectedHoveredRow : HistoryPalette.hoveredRow
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if isSelectable {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(isHovered ? 0.65 : 0.35))
                    .padding(.top, 2.5)
                    .frame(width: 15, alignment: .center)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    HighlightedSuggestion.text(
                        entry.acceptedText,
                        original: entry.originalDraft,
                        enabled: true,
                        segments: entry.segments,
                        language: entry.language
                    )
                    .font(.system(size: 14.5))
                    .lineSpacing(2.5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text(trailingMeta)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .opacity(showActions ? 0 : 1)
                }

                if entry.originalDraft != entry.acceptedText {
                    Text(entry.originalDraft)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .textSelection(.enabled)
                }

                if let note = conciseNote {
                    Text(note)
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .lineLimit(isExpanded ? nil : 3)
                        .lineSpacing(1.5)
                        .textSelection(.enabled)
                        .padding(.top, 0.5)
                }

                if isExpanded {
                    ForEach(Array(extraDetails.enumerated()), id: \.offset) { _, detail in
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .lineSpacing(1.5)
                            .textSelection(.enabled)
                    }
                }

                if !extraDetails.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            isExpanded.toggle()
                        }
                    } label: {
                        Text(isExpanded ? UIText.t("收起") : UIText.t("更多详情"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.accentColor.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 1)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelectable {
                onToggleSelect()
            } else if hasExpandableDetails {
                withAnimation(.easeInOut(duration: 0.14)) {
                    isExpanded.toggle()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(rowFill)
        )
        .overlay(alignment: .topTrailing) {
            if showActions {
                HStack(spacing: 5) {
                    switch entry.cardStatus {
                    case .pending:
                        actionChip(
                            UIText.t("忽略"),
                            icon: "eye.slash",
                            tint: .secondary,
                            help: UIText.t("忽略此句")
                        ) {
                            onSetStatus(.skipped)
                        }
                        actionChip(
                            UIText.t("已制卡"),
                            icon: "checkmark",
                            tint: .accentColor,
                            help: UIText.t("标记为已制卡")
                        ) {
                            onSetStatus(.created)
                        }
                        copyIconButton
                        deleteIconButton
                    case .created:
                        actionChip(
                            UIText.t("移回待挑选"),
                            icon: "arrow.uturn.backward",
                            tint: .secondary,
                            help: UIText.t("移回待挑选")
                        ) {
                            onSetStatus(.pending)
                        }
                        copyIconButton
                        deleteIconButton
                    case .skipped:
                        actionChip(
                            UIText.t("取消忽略"),
                            icon: "arrow.uturn.backward",
                            tint: .accentColor,
                            help: UIText.t("取消忽略")
                        ) {
                            onSetStatus(.pending)
                        }
                        copyIconButton
                        deleteIconButton
                    }
                }
                .fixedSize()
                .padding(.leading, 36)
                .padding(.trailing, 12)
                .padding(.vertical, 3)
                .background(
                    LinearGradient(
                        stops: [
                            .init(color: hoverOverlayFill.opacity(0), location: 0.0),
                            .init(color: hoverOverlayFill, location: 0.15),
                            .init(color: hoverOverlayFill, location: 1.0),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .padding(.top, 7)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 6)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(UIText.t("复制句子"), action: onCopySentence)
            Button(UIText.t("复制原句"), action: onCopyOriginal)
            Divider()
            Button(UIText.t("删除…"), role: .destructive, action: onDelete)
        }
    }

    private var copyIconButton: some View {
        iconButton(
            copiedPlain ? "checkmark" : "doc.on.doc",
            tint: copiedPlain ? .green : .secondary,
            help: UIText.t("复制采纳句（按住 ⌥ 复制 <b> 高亮 HTML）")
        ) {
            if NSEvent.modifierFlags.contains(.option) {
                onCopyLapis()
            } else {
                onCopySentence()
            }
            copiedPlain = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                copiedPlain = false
            }
        }
    }

    private var deleteIconButton: some View {
        HoverIconButton(
            icon: "trash",
            tint: .secondary,
            hoverTint: .red,
            hoverFill: Color.red.opacity(0.10),
            hoverBorder: Color.red.opacity(0.22),
            help: UIText.t("删除…"),
            action: onDelete
        )
    }

    private func actionChip(
        _ label: String,
        icon: String,
        tint: Color,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3.5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                Capsule().fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
            )
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private func iconButton(
        _ icon: String,
        tint: Color,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        HoverIconButton(icon: icon, tint: tint, help: help, action: action)
    }
}

private struct HoverIconButton: View {
    let icon: String
    let tint: Color
    var hoverTint: Color? = nil
    var hoverFill: Color? = nil
    var hoverBorder: Color? = nil
    let help: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isHovered ? (hoverTint ?? tint) : tint)
                .frame(width: 24, height: 22)
                .background(
                    Capsule().fill(isHovered ? (hoverFill ?? Color(nsColor: .controlBackgroundColor)) : Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    Capsule().strokeBorder(isHovered ? (hoverBorder ?? Color.primary.opacity(0.18)) : Color.primary.opacity(0.1), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
#endif
