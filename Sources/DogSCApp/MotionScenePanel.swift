import AppKit
import AVKit
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

enum MotionSceneInspectorMode: Hashable {
    case create(MotionSceneKind, Double)
    case edit(UUID)
}

struct MotionScenePanel: View {
    @ObservedObject var store: EditorStore
    @ObservedObject var media: EditorMediaSession
    let playback: EditorPlaybackController
    let hostActions: EditorHostActions
    let package: URL
    let mode: MotionSceneInspectorMode
    let onInsert: (UUID) -> Void
    let onCancel: () -> Void

    @AppStorage("srec.plugins.openMotion") private var openMotionEnabled = true
    @AppStorage("srec.plugins.hyperFrames") private var renderingEnabled = true
    @State private var text = MotionSceneText(title: "", detail: "", brand: "")
    @State private var versions: [MotionSceneRevision] = []
    @State private var logo: URL?
    @State private var message = ""
    @State private var task: Task<Void,Never>?
    @State private var comparing = false
    @State private var inStudio = false

    private var clip: VideoClip? {
        guard case .edit(let id) = mode else { return nil }
        return store.project.timeline.videoClips.first { $0.id == id }
    }
    private var kind: MotionSceneKind? {
        if case .create(let kind, _) = mode { return kind }
        return clip.flatMap(MotionSceneEngine.kind)
    }
    private var changed: Bool { text != versions.first?.text || logo != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                if let kind {
                    Text(kind.title).font(.headline)
                    if case .create(_, let time) = mode {
                        Text(String(format: appLocalized("开始 %@ · %.1f 秒"),
                                    SOPCPackagingPanel.clock(MotionSceneEngine.insertionTime(kind: kind, requested: time, duration: media.outputDuration)),
                                    min(kind.duration, media.outputDuration)))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Divider()
                    field("标题", value: $text.title, id: "title")
                    field(kind == .chapter ? "章节说明" : "总结要点", value: $text.detail, id: "detail")
                    field("品牌署名", value: $text.brand, id: "brand")
                    Button(action: chooseLogo) {
                        Label(logo?.lastPathComponent ?? appLocalized("更换品牌标志…"), systemImage: "photo")
                            .lineLimit(1).truncationMode(.middle)
                    }.accessibilityIdentifier("motion.scene.logo")
                    HStack {
                        if case .create = mode { Button(appLocalized("取消"), action: onCancel) }
                        Spacer()
                        Button(appLocalized(clip == nil ? "插入片段" : "应用修改"), action: commit)
                            .buttonStyle(.borderedProminent)
                            .disabled(!renderingEnabled || !changed || text.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("motion.scene.apply")
                    }
                    if !renderingEnabled {
                        Text(appLocalized("启用 HyperFrames 后即可渲染修改。")).font(.caption).foregroundStyle(.secondary)
                    }
                    if let clip, !versions.isEmpty {
                        Divider()
                        if openMotionEnabled, renderingEnabled {
                            Button(appLocalized("深度编辑")) { studio(clip) }
                                .disabled(changed).accessibilityIdentifier("motion.scene.studio")
                        }
                        if versions.count > 1 {
                            Button(appLocalized("比较版本…")) { comparing = true }
                                .disabled(changed).accessibilityIdentifier("motion.scene.history")
                        }
                    }
                }
            }
            .disabled(task != nil).padding(14)
            if task != nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(appLocalized("正在处理片段…")).font(.caption)
                    Spacer()
                    Button(appLocalized("取消操作")) { task?.cancel() }.buttonStyle(.link)
                }.padding(.horizontal,14)
            }
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).padding(14) }
        }
        .accessibilityIdentifier("motion.scene.inspector")
        .onAppear { load() }
        .onChange(of: clip?.sourcePath) { _,_ in load() }
        .onDisappear { task?.cancel() }
        .onChange(of: renderingEnabled) { _, enabled in if !enabled { task?.cancel() } }
        .onChange(of: openMotionEnabled) { _, enabled in if !enabled && inStudio { task?.cancel() } }
        .sheet(isPresented: $comparing) {
            MotionSceneVersions(versions: versions, package: package, close: { comparing = false }) { selected in
                comparing = false
                if let clip {
                    run { try await apply(.restore(clip, selected)) }
                }
            }
        }
    }

    private func field(_ name: String, value: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(appLocalized(name)).font(.caption).foregroundStyle(.secondary)
            TextField(appLocalized(name), text: value, axis: .vertical).lineLimit(1...5)
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("motion.scene." + id)
        }
    }
    private func load() {
        logo = nil
        if let clip {
            versions = MotionSceneEngine.history(clip: clip, package: package)
            if let revision = versions.first { text = revision.text }
            else { message = appLocalized("无法读取此动效版本。") }
        } else if let kind { versions = []; text = kind.initial }
    }
    private func chooseLogo() {
        AppFilePanel.open(configure: { panel in
            panel.title = appLocalized("选择品牌标志")
            panel.allowedContentTypes = [.png,.jpeg,.heic,.tiff]
            panel.allowsMultipleSelection = false
        }) { urls in if let url = urls?.first { logo = url } }
    }
    private func checkSession() throws {
        try Task.checkCancellation()
        guard hostActions.projectPackageURL()?.standardizedFileURL == package.standardizedFileURL else { throw CancellationError() }
        if case .edit(let id) = mode, store.selection != .videoClip(id) { throw CancellationError() }
    }
    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        message = ""
        task = Task { @MainActor in
            defer { task = nil }
            do { try checkSession(); try await operation() }
            catch is CancellationError { message = appLocalized("操作已取消。") }
            catch { message = appErrorDescription(error) }
        }
    }
    @discardableResult
    private func apply(_ change: MotionSceneEngine.Change) async throws -> UUID {
        try await MotionSceneEngine.apply(change, text: text, logo: logo, store: store, package: package) {
            try checkSession()
            if case .restore = change { return }
            guard renderingEnabled else { throw CancellationError() }
            if case .studio = change, !openMotionEnabled { throw CancellationError() }
        }
    }
    private func commit() {
        if case let .create(kind, time) = mode {
            run {
                let start = MotionSceneEngine.insertionTime(kind: kind, requested: time, duration: media.outputDuration)
                let id = try await apply(.create(kind, time: time, duration: media.outputDuration))
                playback.seek(to: start, pausing: true)
                onInsert(id)
            }
        } else if let clip {
            run { try await apply(.text(clip)) }
        }
    }
    private func studio(_ clip: VideoClip) {
        let time = playback.outputTime
        let owner = NSApp.keyWindow
        playback.pause()
        run {
            inStudio = true
            defer { inStudio = false }
            let session = try await SOPCComparisonEngine.openInStudio(clip: clip, package: package)
            do {
                try checkSession()
                _ = try await SOPCStudioWindow.edit(session: session, owner: owner) { try await apply(.studio(clip, session)) }
            } catch {
                await SOPCComparisonEngine.closeStudio(session, package: package)
                throw error
            }
            await SOPCComparisonEngine.closeStudio(session, package: package)
            try checkSession()
            playback.seek(to: time, pausing: true)
        }
    }
}

