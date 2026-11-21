import AppKit
import RecorderCore
import SwiftUI
import WebKit

struct TutorialRecipePreview: Equatable {
    let items: [TutorialRecipeItem]
    let focused: UUID?
}

struct TutorialRecipePanel: View {
    @ObservedObject var store: EditorStore
    @ObservedObject var media: EditorMediaSession
    let playback: EditorPlaybackController
    let package: URL
    let enteringTime: Double
    @Binding var preview: TutorialRecipePreview?
    let currentPackage: () -> URL?
    let onFinish: (Bool) -> Void

    @AppStorage("srec.captions.language") private var language = Locale.preferredLanguages.first ?? "zh-CN"
    @AppStorage("srec.plugins.hyperFrames") private var motionEnabled = true
    @State private var recipe = TutorialRecipe.walkthrough
    @State private var prompt = ""
    @State private var items: [TutorialRecipeItem] = []
    @State private var focus: UUID?
    @State private var times: [UUID: String] = [:]
    @State private var draftRevision: UInt64?
    @State private var draftGeneration: UInt64?
    @State private var evidenceCache: (key: SOPCCardCanvas.EvidenceKey, whisper: Bool, cues: [SOPCCardNarration])?
    @State private var work: Task<Void, Never>?
    @State private var jobID = UUID()
    @State private var progress = ""
    @State private var message = ""

