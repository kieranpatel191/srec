import AppKit
import RecorderCore
import SwiftUI

/// The inspector is scoped to one insertion point or one selected timeline
/// object. The programme playhead stays free for choosing the two frames.
struct SOPCPackagingPanel: View {
    @ObservedObject var store: EditorStore
    @ObservedObject var media: EditorMediaSession
    let playback: EditorPlaybackController
    let hostActions: EditorHostActions
    let package: URL
    @ObservedObject var canvas: SOPCCardCanvas
    let mode: SOPCCardInspectorMode
    let onInsert: (UUID) -> Void
    let onCancel: () -> Void

    @State private var owner = UUID()
    @State private var appears = false
    @State private var recipes: [SOPCComparisonRecipe] = []
    @State private var recipeID: UUID?
    @State private var design = SOPCComparisonRecipe.standard
    @State private var previous: SOPCComparisonRecipe?
    @State private var left: SOPCCardFrameSource = .playhead(0)
    @State private var right: SOPCCardFrameSource = .playhead(0)
    @State private var message = ""
    @State private var savingRecipe = false
    @State private var recipeName = ""
    @State private var recipePrompt = ""
    @FocusState private var titleField: Side?

    private enum Side: Hashable { case left, right }

    private var clip: VideoClip? {
        guard case let .edit(id) = mode else { return nil }
        return store.project.timeline.videoClips.first(where: { $0.id == id })
    }

    private var anchor: Double {
        if case let .create(anchor) = mode { return anchor }
        return clip?.timing.startTime ?? 0
    }

    private var creating: Bool {
        if case .create = mode { return true }
        return false
    }

    private var changed: Bool {
        if creating { return true }
        guard let previous else { return false }
        if case .playhead = left { return true }
        if case .playhead = right { return true }
        return design.leftTitle != previous.leftTitle || design.rightTitle != previous.rightTitle
    }

