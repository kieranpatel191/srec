import AppKit
import SwiftUI

private struct ManagedProject: Identifiable, Hashable, Sendable {
    let url: URL
    let fileNumber: UInt64
    let volume: UInt64
    let hasDraft: Bool
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }

    init?(_ url: URL) {
        guard ProjectStore.isProjectPackage(url),
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeDirectory,
              let file = attributes[.systemFileNumber] as? NSNumber,
              let device = attributes[.systemNumber] as? NSNumber else { return nil }
        self.url = url
        hasDraft = TutorialRecipeWorkspace.hasDraft(in: url) || AutoOrganizeDraftStore.hasDraft(in: url)
        fileNumber = file.uint64Value
        volume = device.uint64Value
    }

    var stillAtListedPath: Bool {
        guard let current = ManagedProject(url) else { return false }
        return fileNumber == current.fileNumber && volume == current.volume
    }
}

@MainActor
final class ProjectManagerWindow {
    static let shared = ProjectManagerWindow()
    private(set) var window: NSWindow?
    fileprivate var trashTargets = Set<URL>()

    func isMovingToTrash(_ url: URL) -> Bool {
        trashTargets.contains(url.standardizedFileURL.resolvingSymlinksInPath())
    }

    func show(_ model: AppModel) {
        if let window, window.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        guard trashTargets.isEmpty else { return }
        let host = NSHostingController(rootView: ProjectManagerView(model: model))
        let panel = window ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 425),
                                      styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                      backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        appLocalizeWindowTitle(panel, "项目管理")
        panel.contentViewController = host
        panel.minSize = NSSize(width: 510, height: 300)
        if window == nil { panel.center() }
        window = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }
}

