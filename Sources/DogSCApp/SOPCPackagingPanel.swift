import AppKit
import RecorderCore
import SwiftUI

/// The inspector is scoped to one insertion point or one selected timeline
/// object. The programme playhead stays free for choosing the two frames.
struct SOPCPackagingPanel: View {
    @AppStorage("srec.plugins.hyperFrames") private var renderEnabled = true
    @AppStorage("srec.plugins.openMotion") private var depthEnabled = true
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
    @State private var creationStage: CreationStage = .request
    @State private var insertionTime: Double?
    @State private var suggestionID: UUID?
    @State private var analysisStatus = ""
    @State private var suggestionReason = ""
    @State private var suggestedPrompt: String?
    @State private var wholeTutorial = false
    @State private var candidates: [SOPCCardSuggestion] = []
    @State private var focusedCandidate: Int?
    @State private var checkedCandidates = Set<Int>()
    @State private var batchProgress = ""
    @AppStorage("srec.captions.language") private var language = Locale.preferredLanguages.first ?? "zh-CN"
    @State private var previous: SOPCComparisonRecipe?
    @State private var left: SOPCCardFrameSource = .playhead(0)
    @State private var right: SOPCCardFrameSource = .playhead(0)
    @State private var message = ""
    @State private var savingRecipe = false
    @State private var recipeName = ""
    @State private var recipePrompt = ""
    @FocusState private var titleField: Side?

    private enum Side: Hashable { case left, right }
    private enum CreationStage { case request, manual, suggested }
    private struct AnalysisKey: Equatable {
        let revision: UInt64
        let generation: UInt64?
        let language: String
    }

    private var analysisKey: AnalysisKey {
        AnalysisKey(revision: store.revision, generation: media.prepared?.generation, language: language)
    }

    private var clip: VideoClip? {
        guard case let .edit(id) = mode else { return nil }
        return store.project.timeline.videoClips.first(where: { $0.id == id })
    }

    private var anchor: Double {
        if case let .create(anchor) = mode { return insertionTime ?? anchor }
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
        guard renderEnabled, changed, !promptNeedsReview, media.outputDuration > 0,
              !design.leftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !design.rightTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return !creating || (anchor >= 0 && anchor <= media.outputDuration - 0.25)
    }

    private var promptNeedsReview: Bool {
        creationStage == .suggested && design.prompt != suggestedPrompt
    }

    // The focused row shares the existing frame/title controls. Snapshot those
    // edits when changing rows and when passing the reviewed cards to the engine.
    private var reviewedCandidates: [SOPCCardSuggestion] {
        var rows = candidates
        if let index = focusedCandidate, rows.indices.contains(index) {
            rows[index] = .init(anchorTime: anchor, leftTime: left.time, rightTime: right.time,
                                leftTitle: design.leftTitle, rightTitle: design.rightTitle,
                                evidence: suggestionReason)
        }
        return rows
    }

    private var selectedCards: [SOPCCardSuggestion] {
        reviewedCandidates.enumerated().compactMap { checkedCandidates.contains($0.offset) ? $0.element : nil }
    }

    private var occupied: [OverlayTiming] {
        store.project.timeline.videoClips.filter(SOPCComparisonEngine.isCard).map(\.timing)
    }