    private var canApply: Bool {
        guard changed, media.outputDuration > 0,
              !design.leftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !design.rightTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return !creating || (anchor >= 0 && anchor <= media.outputDuration - 0.25)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(appLocalized(creating ? "插入对照卡" : "对照卡")).font(.headline)
                    Text(verbatim: String(format: appLocalized("讲解位置 %@ · 时长 %@ 秒"),
                                         Self.clock(anchor), Self.seconds(clip?.timing.duration ?? min(4, max(0, media.outputDuration - anchor)))))
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("packaging.position")
                }
                Divider()
                if creating || previous != nil {
                    if creating, !recipes.isEmpty { recipePicker }
                    frameRow(.left)
                    frameRow(.right)
                    if canApply || changed || creating {
                        HStack {
                            if creating { Button(appLocalized("取消"), action: onCancel) }
                            Spacer()
                            Button(appLocalized(creating ? "插入对照卡" : "应用修改"), action: commit)
                                .buttonStyle(.borderedProminent).disabled(!canApply)
                                .accessibilityIdentifier("packaging.apply")
                        }
                    }
                    if let clip {
                        Divider()
                        if savingRecipe { recipeFields(clip) } else {
                            ViewThatFits(in: .horizontal) {
                                HStack { advancedButton(clip); saveRecipeButton }
                                VStack(alignment: .leading) { advancedButton(clip); saveRecipeButton }
                            }
                        }
                        Toggle(appLocalized("在成片中显示这张卡"), isOn: visibility(clip))
                            .toggleStyle(.checkbox).controlSize(.small).font(.caption)
                            .accessibilityIdentifier("packaging.card.enabled")
                    }
                }
            }
            .disabled(canvas.progress != nil)
            .padding([.top, .horizontal], 14)
            VStack(alignment: .leading, spacing: 8) {
                if let progress = canvas.progress {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(appLocalized(progress)).font(.callout)
                        Spacer()
                        Button(appLocalized("取消操作")) { canvas.cancel() }
                            .controlSize(.small).accessibilityIdentifier("packaging.operation.cancel")
                    }
                }
                if !message.isEmpty {
                    Text(message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        .accessibilityIdentifier("packaging.status")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("packaging.inspector")
        .onAppear {
            appears = true
            loadCard()
            if creating { loadRecipes() }
        }
        .onChange(of: clip?.sourcePath) { _, _ in loadCard() }
        .onChange(of: design.leftTitle) { _, _ in refreshPreview() }
        .onChange(of: design.rightTitle) { _, _ in refreshPreview() }
        .onDisappear {
            appears = false
            canvas.clear(owner)
        }
    }

    private var recipePicker: some View {
        Picker(appLocalized("样式"), selection: Binding(get: { recipeID }, set: { id in
            recipeID = id
            design = recipes.first(where: { $0.id == id }) ?? .standard
            refreshPreview()
        })) {
            Text(appLocalized("SOPC 教程对照卡")).tag(UUID?.none)
            Section(appLocalized("我的配方")) {
                ForEach(recipes) { recipe in Text(recipe.name).tag(Optional(recipe.id)) }
            }
        }.accessibilityIdentifier("packaging.recipes")
    }

    private func frameRow(_ side: Side) -> some View {
        let isLeft = side == .left
        let key = isLeft ? "left" : "right"
        let source = isLeft ? left : right
        return HStack(alignment: .center, spacing: 9) {
            SOPCCardFrame(media: media, source: source).frame(width: 64, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(appLocalized(isLeft ? "左图" : "右图")).font(.caption.bold())
                    Text(Self.clock(source.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .help(appLocalized(isRecorded(source) ? "原素材时间" : "时间线位置"))
                        .accessibilityIdentifier("packaging.\(key).time")
                    Spacer(minLength: 2)
                    Button(appLocalized("用当前画面")) { sample(side) }
                        .font(.caption).buttonStyle(.link)
                        .accessibilityLabel(appLocalized(isLeft ? "左图用当前画面" : "右图用当前画面"))
                        .accessibilityIdentifier("packaging.\(key).capture")
                }
                TextField(appLocalized(isLeft ? "左侧标题" : "右侧标题"),
                          text: isLeft ? $design.leftTitle : $design.rightTitle)
                    .textFieldStyle(.roundedBorder).focused($titleField, equals: side)
                    .onSubmit { if !creating, canApply { commit() } }
                    .accessibilityIdentifier("packaging.\(key).title")
            }
        }
    }

    private func sample(_ side: Side) {
        let time = min(max(0, playback.outputTime), max(0, media.outputDuration - 0.001))
        guard media.prepared?.plan.timelineMap.sourcePosition(atOutputTime: time) != nil else {
            message = appLocalized("请把播放头放到一段录屏上。")
            return
        }
        playback.pause()
        message = ""
        if side == .left { left = .playhead(time) } else { right = .playhead(time) }
        refreshPreview()
    }

    private func refreshPreview() {
        guard appears else { return }
        guard changed else { canvas.clear(owner); return }
        canvas.content = .init(owner: owner, at: playback.outputTime, left: left, right: right,
                               leftTitle: design.leftTitle, rightTitle: design.rightTitle)
    }

    private func loadCard() {
        canvas.clear(owner)
        savingRecipe = false
        if creating {
            left = .playhead(anchor)
            right = .playhead(min(anchor + 2, max(0, media.outputDuration - 0.04)))
            refreshPreview()
        } else if let clip, let details = SOPCComparisonEngine.details(clip: clip, package: package) {
            previous = details.recipe
            design = details.recipe
            left = .recorded(details.leftImage, sourceTime: details.leftSourceTime)
            right = .recorded(details.rightImage, sourceTime: details.rightSourceTime)
        } else {
            previous = nil
            message = appLocalized("无法读取这张对照卡的编辑资料。")
        }
    }

    private func loadRecipes() {
        do { recipes = try SOPCComparisonEngine.recipes() }
        catch { message = appErrorDescription(error) }
    }

    private func visibility(_ clip: VideoClip) -> Binding<Bool> {
        Binding(get: { clip.opacity > 0 }, set: { visible in
            var timeline = store.project.timeline
            guard let index = timeline.videoClips.firstIndex(where: { $0.id == clip.id }) else { return }
            timeline.videoClips[index].opacity = visible ? 1 : 0
            do { try store.replaceTimeline(with: timeline, actionName: appLocalized("切换对照卡显示")) }
            catch { message = appErrorDescription(error) }
        })
    }

    private func commit() {
        guard canApply, canvas.progress == nil else { return }
        let editingClip = clip
        let fields = design, style = recipeID, time = anchor
        let a = left, b = right
        titleField = nil
        run("正在渲染对照卡…") {
            if let editingClip {
                try await SOPCComparisonEngine.update(clip: editingClip, leftTitle: fields.leftTitle, rightTitle: fields.rightTitle,
                    leftTime: replacementTime(a), rightTime: replacementTime(b), store: store, package: package,
                    durations: media.sourceDurations, validateSession: checkProject)
                if appears {
                    loadCard()
                    message = appLocalized("已更新对照卡。")
                }
            } else if creating {
                let id = try await SOPCComparisonEngine.apply(recipe: fields, savedRecipe: style, leftTime: a.time,
                    rightTime: b.time, anchorTime: time, store: store, package: package,
                    durations: media.sourceDurations, validateSession: checkInsertion)
                try checkProject()
                playback.seek(to: time)
                onInsert(id)
            }
        }
    }

    private func advancedButton(_ clip: VideoClip) -> some View {
        Button(appLocalized("编辑动效…")) { editMotion(clip) }
            .disabled(changed).accessibilityIdentifier("packaging.studio.open")
    }

    private func editMotion(_ clip: VideoClip) {
        let position = playback.outputTime
        let window = NSApp.keyWindow
        playback.pause()
        run("正在编辑动效…") {
            let session = try await SOPCComparisonEngine.openInStudio(clip: clip, package: package)
            do {
                try checkSelected(clip.id)
                _ = try await SOPCStudioWindow.edit(session: session, owner: window) {
                    try await SOPCComparisonEngine.acceptStudio(session, store: store, package: package,
                                                                 validateSession: { try checkSelected(clip.id) })
                }
            } catch {
                await SOPCComparisonEngine.closeStudio(session, package: package)
                throw error
            }
            await SOPCComparisonEngine.closeStudio(session, package: package)
            try checkSelected(clip.id)
            playback.seek(to: position)
        }
    }

    private var saveRecipeButton: some View {
        Button(appLocalized("存为配方…")) {
            recipeName = design.name
            recipePrompt = design.prompt
            savingRecipe = true
        }.disabled(changed).accessibilityIdentifier("packaging.save")
    }

    private func recipeFields(_ clip: VideoClip) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            TextField(appLocalized("配方名称"), text: $recipeName)
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("packaging.save.name")
            TextField(appLocalized("提示词"), text: $recipePrompt, axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.roundedBorder).accessibilityIdentifier("packaging.save.prompt")
            HStack {
                Spacer()
                Button(appLocalized("取消")) { savingRecipe = false }
                Button(appLocalized("保存配方")) {
                    do {
                        _ = try SOPCComparisonEngine.saveRecipe(clip: clip, package: package, name: recipeName, prompt: recipePrompt)
                        savingRecipe = false
                        message = String(format: appLocalized("已存入我的配方：%@"), recipeName)
                    } catch { message = appErrorDescription(error) }
                }
                .disabled(recipeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("packaging.save.confirm")
            }
        }
    }

    private func checkProject() throws {
        try Task.checkCancellation()
        guard package.standardizedFileURL == hostActions.projectPackageURL()?.standardizedFileURL else {
            throw SOPCComparisonError(appLocalized("工程已切换。"))
        }
    }

    private func checkSelected(_ id: UUID) throws {
        try checkProject()
        guard store.selection == .videoClip(id) else { throw CancellationError() }
    }

    private func checkInsertion() throws {
        try checkProject()
        guard appears else { throw CancellationError() }
    }

    private func run(_ text: String, operation: @escaping @MainActor () async throws -> Void) {
        guard canvas.progress == nil else { return }
        message = ""
        canvas.begin(text) {
            do { try checkProject(); try await operation() }
            catch is CancellationError { message = appLocalized("操作已取消。") }
            catch { message = appErrorDescription(error) }
        }
    }

    private func isRecorded(_ source: SOPCCardFrameSource) -> Bool { replacementTime(source) == nil }
    private func replacementTime(_ source: SOPCCardFrameSource) -> Double? {
        if case let .playhead(time) = source { return time }
        return nil
    }

    private static func clock(_ seconds: Double) -> String {
        let hundredths = Int((max(0, seconds) * 100).rounded())
        return String(format: "%02d:%02d.%02d", hundredths / 6000, hundredths / 100 % 60, hundredths % 100)
    }

    private static func seconds(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }
}