private struct MotionSceneVersions: View {
    let versions: [MotionSceneRevision]
    let package: URL
    let close: () -> Void
    let restore: (MotionSceneRevision) -> Void
    @State private var index = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(appLocalized("比较版本")).font(.headline)
            if let current = versions.first, versions.indices.contains(index) {
                HStack(alignment: .top, spacing: 14) {
                    preview(current, title: appLocalized("当前版本"))
                    preview(versions[index], title: appLocalized("历史版本"))
                }
                HStack {
                    Picker(appLocalized("历史版本"), selection: $index) {
                        ForEach(Array(versions.indices.dropFirst()), id: \.self) { i in
                            Text(versionTitle(versions[i])).tag(i)
                        }
                    }.fixedSize()
                    Spacer()
                    Button(appLocalized("关闭"), action: close)
                    Button(appLocalized("恢复此版本")) { restore(versions[index]) }.buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("motion.scene.restore")
                }
            }
        }.padding(20).frame(width: 780)
    }
    private func versionTitle(_ version: MotionSceneRevision) -> String {
        String(format: appLocalized("版本 %d"), version.number)
    }
    private func preview(_ version: MotionSceneRevision, title: String) -> some View {
        let file = package.appendingPathComponent(MotionSceneEngine.path(kind: version.kind, id: version.id))
        return VStack(alignment: .leading, spacing: 6) {
            Text(title + " · " + versionTitle(version)).font(.caption.bold())
            MotionSceneMovie(url: file).id(version.id).aspectRatio(16/9, contentMode: .fit)
            Text(version.text.title).font(.callout).lineLimit(2)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MotionSceneMovie: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        let player = AVPlayer(url: url)
        player.isMuted = true
        view.player = player
        view.controlsStyle = .inline
        player.seek(to: CMTime(seconds: 0.85, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        return view
    }
    func updateNSView(_ nsView: AVPlayerView, context: Context) {}
    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) { nsView.player?.pause(); nsView.player = nil }
}
