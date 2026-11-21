import AppKit
import SwiftUI

private struct ManagedProject: Identifiable, Sendable {
    let url: URL
    let fileNumber: UInt64
    let volume: UInt64
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }

    init?(_ url: URL) {
        guard ProjectStore.isProjectPackage(url),
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeDirectory,
              let file = attributes[.systemFileNumber] as? NSNumber,
              let device = attributes[.systemNumber] as? NSNumber else { return nil }
        self.url = url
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
    fileprivate var trashTarget: URL?

    func isMovingToTrash(_ url: URL) -> Bool {
        guard let trashTarget else { return false }
        return url.standardizedFileURL.resolvingSymlinksInPath() == trashTarget
    }

    func show(_ model: AppModel) {
        if let window, window.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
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
            Divider()
            if let notice {
                Text(notice).font(.callout).foregroundStyle(.secondary).padding(8)
            }
            if loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                Text(appLocalized(recent ? "还没有最近打开的项目" : "保存目录中还没有项目"))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            HStack(spacing: 12) {
                                Image(systemName: "film.stack").foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name).fontWeight(.medium).lineLimit(1)
                                    Text((item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer(minLength: 4)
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
                                action("移到废纸篓", "trash", "trash", item) { trash(item) }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            Divider().padding(.leading, 44)
                        }
                    }
                }
            }
            Divider()
            HStack {
                if !recent {
                    Text((folder.path as NSString).abbreviatingWithTildeInPath)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button(appLocalized("打开其他项目…")) {
                    manager.window?.close()
                    model.openProjectPicker()
                }
            }.padding(12)
        }
        .frame(minWidth: 490, minHeight: 270)
        .disabled(busy)
        .onChange(of: recent) { _, _ in refresh() }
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
                    let urls = try showRecent ? ProjectStore.recentProjectURLs(limit: 20) : ProjectStore.savedPackageURLs(in: directory)
                    return urls.compactMap(ManagedProject.init)
                }
            }.value
            guard !Task.isCancelled else { return }
            folder = directory
            switch result {
            case let .success(entries): items = entries
            case let .failure(error): items = []; notice = appErrorDescription(error)
            }
            loading = false
        }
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

    private func trash(_ item: ManagedProject) {
        guard !busy, verify(item) else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            let response = await AppDialogPresenter.response(to: AppDialog(
                title: "将项目移到废纸篓？",
                message: item.url.path,
                symbol: "trash", itemTitle: item.name,
                actions: [.init(id: "cancel", title: "取消", role: .cancel),
                          .init(id: "trash", title: "移到废纸篓", role: .destructive)]
            ), relativeTo: manager.window)
            guard response.actionID == "trash", verify(item) else { return }
            let path = item.url.standardizedFileURL.resolvingSymlinksInPath()
            let editor = WindowCoordinator.activeEditorModel
            guard model.phase == .setup, model.projectOpenTask == nil,
                  !WindowCoordinator.hasRecordingProjectEditor || editor != nil,
                  editor?.projectOpenTask == nil,
                  ![model.currentSession, editor?.currentSession].compactMap({ $0 }).contains(where: {
                      $0.packageURL.standardizedFileURL.resolvingSymlinksInPath() == path
                  }) else {
                notice = appLocalized("项目正在使用中，请先关闭项目或等当前操作完成。")
                return
            }
            manager.trashTarget = path
            defer { manager.trashTarget = nil }
            do {
                try await ProjectPackageDisposal.moveToTrash(item.url)
                ProjectStore.forgetRecentProject(item.url)
                model.refreshRecentProjects()
                refresh()
            } catch {
                notice = appErrorDescription(error)
            }
        }
    }
}