    private var chosen: [TutorialRecipeItem] { items.filter(\.isSelected) }
    private var activeIndex: Int? { items.firstIndex { $0.id == focus } }
    private var validation: String? {
        guard !chosen.isEmpty else { return nil }
        if draftGeneration != media.prepared?.generation || draftRevision != store.revision {
            return appLocalized("时间线已更改，请重新生成安排。")
        }
        if chosen.contains(where: { times[$0.id].map { seconds($0) == nil } ?? false }) {
            return appLocalized("请输入有效的起始秒数。")
        }
        if !motionEnabled && chosen.contains(where: { $0.kind != .step }) {
            return appLocalized("请启用动态包装，或仅勾选步骤标签。")
        }
        do {
            try TutorialRecipePlanner.validate(chosen, duration: media.outputDuration,
                                                occupied: TutorialRecipePlanner.occupied(in: store.project.timeline))
            return nil
        } catch { return appErrorDescription(error) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(appLocalized("教程配方")).font(.headline)
                        .accessibilityIdentifier("tutorial.recipe.panel")
                    if items.isEmpty {
                        setup
                    } else {
                        reviewList
                        if let index = activeIndex { edit(index) }
                    }
                    if !motionEnabled {
                        Toggle(appLocalized("启用动态包装"), isOn: $motionEnabled).toggleStyle(.switch)
                            .disabled(work != nil)
                    }
                }.padding(14)
            }
            Divider()
            footer.padding(12)
        }
        .onChange(of: TutorialRecipePreview(items: items, focused: focus)) { _, next in
            preview = next.items.isEmpty ? nil : next
        }
        .onChange(of: store.revision) { _, revision in
            if work == nil, let draftRevision, draftRevision != revision {
                resetDraft()
                message = appLocalized("时间线已更改，请重新生成安排。")
            }
        }
        .onDisappear {
            invalidateJob()
            preview = nil
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(appLocalized("选择教程配方"), selection: $recipe) {
                ForEach(TutorialRecipe.allCases) { option in Text(option.title).tag(option) }
            }.pickerStyle(.menu).accessibilityIdentifier("tutorial.recipe.preset")
            Text(appLocalized("整体要求")).font(.caption).foregroundStyle(.secondary)
            TextField(appLocalized("例如：突出操作步骤，片尾回顾交付要点"), text: $prompt, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...5).accessibilityIdentifier("tutorial.recipe.prompt")
        }.disabled(work != nil)
    }

    private var reviewList: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(recipe.title).font(.subheadline.weight(.semibold))
                Spacer()
                Button(appLocalized("调整要求")) { resetDraft() }.buttonStyle(.link)
                    .accessibilityIdentifier("tutorial.recipe.back")
            }
            if !prompt.isEmpty { Text(verbatim: prompt).font(.caption).foregroundStyle(.secondary) }
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                HStack(spacing: 6) {
                    Toggle(item.title, isOn: $items[index].isSelected)
                        .labelsHidden().toggleStyle(.checkbox)
                        .accessibilityIdentifier("tutorial.recipe.pick." + String(index))
                    Button {
                        focus = item.id
                        show(item)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(item.kind.title)
                                Spacer()
                                Text(verbatim: SOPCPackagingPanel.clock(item.start)).monospacedDigit()
                            }.font(.caption).foregroundStyle(.secondary)
                            Text(verbatim: item.title).font(.callout).lineLimit(2)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.kind.title + " · " + item.title)
                    .accessibilityIdentifier("tutorial.recipe.review." + String(index))
                }
                .padding(.horizontal, 6).padding(.vertical, 5)
                .background(focus == item.id ? Color.secondary.opacity(0.14) : .clear,
                            in: RoundedRectangle(cornerRadius: EditorInterfaceRadius.control))
            }
        }.disabled(work != nil)
    }

    private func edit(_ index: Int) -> some View {
        let item = items[index]
        let time = Binding<String>(get: {
            times[item.id] ?? item.start.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
        }, set: { input in
            times[item.id] = input
            if let value = seconds(input) { items[index].start = value }
        })
        return VStack(alignment: .leading, spacing: 7) {
            Divider()
            Text(appLocalized("对应讲解")).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: item.evidence).font(.callout).textSelection(.enabled)
                .accessibilityIdentifier("tutorial.recipe.evidence")
            Text(appLocalized("标题")).font(.caption).foregroundStyle(.secondary)
            TextField(appLocalized("标题"), text: $items[index].title, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...4).accessibilityIdentifier("tutorial.recipe.title")
            if item.kind != .step {
                Text(appLocalized(item.kind == .chapter ? "章节说明" : "总结要点")).font(.caption).foregroundStyle(.secondary)
                TextField(appLocalized(item.kind == .chapter ? "章节说明" : "总结要点"), text: $items[index].detail, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...5).accessibilityIdentifier("tutorial.recipe.detail")
            }
            HStack {
                Text(appLocalized("起始秒数")).font(.caption).foregroundStyle(.secondary)
                TextField(appLocalized("起始秒数"), text: time)
                    .textFieldStyle(.roundedBorder).frame(width: 66).accessibilityIdentifier("tutorial.recipe.time")
                    .onSubmit { if let target = seconds(time.wrappedValue) { playback.seek(to: target, pausing: true) } }
                Spacer()
                Button(appLocalized("移到播放头")) {
                    items[index].start = playback.outputTime
                    times[item.id] = nil
                }.buttonStyle(.link).accessibilityIdentifier("tutorial.recipe.move")
            }
        }.disabled(work != nil)
    }

    private func show(_ item: TutorialRecipeItem) {
        // Start on a legible frame; the normal transport still previews the entrance.
        playback.seek(to: min(media.outputDuration, item.start + min(0.85, item.duration / 2)), pausing: true)
    }

    private func seconds(_ text: String) -> Double? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(raw), value.isFinite, value >= 0, value < media.outputDuration else { return nil }
        return value
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 7) {
            if work != nil {
                HStack { ProgressView().controlSize(.small); Text(verbatim: progress).font(.caption) }
            } else if let info = validation ?? (message.isEmpty ? nil : message) {
                Text(verbatim: info).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .accessibilityIdentifier("tutorial.recipe.status")
            }
            HStack {
                Button(appLocalized("取消")) { finish(applied: false) }.accessibilityIdentifier("tutorial.recipe.cancel")
                Spacer()
                if items.isEmpty {
                    Button(appLocalized("生成安排"), action: analyze)
                        .disabled(work != nil || media.prepared == nil)
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("tutorial.recipe.analyze")
                } else {
                    Button(String(format: appLocalized("应用所选（%d）"), chosen.count), action: apply)
                        .disabled(work != nil || chosen.isEmpty || validation != nil)
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("tutorial.recipe.apply")
                }
            }
        }
    }

    private func invalidateJob() {
        jobID = UUID()
        work?.cancel()
        work = nil
    }

    private func resetDraft() {
        invalidateJob()
        items = []
        focus = nil
        draftRevision = nil
        draftGeneration = nil
        times = [:]
        preview = nil
        message = ""
    }

    private func finish(applied: Bool) {
        invalidateJob()
        preview = nil
        if !applied { playback.seek(to: enteringTime, pausing: true) }
        onFinish(applied)
    }

    private func analyze() {
        guard work == nil, let prepared = media.prepared else { return }
        let revision = store.revision
        let project = store.project
        let id = UUID()
        jobID = id
        message = ""
        progress = appLocalized("正在读取教程讲解…")
        work = Task { @MainActor in
            defer { if jobID == id { work = nil } }
            do {
                let key = SOPCCardCanvas.EvidenceKey(media: prepared, project: project, language: language)
                let whisper = UserDefaults.standard.bool(forKey: "srec.plugins.whisper")
                let narration: [SOPCCardNarration]
                if let cached = evidenceCache, cached.key == key, cached.whisper == whisper {
                    narration = cached.cues
                } else {
                    narration = try await TutorialRecipeNarration.collect(project: project, media: prepared, language: language) { update in
                        if jobID == id { progress = update }
                    }
                    try Task.checkCancellation()
                    evidenceCache = (key, whisper, narration)
                }
                try Task.checkCancellation()
                guard jobID == id, currentPackage()?.standardizedFileURL == package.standardizedFileURL else { return }
                guard store.revision == revision, media.prepared?.generation == prepared.generation else {
                    throw SOPCComparisonError(appLocalized("时间线已更改，请重新生成安排。"))
                }
                let style = recipe
                let brief = prompt
                let duration = prepared.outputDuration
                let occupied = TutorialRecipePlanner.occupied(in: project.timeline)
                var planned = try await withThrowingTaskGroup(of: [TutorialRecipeItem].self) { group in
                    group.addTask(priority: .userInitiated) {
                        try Task.checkCancellation()
                        return try TutorialRecipePlanner.plan(recipe: style, prompt: brief, narration: narration,
                                                              duration: duration, occupied: occupied)
                    }
                    return try await group.next() ?? []
                }
                try Task.checkCancellation()
                guard jobID == id, currentPackage()?.standardizedFileURL == package.standardizedFileURL else { return }
                guard store.revision == revision, media.prepared?.generation == prepared.generation else {
                    throw SOPCComparisonError(appLocalized("时间线已更改，请重新生成安排。"))
                }
                if !motionEnabled {
                    for index in planned.indices where planned[index].kind != .step { planned[index].isSelected = false }
                }
                guard !planned.isEmpty else {
                    message = appLocalized("这段讲解没有合适的空位。可以调整要求后重试。")
                    return
                }
                draftRevision = revision
                draftGeneration = prepared.generation
                items = planned
                if let first = planned.first(where: \.isSelected) ?? planned.first {
                    focus = first.id
                    show(first)
                }
            } catch is CancellationError {
            } catch {
                if jobID == id { message = appErrorDescription(error) }
            }
        }
    }

    private func apply() {
        guard work == nil, let revision = draftRevision, validation == nil, !chosen.isEmpty else { return }
        let selected = chosen
        let id = UUID()
        jobID = id
        message = ""
        playback.pause()
        progress = appLocalized("正在应用教程配方…")
        work = Task { @MainActor in
            defer { if jobID == id { work = nil } }
            do {
                try await TutorialRecipeApplication.apply(selected, in: store, package: package,
                    expectedRevision: revision, duration: media.outputDuration, progress: { done, total in
                        if jobID == id { progress = String(format: appLocalized("正在准备片段 %d/%d…"), done, total) }
                    }, validate: {
                        try Task.checkCancellation()
                        guard draftGeneration == media.prepared?.generation else {
                            throw SOPCComparisonError(appLocalized("时间线已更改，请重新生成安排。"))
                        }
                        guard currentPackage()?.standardizedFileURL == package.standardizedFileURL, jobID == id,
                              motionEnabled || selected.allSatisfy({ $0.kind == .step }) else { throw CancellationError() }
                    })
                if jobID == id { finish(applied: true) }
            } catch is CancellationError {
            } catch {
                if jobID == id { message = appErrorDescription(error) }
            }
        }
    }
}