private struct ProjectManagerView: View {
    @ObservedObject var model: AppModel
    @State private var recent = false
    @State private var items: [ManagedProject] = []
    @State private var folder = ProjectStore.savedProjectsFolder
    @State private var generation = 0
    @State private var loading = true
    @State private var selecting = false
    @State private var selected = Set<ManagedProject>()
    @State private var query = ""
    @State private var draftsOnly = false
    private var visibleItems: [ManagedProject] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { (!draftsOnly || $0.hasDraft) && (term.isEmpty || $0.name.localizedStandardContains(term)) }
    }
    @State private var busy = false
    @State private var notice: String?
    private var manager: ProjectManagerWindow { .shared }

    var body: some View {
        VStack(spacing: 0) {
            Picker(appLocalized("项目管理"), selection: $recent) {
                Text(appLocalized("全部项目")).tag(false)
                Text(appLocalized("最近打开")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.vertical, 16)
            HStack {
                TextField(appLocalized("搜索项目名称"), text: $query)
                    .textFieldStyle(.roundedBorder).accessibilityIdentifier("projects.search")
                Toggle(appLocalized("有教程草稿"), isOn: $draftsOnly).toggleStyle(.checkbox)
                    .accessibilityIdentifier("projects.drafts")
            }.padding(.horizontal, 16).padding(.bottom, 12)
            Divider()
            if let notice {
                ViewThatFits(in: .vertical) {
                    Text(notice)
                    ScrollView { Text(notice) }
                }.font(.callout).foregroundStyle(.secondary).frame(maxHeight: 76).padding(.horizontal, 12)
            }
            if loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleItems.isEmpty {
                Text(appLocalized(!items.isEmpty ? "没有找到匹配的项目" : recent ? "还没有最近打开的项目" : "保存目录中还没有项目"))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visibleItems) { item in
                            HStack(spacing: 12) {
                                if selecting {
                                    Toggle(isOn: Binding(get: { selected.contains(item) }, set: { checked in
                                        if checked { selected.insert(item) } else { selected.remove(item) }
                                    })) {
                                        projectLabel(item).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                    }
                                    .toggleStyle(.checkbox)
                                    .accessibilityIdentifier("projects.select." + item.url.path)
                                } else {
                                    Image(systemName: "film.stack").foregroundStyle(.secondary)
                                    projectLabel(item)
                                    Spacer(minLength: 4)
                                    rowActions(item)
                                }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            Divider().padding(.leading, 44)
                        }
                    }
                }
            }
            Divider()
            HStack {
                if selecting {
                    Text(String(format: appLocalized("已选 %ld 项"), selected.count))
                        .font(.callout).monospacedDigit()
                    Button(appLocalized(selected.count == visibleItems.count ? "取消全选" : "全选")) {
                        selected = selected.count == visibleItems.count ? [] : Set(visibleItems)
                    }.disabled(visibleItems.isEmpty || loading)
                    Spacer()
                    Button(appLocalized("取消")) { endSelection() }
                    Button(appLocalized(recent ? "移除记录…" : "移到废纸篓…")) {
                        confirm(visibleItems.filter(selected.contains), historyOnly: recent)
                    }.disabled(selected.isEmpty || loading).accessibilityIdentifier("projects.batch.apply")
                } else {
                    if !recent {
                        Text((folder.path as NSString).abbreviatingWithTildeInPath)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button(appLocalized("多选")) { selecting = true }
                        .disabled(visibleItems.isEmpty || loading).accessibilityIdentifier("projects.batch.select")
                    Button(appLocalized("打开工程或视频…")) {
                        manager.window?.close()
                        model.openProjectPicker()
                    }
                }
            }.padding(12)
        }
        .frame(minWidth: 490, minHeight: 270)
        .disabled(busy)
        .onChange(of: query) { _, _ in endSelection() }
        .onChange(of: draftsOnly) { _, _ in endSelection() }
        .onReceive(NotificationCenter.default.publisher(for: .tutorialRecipeDraftDidChange)) { _ in
            if !busy { refresh() }
        }
        .onChange(of: recent) { _, _ in endSelection(); refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
            if let win = event.object as? NSWindow, win === manager.window, !busy { refresh() }
        }
        .onChange(of: model.phase) { _, phase in
            if phase != .setup { manager.window?.close() }
        }
        .task(id: generation) {
            let showRecent = recent
            let directory = ProjectStore.savedProjectsFolder
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    let urls = showRecent
                        ? ProjectStore.recentProjectURLs(limit: 20)
                        : ProjectStore.savedPackageURLsIncludingLocalRecovery()
                    return urls.compactMap(ManagedProject.init)
                }
            }.value
            guard !Task.isCancelled else { return }
            folder = directory
            switch result {
            case let .success(entries): items = entries
            case let .failure(error): items = []; notice = appErrorDescription(error)
            }
            selected.formIntersection(visibleItems)
            if items.isEmpty { endSelection() }
            loading = false
        }
    }

    private func endSelection() {
        selecting = false
        selected.removeAll()
    }

    private func projectLabel(_ item: ManagedProject) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(item.name).fontWeight(.medium).lineLimit(1)
                if item.hasDraft { Image(systemName: "doc.text").foregroundStyle(.secondary)
                    .help(appLocalized("有教程草稿")).accessibilityLabel(appLocalized("有教程草稿")) }
            }
            Text((item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
    }

    @ViewBuilder private func rowActions(_ item: ManagedProject) -> some View {
        Button(appLocalized("打开")) { open(item) }
            .accessibilityIdentifier("projects.open." + item.name)
        action("在 Finder 中显示", "magnifyingglass", "reveal", item) {
            guard verify(item) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        }
        if recent {
            action("从最近移除", "minus.circle", "forget", item) {
                ProjectStore.forgetRecentProject(item.url)
                model.refreshRecentProjects()
                refresh()
            }
        }
        action("移到废纸篓", "trash", "trash", item) { confirm([item], historyOnly: false) }
    }

    private func action(_ label: String, _ symbol: String, _ id: String, _ item: ManagedProject,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol).frame(width: 20, height: 22)
        }
        .buttonStyle(.borderless)
        .help(appLocalized(label)).accessibilityLabel(appLocalized(label))
        .accessibilityIdentifier("projects." + id + "." + item.name)
    }

    private func refresh() {
        notice = nil
        loading = true
        generation += 1
    }

    private func verify(_ item: ManagedProject) -> Bool {
        guard item.stillAtListedPath else {
            refresh()
            notice = appLocalized("这个项目的位置已更改，列表已刷新。")
            return false
        }
        return true
    }

    private func open(_ item: ManagedProject) {
        guard verify(item) else { return }
        manager.window?.close()
        model.requestOpenProject(at: item.url)
    }

    private func confirm(_ targets: [ManagedProject], historyOnly: Bool) {
        guard !busy, !targets.isEmpty, manager.trashTargets.isEmpty else { return }
        let title = String(format: appLocalized(historyOnly ? "移除 %ld 条最近记录？" : "将 %ld 个项目移到废纸篓？"), targets.count)
        let names = targets.map { ($0.url.path as NSString).abbreviatingWithTildeInPath }
        let message = ([appLocalized(historyOnly ? "工程文件会保留在原位置。" : "可在 Finder 的废纸篓中找回这些工程。")] + names).joined(separator: "\n")
        busy = true
        Task { @MainActor in
            defer { busy = false }
            let response = await AppDialogPresenter.response(to: AppDialog(
                title: title, message: message, symbol: historyOnly ? "minus.circle" : "trash",
                actions: [.init(id: "cancel", title: "取消", role: .cancel),
                          .init(id: historyOnly ? "forget" : "trash", title: historyOnly ? "移除记录" : "移到废纸篓", role: .destructive)]
            ), relativeTo: manager.window)
            guard response.actionID == (historyOnly ? "forget" : "trash") else { return }
            if historyOnly {
                ProjectStore.forgetRecentProjects(targets.map(\.url))
                endSelection()
                model.refreshRecentProjects()
                refresh()
            } else {
                await moveToTrash(targets)
            }
        }
    }

    private func canTrash(_ path: URL) -> Bool {
        let editor = WindowCoordinator.activeEditorModel
        guard model.phase == .setup, model.projectOpenTask == nil,
              !WindowCoordinator.hasRecordingProjectEditor || editor != nil,
              editor?.projectOpenTask == nil else { return false }
        return ![model.currentSession, editor?.currentSession].compactMap { $0 }.contains {
            $0.packageURL.standardizedFileURL.resolvingSymlinksInPath() == path
        }
    }

    private func moveToTrash(_ targets: [ManagedProject]) async {
        manager.trashTargets = Set(targets.map { $0.url.standardizedFileURL.resolvingSymlinksInPath() })
        defer { manager.trashTargets.removeAll() }
        var moved: [URL] = []
        var failures: [String] = []
        for item in targets {
            let reason: String
            if !item.stillAtListedPath {
                reason = appLocalized("项目位置或文件已更改")
            } else if !canTrash(item.url.standardizedFileURL.resolvingSymlinksInPath()) {
                reason = appLocalized("项目正在使用中，请先关闭项目或等当前操作完成。")
            } else {
                do {
                    try await ProjectPackageDisposal.moveToTrash(item.url)
                    moved.append(item.url)
                    selected.remove(item)
                    continue
                } catch { reason = appErrorDescription(error) }
            }
            failures.append("\(item.name) · \(reason)")
        }
        ProjectStore.forgetRecentProjects(moved)
        model.refreshRecentProjects()
        refresh()
        if failures.isEmpty {
            endSelection()
        } else {
            let summary = String(format: appLocalized("已移到废纸篓 %ld 项，未处理 %ld 项。"), moved.count, failures.count)
            notice = ([summary] + failures).joined(separator: "\n")
        }
    }
}