    private var batchIssue: String? {
        var intervals = occupied
        for card in selectedCards {
            guard !card.leftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !card.rightTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return appLocalized("请补全已勾选卡片的左右标题。")
            }
            let timing = SOPCComparisonEngine.cardTiming(at: card.anchorTime, duration: media.outputDuration)
            if intervals.contains(where: { SOPCComparisonEngine.overlaps($0, timing) }) {
                return String(format: appLocalized("%@ 的卡片位置重叠，请移动位置或取消勾选。"), Self.clock(card.anchorTime))
            }
            intervals.append(timing)
        }
        return nil
    }

    private var overlapsCard: Bool {
        guard creating else { return false }
        if wholeTutorial {
            let timing = SOPCComparisonEngine.cardTiming(at: anchor, duration: media.outputDuration)
            return occupied.contains { SOPCComparisonEngine.overlaps($0, timing) }
        }
        let end = min(anchor + 4, media.outputDuration)
        return store.project.timeline.videoClips.contains {
            $0.opacity > 0 && SOPCComparisonEngine.isCard($0)
                && $0.timing.startTime < end && $0.timing.startTime + $0.timing.duration > anchor
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(appLocalized("对照卡")).font(.headline)
                    if !creating { positionLabel }
                }
                Divider()
                if creating || previous != nil {
                    if creating {
                        Picker(appLocalized("推荐范围"), selection: Binding(get: { wholeTutorial }, set: { changeScope($0) })) {
                            Text(appLocalized("单张")).tag(false)
                            Text(appLocalized("整段教程")).tag(true)
                        }.pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("packaging.scope")
                        recipePicker
                        suggestionControls
                        if wholeTutorial, !candidates.isEmpty {
                            SOPCCardCandidateList(cards: reviewedCandidates, focused: focusedCandidate,
                                                  checked: $checkedCandidates, onPreview: { focusCandidate($0) })
                                .disabled(suggestionID != nil)
                        }
                    }
                    if !creating || creationStage != .request {
                        if creating {
                            Divider()
                            if !suggestionReason.isEmpty {
                                Text(suggestionReason).font(.caption).foregroundStyle(.secondary)
                                    .textSelection(.enabled).accessibilityIdentifier("packaging.suggestion.reason")
                            }
                            HStack {
                                positionLabel
                                Spacer()
                                Button(appLocalized("用当前播放头"), action: moveInsertionHere)
                                    .buttonStyle(.link).font(.caption)
                                    .disabled(suggestionID != nil)
                                    .accessibilityIdentifier("packaging.anchor.capture")
                            }
                            if overlapsCard {
                                Text(appLocalized("这个位置与已有对照卡重叠，可移动讲解位置。"))
                                    .font(.caption).foregroundStyle(.secondary)
                                    .accessibilityIdentifier("packaging.anchor.overlap")
                            }
                        }
                        frameRow(.left).disabled(suggestionID != nil)
                        frameRow(.right).disabled(suggestionID != nil)
                    }
                    if wholeTutorial, creating, !candidates.isEmpty {
                        if let batchIssue {
                            Text(batchIssue).font(.caption).foregroundStyle(.secondary)
                                .accessibilityIdentifier("packaging.batch.issue")
                        }
                        HStack {
                            Button(appLocalized("取消"), action: onCancel)
                            Spacer()
                            Button(String(format: appLocalized("插入所选（%d）"), checkedCandidates.count), action: commitBatch)
                                .buttonStyle(.borderedProminent)
                                .disabled(!renderEnabled || checkedCandidates.isEmpty || batchIssue != nil || promptNeedsReview || suggestionID != nil)
                                .accessibilityIdentifier("packaging.batch.insert")
                        }
                    } else if (creating && creationStage != .request) || (!creating && changed) {
                        HStack {
                            if creating { Button(appLocalized("取消"), action: onCancel) }
                            Spacer()
                            Button(appLocalized(creating ? "插入对照卡" : "应用修改"), action: commit)
                                .buttonStyle(.borderedProminent).disabled(!canApply || suggestionID != nil)
                                .accessibilityIdentifier("packaging.apply")
                        }
                    } else if creating {
                        HStack {
                            Button(appLocalized("取消"), action: onCancel)
                            Spacer()
                            if !wholeTutorial {
                                Button(appLocalized("手动选帧")) {
                                    stopSuggestion()
                                    message = ""
                                    creationStage = .manual
                                    refreshPreview()
                                }.accessibilityIdentifier("packaging.manual")
                            }
                        }
                    }
                    if let clip {
                        Divider()
                        if savingRecipe { recipeFields(clip) } else {
                            ViewThatFits(in: .horizontal) {
                                HStack { if depthEnabled && renderEnabled { advancedButton(clip) }; saveRecipeButton }
                                VStack(alignment: .leading) { if depthEnabled && renderEnabled { advancedButton(clip) }; saveRecipeButton }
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
                        Text(batchProgress.isEmpty ? appLocalized(progress) : batchProgress).font(.callout)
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
        .onChange(of: analysisKey) { _, _ in
            guard creating else { return }
            if suggestionID != nil || creationStage == .suggested {
                resetSuggestion()
                message = appLocalized("讲解或时间线已更新，请重新生成建议。")
            }
        }
        .task(id: suggestionID) {
            if let id = suggestionID { await generateSuggestion(id) }
        }
        .onDisappear {
            appears = false
            stopSuggestion()
            canvas.clear(owner)
        }
    }

    private var recipePicker: some View {
        Picker(appLocalized("配方"), selection: Binding(get: { recipeID }, set: { id in
            resetSuggestion()
            recipeID = id
            design = recipes.first(where: { $0.id == id }) ?? .standard
            refreshPreview()
        })) {
            Text(appLocalized("SOPC 教程对照卡")).tag(UUID?.none)
            if !recipes.isEmpty {
                Section(appLocalized("我的配方")) {
                    ForEach(recipes) { recipe in Text(recipe.name).tag(Optional(recipe.id)) }
                }
            }
        }.accessibilityIdentifier("packaging.recipes")
    }

    private var positionLabel: some View {
        Text(verbatim: String(format: appLocalized("讲解位置 %@ · 时长 %@ 秒"),
                              Self.clock(anchor), Self.seconds(clip?.timing.duration ?? min(4, max(0, media.outputDuration - anchor)))))
            .font(.caption).foregroundStyle(.secondary)
            .accessibilityIdentifier("packaging.position")
    }

    private var suggestionControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(appLocalized(wholeTutorial ? "整段教程有哪些内容值得对照？" : "想对照什么？")).font(.caption.bold())
            TextField(appLocalized(wholeTutorial ? "写一句整段教程的对照要求" : "用一句话描述两侧画面"), text: Binding(get: { design.prompt }, set: {
                guard design.prompt != $0 else { return }
                stopSuggestion()
                message = ""
                design.prompt = $0
            }), axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("packaging.suggestion.prompt")
            HStack {
                if suggestionID != nil {
                    ProgressView().controlSize(.small)
                    Text(analysisStatus).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("packaging.suggestion.progress")
                    Spacer()
                    Button(appLocalized("取消分析"), action: stopSuggestion)
                        .accessibilityIdentifier("packaging.suggestion.cancel")
                } else {
                    Button(appLocalized(creationStage == .suggested ? "重新生成建议" : (wholeTutorial ? "推荐整段教程" : "生成建议"))) {
                        message = ""
                        analysisStatus = appLocalized("正在分析讲解…")
                        suggestionID = UUID()
                    }
                    .disabled(media.prepared == nil || design.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("packaging.suggestion.generate")
                }
            }
            if promptNeedsReview, let suggestedPrompt {
                Text(appLocalized("当前草稿使用上一句提示词，重新生成可更新建议。"))
                    .font(.caption).foregroundStyle(.secondary)
                Button(appLocalized("还原提示词")) {
                    stopSuggestion()
                    message = ""
                    design.prompt = suggestedPrompt
                }.font(.caption).buttonStyle(.link)
            }
        }
    }

    private func stopSuggestion() {
        suggestionID = nil
        analysisStatus = ""
    }

    private func resetSuggestion() {
        stopSuggestion()
        suggestionReason = ""
        candidates = []
        checkedCandidates = []
        focusedCandidate = nil
        suggestedPrompt = nil
        message = ""
        if creationStage == .suggested {
            creationStage = .request
            insertionTime = nil
            let recipe = recipes.first(where: { $0.id == recipeID }) ?? .standard
            design.leftTitle = recipe.leftTitle
            design.rightTitle = recipe.rightTitle
            loadCard()
        }
    }

    private func changeScope(_ whole: Bool) {
        guard whole != wholeTutorial else { return }
        resetSuggestion()
        wholeTutorial = whole
        creationStage = .request
        insertionTime = nil
        let recipe = recipes.first(where: { $0.id == recipeID }) ?? .standard
        design.leftTitle = recipe.leftTitle
        design.rightTitle = recipe.rightTitle
        loadCard()
    }

    private func focusCandidate(_ index: Int) {
        guard candidates.indices.contains(index) else { return }
        candidates = reviewedCandidates
        focusedCandidate = index
        titleField = nil
        show(candidates[index])
    }

    private func show(_ card: SOPCCardSuggestion) {
        insertionTime = card.anchorTime
        left = .playhead(card.leftTime)
        right = .playhead(card.rightTime)
        design.leftTitle = card.leftTitle
        design.rightTitle = card.rightTitle
        suggestionReason = card.evidence
        playback.seek(to: card.anchorTime, pausing: true)
        refreshPreview(at: card.anchorTime)
    }

    private func generateSuggestion(_ id: UUID) async {
        let key = analysisKey
        guard let prepared = media.prepared else { stopSuggestion(); return }
        defer { if suggestionID == id { stopSuggestion() } }
        do {
            let project = store.project
            let cacheKey = SOPCCardCanvas.EvidenceKey(media: prepared, project: project, language: language)
            let evidence: SOPCCardEvidence
            if let cache = canvas.analysisCache, cache.key == cacheKey {
                evidence = cache.evidence
            } else {
                evidence = try await SOPCCardAnalysis.collect(project: project, media: prepared, language: language) { status in
                    if suggestionID == id { analysisStatus = status }
                }
                try checkInsertion()
                guard suggestionID == id, analysisKey == key else { return }
                canvas.analysisCache = (cacheKey, evidence)
            }
            let recipe = recipes.first(where: { $0.id == recipeID }) ?? .standard
            let prompt = design.prompt, duration = media.outputDuration
            analysisStatus = appLocalized("正在匹配讲解与画面…")
            let batch = wholeTutorial, existing = occupied
            let scorer = Task.detached(priority: .userInitiated) {
                if batch {
                    return try SOPCCardBatchSuggester.suggest(prompt: prompt, recipe: recipe, narration: evidence.narration,
                        observations: evidence.observations, duration: duration, occupied: existing)
                }
                return [try SOPCCardSuggester.suggest(prompt: prompt, recipe: recipe, narration: evidence.narration,
                                                     observations: evidence.observations, duration: duration)]
            }
            let results = try await withTaskCancellationHandler {
                try await scorer.value
            } onCancel: { scorer.cancel() }
            try checkInsertion()
            guard suggestionID == id, analysisKey == key else { return }
            guard !results.isEmpty else {
                // A new prompt may have no matches. Keep the reviewed batch
                // intact so the author can restore its original prompt.
                message = appLocalized("没有找到新的对照位置。可以调整要求，或使用单张选帧。")
                return
            }
            creationStage = .suggested
            suggestedPrompt = prompt
            let rows = results.map { suggestion in
                SOPCCardSuggestion(anchorTime: suggestion.anchorTime, leftTime: suggestion.leftTime,
                    rightTime: suggestion.rightTime, leftTitle: suggestion.leftTitle, rightTitle: suggestion.rightTitle,
                    evidence: [evidence.narrationSource, suggestion.evidence].filter { !$0.isEmpty }.joined(separator: "\n"))
            }
            if batch {
                candidates = rows
                checkedCandidates = []
                focusedCandidate = 0
            }
            show(rows[0])
        } catch {
            guard suggestionID == id, appears, !Task.isCancelled else { return }
            message = appErrorDescription(error)
        }
    }

    private func moveInsertionHere() {
        let time = playback.outputTime
        guard media.outputDuration - time >= 0.25,
              media.prepared?.plan.timelineMap.sourcePosition(atOutputTime: time) != nil else {
            message = appLocalized("请在片尾前留出至少 0.25 秒。")
            return
        }
        playback.pause()
        message = ""
        if time != anchor { suggestionReason = "" }
        insertionTime = time
        refreshPreview()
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

    private func refreshPreview(at time: Double? = nil) {
        guard appears else { return }
        guard changed, !creating || creationStage != .request else { canvas.clear(owner); return }
        canvas.content = .init(owner: owner, at: time ?? playback.outputTime, left: left, right: right,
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

    private func commitBatch() {
        let cards = selectedCards, recipe = design, style = recipeID
        guard renderEnabled, !cards.isEmpty, batchIssue == nil, !promptNeedsReview,
              suggestionID == nil, canvas.progress == nil else { return }
        titleField = nil
        let key = analysisKey
        run("正在渲染对照卡…") {
            defer { batchProgress = "" }
            let ids = try await SOPCComparisonEngine.applyBatch(cards: cards, recipe: recipe, savedRecipe: style,
                store: store, package: package, durations: media.sourceDurations, onProgress: { index, count in
                    batchProgress = String(format: appLocalized("正在渲染第 %d/%d 张…"), index, count)
                }, validateSession: {
                    try checkInsertion()
                    guard analysisKey == key else { throw SOPCComparisonError(appLocalized("讲解或时间线已更新，请重新生成建议。")) }
                })
            try checkProject()
            if let id = ids.first {
                playback.seek(to: cards[0].anchorTime, pausing: true)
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

    static func clock(_ seconds: Double) -> String {
        let hundredths = Int((max(0, seconds) * 100).rounded())
        return String(format: "%02d:%02d.%02d", hundredths / 6000, hundredths / 100 % 60, hundredths % 100)
    }

    private static func seconds(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }
}