struct TutorialRecipeCanvas: View {
    let preview: TutorialRecipePreview
    @ObservedObject var playback: EditorPlaybackController

    var body: some View {
        if playback.isPlaying {
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                frame(at: playback.outputTime, playing: true)
            }
        } else {
            TutorialRecipeRestingFrame(clock: playback.restingClock) { time in frame(at: time, playing: false) }
        }
    }

    @ViewBuilder private func frame(at time: Double, playing: Bool) -> some View {
        let item = preview.items.first { item in
            (item.isSelected || (!playing && item.id == preview.focused))
                && time >= item.start - 0.005 && time < item.start + item.duration
        }
        if let item {
            let earlierSteps = preview.items.filter { $0.isSelected && $0.kind == .step && $0.start < item.start }.count
            GeometryReader { canvas in
                // Export lays scene movies out by canvas width; native steps
                // use the full canvas, including portrait and ultrawide projects.
                let width = canvas.size.width
                let height = item.kind == .step ? canvas.size.height : width * 9 / 16
                TutorialRecipeTemplateFrame(item: item, number: earlierSteps + 1, elapsed: max(0, time - item.start))
                    .frame(width: width, height: height)
                    .position(x: width / 2, y: canvas.size.height / 2)
                    .accessibilityIdentifier("tutorial.recipe.preview")
            }.clipped()
        }
    }
}

private struct TutorialRecipeRestingFrame<Content: View>: View {
    @ObservedObject var clock: EditorPlaybackRestingClock
    @ViewBuilder let content: (Double) -> Content
    var body: some View { content(clock.time) }
}

private struct TutorialRecipeTemplateFrame: View {
    let item: TutorialRecipeItem
    let number: Int
    let elapsed: Double
    @State private var html: String?
    @State private var error = ""

    var body: some View {
        ZStack {
            if let html { TutorialRecipeWebFrame(html: html, elapsed: elapsed) }
            if !error.isEmpty { Text(verbatim: error).padding(8).background(.regularMaterial) }
        }
        .task(id: item) { load() }
        .onChange(of: number) { _, _ in load() }
    }

    private func load() {
        do {
            html = try TutorialRecipeApplication.previewHTML(item, stepNumber: number)
            error = ""
        } catch {
            html = nil
            self.error = appErrorDescription(error)
        }
    }
}

private struct TutorialRecipeWebFrame: NSViewRepresentable {
    let html: String
    let elapsed: Double

    final class Coordinator: NSObject, WKNavigationDelegate {
        var html: String?
        var elapsed = 0.0
        var ready = false
        var pending: WKNavigation?

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard pending === navigation else { return }
            ready = true
            display(on: webView)
        }

        func display(on web: WKWebView) {
            guard ready else { return }
            // Both the scene's GSAP timeline and the step label's CSS animation
            // follow the editor clock, including when the user pauses or scrubs.
            web.callAsyncJavaScript("""
                window.__timelines?.main?.pause(t);
                for (const a of document.getAnimations()) {
                    a.pause();
                    a.currentTime = t * 1000;
                }
                """, arguments: ["t": elapsed], in: nil, in: .page) { _ in }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.setValue(false, forKey: "drawsBackground")
        web.navigationDelegate = context.coordinator
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        let state = context.coordinator
        if state.html != html {
            state.html = html
            state.ready = false
            state.elapsed = elapsed
            state.pending = web.loadHTMLString(html, baseURL: nil)
        } else if abs(state.elapsed - elapsed) > 0.0005 {
            state.elapsed = elapsed
            state.display(on: web)
        }
    }
}
