import AppKit
import RecorderCore
import SwiftUI

/// A single post-recording packaging pass. The workspace deliberately keeps
/// the backends out of the UI. The user reviews an editorial plan, then SREC
/// commits the selected timeline changes together.
enum AutoOrganizeStyle: String, Codable, CaseIterable, Identifiable {
    case sopcWalkthrough
    case cleanSteps
    case concise

    var id: Self { self }
    var title: String {
        switch self {
        case .sopcWalkthrough: return appLocalized("SOPC 教程")
        case .cleanSteps: return appLocalized("清晰步骤")
        case .concise: return appLocalized("精简讲解")
        }
    }
    var description: String {
        switch self {
        case .sopcWalkthrough: return appLocalized("章节、步骤、字幕和片尾都保留，适合完整教学。")
        case .cleanSteps: return appLocalized("突出操作节点，减少装饰，保留自然节奏。")
        case .concise: return appLocalized("只留下少量关键章节和步骤，适合快速发布。")
        }
    }
    var recipe: TutorialRecipe { self == .concise ? .concise : .walkthrough }
}

enum AutoOrganizeSection: String, Codable, CaseIterable, Identifiable {
    case chapters
    case steps
    case captions
    case pauses
    case motion
    case outro

    var id: Self { self }
    var title: String {
        switch self {
        case .chapters: return appLocalized("章节")
        case .steps: return appLocalized("步骤标签")
        case .captions: return appLocalized("字幕")
        case .pauses: return appLocalized("停顿剪辑")
        case .motion: return appLocalized("自动运镜")
        case .outro: return appLocalized("片尾总结")
        }
    }
    var symbol: String {
        switch self {
        case .chapters: return "square.split.2x1"
        case .steps: return "list.number"
        case .captions: return "captions.bubble"
        case .pauses: return "scissors"
        case .motion: return "viewfinder"
        case .outro: return "sparkles"
        }
    }
}

struct AutoOrganizePlanItem: Codable, Identifiable, Equatable {
    let id: UUID
    let section: AutoOrganizeSection
    var start: Double
    var title: String
    var detail: String
    var evidence: String
    var selected: Bool
    var duration: Double
    var confidence: Double = 0.75
    var evidenceIDs: [String] = []
    var evidenceInvalid = false
    var subtitle: SubtitleCue?
    var pause: MediaTimeRange?
    var zoom: ZoomAnimationClip?
    var recipeItem: TutorialRecipeItem?

    private enum CodingKeys: String, CodingKey {
        case id, section, start, title, detail, evidence, selected, duration, confidence,
             evidenceIDs, evidenceInvalid, subtitle, pauseStart, pauseDuration, zoom, recipeItem
    }

    init(id: UUID, section: AutoOrganizeSection, start: Double, title: String, detail: String,
         evidence: String, selected: Bool, duration: Double, confidence: Double = 0.75,
         evidenceIDs: [String] = [], evidenceInvalid: Bool = false, subtitle: SubtitleCue? = nil, pause: MediaTimeRange? = nil,
         zoom: ZoomAnimationClip? = nil, recipeItem: TutorialRecipeItem? = nil) {
        self.id = id; self.section = section; self.start = start; self.title = title
        self.detail = detail; self.evidence = evidence; self.selected = selected
        self.duration = duration; self.confidence = confidence; self.evidenceIDs = evidenceIDs
        self.evidenceInvalid = evidenceInvalid
        self.subtitle = subtitle; self.pause = pause; self.zoom = zoom; self.recipeItem = recipeItem
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        section = try c.decode(AutoOrganizeSection.self, forKey: .section)
        start = try c.decode(Double.self, forKey: .start)
        title = try c.decode(String.self, forKey: .title)
        detail = try c.decode(String.self, forKey: .detail)
        evidence = try c.decode(String.self, forKey: .evidence)
        selected = try c.decode(Bool.self, forKey: .selected)
        duration = try c.decode(Double.self, forKey: .duration)
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence) ?? 0.75
        evidenceIDs = try c.decodeIfPresent([String].self, forKey: .evidenceIDs) ?? []
        evidenceInvalid = try c.decodeIfPresent(Bool.self, forKey: .evidenceInvalid) ?? false
        subtitle = try c.decodeIfPresent(SubtitleCue.self, forKey: .subtitle)
        if let pauseStart = try c.decodeIfPresent(Double.self, forKey: .pauseStart),
           let pauseDuration = try c.decodeIfPresent(Double.self, forKey: .pauseDuration) {
            pause = MediaTimeRange(start: pauseStart, duration: pauseDuration)
        } else {
            pause = nil
        }
        zoom = try c.decodeIfPresent(ZoomAnimationClip.self, forKey: .zoom)
        recipeItem = try c.decodeIfPresent(TutorialRecipeItem.self, forKey: .recipeItem)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(section, forKey: .section)
        try c.encode(start, forKey: .start); try c.encode(title, forKey: .title)
        try c.encode(detail, forKey: .detail); try c.encode(evidence, forKey: .evidence)
        try c.encode(selected, forKey: .selected); try c.encode(duration, forKey: .duration)
        try c.encode(confidence, forKey: .confidence); try c.encode(evidenceIDs, forKey: .evidenceIDs)
        try c.encode(evidenceInvalid, forKey: .evidenceInvalid)
        try c.encodeIfPresent(subtitle, forKey: .subtitle)
        try c.encodeIfPresent(pause?.start, forKey: .pauseStart)
        try c.encodeIfPresent(pause?.duration, forKey: .pauseDuration)
        try c.encodeIfPresent(zoom, forKey: .zoom)
        try c.encodeIfPresent(recipeItem, forKey: .recipeItem)
    }

    static func recipe(_ item: TutorialRecipeItem) -> Self {
        let section: AutoOrganizeSection = switch item.kind {
        case .chapter: .chapters
        case .step: .steps
        case .summary: .outro
        }
        return .init(id: item.id, section: section, start: item.start, title: item.title,
                     detail: item.detail, evidence: item.evidence,
                     selected: item.isSelected && item.confidence >= 0.55,
                     duration: item.duration, confidence: item.confidence,
                     evidenceIDs: item.evidenceIDs,
                     evidenceInvalid: item.confidence < 0.55 && item.evidenceIDs.isEmpty,
                     subtitle: nil, pause: nil, zoom: nil, recipeItem: item)
    }
}

struct AutoOrganizePlan: Codable, Equatable {
    var style: AutoOrganizeStyle
    var prompt: String
    var duration: Double
    var narration: [SOPCCardNarration]
    var items: [AutoOrganizePlanItem]
    var captions: [SubtitleCue]
    var basis: String
    var semanticSource: String

    var selectedRecipeItems: [TutorialRecipeItem] {
        items.compactMap { item in
            guard item.selected, var recipe = item.recipeItem else { return nil }
            recipe.title = item.title
            recipe.detail = item.detail
            recipe.isSelected = true
            return recipe
        }
    }

    var selectedPauses: [MediaTimeRange] {
        items.compactMap { $0.selected ? $0.pause : nil }
    }

    var selectedZooms: [ZoomAnimationClip] {
        items.compactMap { $0.selected ? $0.zoom : nil }
    }
}

enum AutoOrganizePlanner {
    @MainActor
    static func makePlan(style: AutoOrganizeStyle, prompt: String, language: String,
                         store: EditorStore, media: EditorMediaSession, package: URL,
                         progress: @escaping @MainActor @Sendable (String) -> Void) async throws -> AutoOrganizePlan {
        guard let prepared = media.prepared else {
            throw SOPCComparisonError(appLocalized("录制素材尚在准备，请稍后再试。"))
        }
        let project = store.project
        let evidence = try await TutorialRecipeNarration.read(project: project, media: prepared,
            language: language, recovery: appLocalized("请在字幕面板确认录音语言和原声音量。"), onProgress: progress)
        try Task.checkCancellation()
        progress(appLocalized("正在安排章节、停顿和运镜…"))
        let occupied = TutorialRecipePlanner.occupied(in: project.timeline)
        let fallbackRecipeItems = try TutorialRecipePlanner.plan(recipe: style.recipe, prompt: prompt,
            narration: evidence.cues, duration: prepared.outputDuration, occupied: occupied)
        let pointerEvents = media.pointerEventsBySource.values.flatMap { $0 }
            .sorted { $0.time < $1.time }
        progress(appLocalized("正在让本机 AI 理解教程结构…"))
        let semantic = evidence.cues.isEmpty ? nil : await AutoOrganizeSemanticAI.suggest(.init(
            duration: prepared.outputDuration, prompt: prompt, narration: evidence.cues,
            occupied: occupied, pointerEvents: pointerEvents))
        let recipeItems = semantic.map {
            AutoOrganizeSemanticAI.recipeItems(from: $0, duration: prepared.outputDuration,
                                               narration: evidence.cues, occupied: occupied,
                                               fallback: fallbackRecipeItems,
                                               validEvidenceIDs: Set(evidence.cues.indices.map { "cue-\($0 + 1)" }
                                                   + pointerEvents.indices.map { "pointer-\($0 + 1)" }))
        } ?? fallbackRecipeItems
        let rawCaptions = evidence.cues.map { cue in
            SubtitleCue(timing: .init(startTime: cue.start, duration: max(0.01, cue.end - cue.start)), text: cue.text)
        }
        let captions = SubtitleQualityPass.normalize(rawCaptions)
        let captionItems: [AutoOrganizePlanItem] = captions.isEmpty ? [] : [
            AutoOrganizePlanItem(id: UUID(), section: .captions, start: captions[0].timing.startTime,
                title: String(format: appLocalized("识别到 %d 条字幕"), captions.count),
                detail: appLocalized("来自录音讲解，可在字幕面板继续逐条修改"),
                evidence: captions.prefix(2).map(\.text).joined(separator: " / "), selected: true,
                duration: captions.last?.timing.endTime ?? 0, subtitle: nil, pause: nil, zoom: nil, recipeItem: nil)
        ]
        let pauseReview = try? await NarrationPauseReview.analyze(project: project, media: prepared)
        let pauseItems = (pauseReview?.candidates ?? []).filter { !$0.preserve }.map { candidate in
            AutoOrganizePlanItem(id: UUID(), section: .pauses, start: candidate.cut.start,
                title: String(format: appLocalized("缩短 %.1f 秒"), candidate.cut.duration),
                detail: appLocalized("已检查画面变化和讲解活动"), evidence: "", selected: true,
                duration: candidate.cut.duration, subtitle: nil, pause: candidate.cut, zoom: nil, recipeItem: nil)
        }
        let zooms = AutoZoomPlanner.makeAnimations(in: prepared.plan.timelineMap,
            eventsBySource: media.pointerEventsBySource, zoomScale: 1.45,
            easing: .spring, transitionDuration: 0.55)
        let existingZooms = project.timeline.zoomClips
        let semanticZooms = semantic.map {
            AutoOrganizeSemanticAI.motionClips(from: $0, duration: prepared.outputDuration,
                                               existing: existingZooms)
        } ?? []
        let fallbackSemanticZooms = pointerEvents.isEmpty
            ? AutoOrganizeSemanticAI.semanticFallbackMotionClips(
                narration: evidence.cues, duration: prepared.outputDuration,
                existing: existingZooms + semanticZooms)
            : []
        let recipeReservations = recipeItems
            .filter { $0.isSelected && $0.confidence >= 0.55 }
            .map { OverlayTiming(startTime: $0.start, duration: $0.duration) }
        let motionCandidates = EditorialConflictResolver.visibleMotions(
            semanticZooms + zooms + fallbackSemanticZooms,
            avoiding: occupied + recipeReservations,
            existing: existingZooms,
            duration: prepared.outputDuration
        )
        let motionItems = motionCandidates.map { clip in
            AutoOrganizePlanItem(id: clip.id, section: .motion, start: clip.startTime,
                title: appLocalized("聚焦操作位置"), detail: semantic == nil && pointerEvents.isEmpty
                    ? appLocalized("根据讲解中的操作动词安排轻微放大")
                    : appLocalized("根据讲解、点击和指针活动安排轻微放大"),
                evidence: "", selected: true, duration: clip.duration, subtitle: nil,
                pause: nil, zoom: clip, recipeItem: nil)
        }
        let items = recipeItems.map(AutoOrganizePlanItem.recipe) + captionItems + pauseItems + motionItems
        guard !items.isEmpty || !captions.isEmpty else {
            throw SOPCComparisonError(appLocalized("没有找到可整理的讲解，请检查录音声音或先生成字幕。"))
        }
        let basis = (try? TutorialRecipeWorkspace.basis(project: project, package: package,
            duration: prepared.outputDuration)) ?? ""
        return AutoOrganizePlan(style: style, prompt: prompt, duration: prepared.outputDuration,
            narration: evidence.cues, items: items, captions: captions, basis: basis,
            semanticSource: semantic?.source ?? appLocalized("本机规则规划（AI 不可用时的保底）"))
    }
}

struct AutoOrganizeWorkspace: View {
    @ObservedObject var store: EditorStore
    @ObservedObject var media: EditorMediaSession
    let playback: EditorPlaybackController
    let package: URL
    let hostActions: EditorHostActions
    let onDismiss: () -> Void

    @AppStorage("srec.captions.language") private var language = Locale.preferredLanguages.first ?? "zh-CN"
    @State private var style: AutoOrganizeStyle = .sopcWalkthrough
    @State private var prompt = "突出关键操作，保留自然讲解，片尾总结本期要点"
    @State private var plan: AutoOrganizePlan?
    @State private var status = ""
    @State private var error = ""
    @State private var working = false
    @State private var applying = false
    @State private var generation = UUID()
    @State private var applied = false
    @State private var draftRecord: AutoOrganizeDraftStore.Record?
    @State private var draftToken: UUID?

    private var groupedSections: [(AutoOrganizeSection, [AutoOrganizePlanItem])] {
        guard let plan else { return [] }
        return AutoOrganizeSection.allCases.compactMap { section in
            let rows = plan.items.filter { $0.section == section }
            return rows.isEmpty ? nil : (section, rows)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if plan == nil { setup } else { preview }
                }
                .padding(20)
            }
            Divider()
            footer
        }
        .frame(minWidth: 620, idealWidth: 700, minHeight: 520, idealHeight: 680)
        .background(EditorTheme.backgroundDeep)
        .task(id: package) { await loadDraft() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "wand.and.stars").font(.system(size: 18, weight: .semibold))
                .foregroundStyle(EditorTheme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(appLocalized("自动整理这段教程")).font(.title3.weight(.semibold))
                Text(appLocalized("先预览，再一次应用到时间线")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(appLocalized("关闭"), action: onDismiss).keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let draftRecord, plan == nil {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(EditorTheme.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(appLocalized("有一份未应用的整理方案")).font(.subheadline.weight(.semibold))
                        Text(String(format: appLocalized("%@ · %d 个候选 · %@"),
                                    draftRecord.plan.style.title,
                                    draftRecord.plan.items.count,
                                    draftRecord.plan.semanticSource))
                            .font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button(appLocalized("恢复方案")) { restoreDraft() }.buttonStyle(.borderedProminent)
                            Button(appLocalized("丢弃")) { discardDraft() }.buttonStyle(.link)
                        }
                    }
                    Spacer()
                }
                .padding(12)
                .background(EditorTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            Text(appLocalized("选一个教程风格")).font(.headline)
            Picker(appLocalized("教程风格"), selection: $style) {
                ForEach(AutoOrganizeStyle.allCases) { item in Text(item.title).tag(item) }
            }
            .pickerStyle(.segmented)
            Text(style.description).font(.caption).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 7) {
                Text(appLocalized("整体要求")).font(.headline)
                TextField(appLocalized("例如：突出快捷键，少用片头，保持节奏紧凑"), text: $prompt, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(2...4)
                    .accessibilityIdentifier("auto-organize.prompt")
            }
            VStack(alignment: .leading, spacing: 7) {
                Label(appLocalized("SREC 会根据讲解找位置并生成一份可修改的方案"), systemImage: "sparkles")
                    .font(.subheadline)
                Text(appLocalized("章节、步骤标签、字幕、停顿、运镜和片尾都会先列在方案里。插件在后台按需调用。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if working { ProgressView(status).controlSize(.small) }
            if !error.isEmpty { errorView }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(appLocalized("整理方案")).font(.headline)
                    Text(summaryText).font(.caption).foregroundStyle(.secondary)
                    if let semanticSource = plan?.semanticSource, !semanticSource.isEmpty {
                        Label(semanticSource, systemImage: "brain.head.profile")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(appLocalized("重新生成")) { generate() }.disabled(working || applying)
            }
            ForEach(AutoOrganizeSection.allCases) { section in
                let rows = plan?.items.filter { $0.section == section } ?? []
                if rows.isEmpty {
                    emptySectionView(section)
                } else {
                    sectionView(section, rows: rows)
                }
            }
            if !error.isEmpty { errorView }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func sectionView(_ section: AutoOrganizeSection, rows: [AutoOrganizePlanItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: section.symbol).frame(width: 18)
                Text(section.title).font(.subheadline.weight(.semibold))
                Text(String(rows.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button(appLocalized("全选")) { setSelected(true, section: section) }.buttonStyle(.link)
                Button(appLocalized("清空")) { setSelected(false, section: section) }.buttonStyle(.link)
            }
            .padding(.bottom, 6)
            ForEach(rows) { row in rowView(row) }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func emptySectionView(_ section: AutoOrganizeSection) -> some View {
        let message: String = switch section {
        case .chapters: appLocalized("没有新增章节，已有章节位置已跳过。")
        case .steps: appLocalized("没有新增步骤标签，已有包装位置已跳过。")
        case .captions: appLocalized("没有识别到可用字幕。")
        case .pauses: appLocalized("没有发现适合缩短的停顿，原始节奏已保留。")
        case .motion: appLocalized("没有新增运镜候选，原有运镜已保留。")
        case .outro: appLocalized("没有新增片尾，已有片尾位置已跳过。")
        }
        return HStack(spacing: 8) {
            Image(systemName: section.symbol).frame(width: 18).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(section.title).font(.subheadline.weight(.semibold))
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(Color.primary.opacity(0.02), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func rowView(_ row: AutoOrganizePlanItem) -> some View {
        let binding = Binding<Bool>(
            get: { plan?.items.first(where: { $0.id == row.id })?.selected ?? false },
            set: { value in update(row.id) { $0.selected = value } }
        )
        return HStack(alignment: .top, spacing: 9) {
            Toggle("", isOn: binding).toggleStyle(.checkbox).labelsHidden()
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Button { playback.seek(to: row.start, pausing: true) } label: {
                        Text(SubtitleSRTDisplay.time(row.start)).font(.caption.monospacedDigit())
                    }
                    .buttonStyle(.link)
                    .help(appLocalized("跳到依据位置预览"))
                    if row.confidence < 0.55 {
                        Text(row.evidenceInvalid ? appLocalized("依据已失效") : appLocalized("低置信"))
                            .font(.caption2.weight(.medium)).foregroundStyle(.orange)
                    }
                    if row.section == .chapters || row.section == .steps || row.section == .outro {
                        TextField(appLocalized("标题"), text: Binding(
                            get: { plan?.items.first(where: { $0.id == row.id })?.title ?? row.title },
                            set: { value in update(row.id) { $0.title = value } }
                        ))
                        .textFieldStyle(.plain).font(.subheadline.weight(.medium))
                    } else {
                        Text(row.title).font(.subheadline.weight(.medium))
                    }
                    Spacer()
                }
                if !row.detail.isEmpty { Text(row.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                if !row.evidence.isEmpty { Text(row.evidence).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .padding(.vertical, 6)
        .opacity(row.selected ? 1 : 0.48)
    }

    private var footer: some View {
        HStack {
            if plan != nil {
                Button(appLocalized("改风格与要求")) { plan = nil; error = "" }
            }
            Spacer()
            if plan == nil {
                Button(appLocalized("生成整理方案"), action: generate)
                    .buttonStyle(.borderedProminent).disabled(working)
                    .accessibilityIdentifier("auto-organize.generate")
            } else {
                Button(appLocalized("一键应用"), action: apply)
                    .buttonStyle(.borderedProminent).disabled(applying || working || selectedCount == 0)
                    .accessibilityIdentifier("auto-organize.apply")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 13)
    }

    private var selectedCount: Int { plan?.items.filter(\.selected).count ?? 0 }
    private var summaryText: String {
        guard let plan else { return "" }
        let captions = plan.captions.count
        let selected = plan.items.filter(\.selected).count
        let counts = AutoOrganizeSection.allCases.map { section in
            "\(section.title) \(plan.items.filter { $0.section == section }.count)"
        }.joined(separator: " · ")
        return String(format: appLocalized("%d 个包装片段 · %d 条字幕 · 已选 %d 项"), plan.items.count, captions, selected) + " · " + counts
    }

    private var errorView: some View {
        Label(error, systemImage: "exclamationmark.triangle")
            .font(.caption).foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func setSelected(_ value: Bool, section: AutoOrganizeSection) {
        guard var plan else { return }
        for index in plan.items.indices where plan.items[index].section == section { plan.items[index].selected = value }
        self.plan = plan
        persist(plan)
    }

    private func update(_ id: UUID, _ change: (inout AutoOrganizePlanItem) -> Void) {
        guard var plan, let index = plan.items.firstIndex(where: { $0.id == id }) else { return }
        change(&plan.items[index])
        self.plan = plan
        persist(plan)
    }

    private func loadDraft() async {
        // A previous unfinished pass never applies itself. It is offered in
        // setup so the user can resume the review explicitly.
        guard let record = try? AutoOrganizeDraftStore.read(in: package) else { return }
        draftRecord = record
        draftToken = record.token
    }

    private func restoreDraft() {
        guard let draftRecord else { return }
        style = draftRecord.plan.style
        prompt = draftRecord.plan.prompt
        plan = draftRecord.plan
        status = appLocalized("已恢复上次方案，请检查后再应用。")
    }

    private func discardDraft() {
        do {
            try AutoOrganizeDraftStore.remove(in: package, replacing: draftToken)
            draftRecord = nil
            draftToken = nil
        } catch {
            self.error = appErrorDescription(error)
        }
    }

    private func persist(_ plan: AutoOrganizePlan) {
        do {
            let token = try AutoOrganizeDraftStore.save(plan, in: package, replacing: draftToken)
            draftToken = token
            draftRecord = try? AutoOrganizeDraftStore.read(in: package)
        } catch let caught {
            self.error = appErrorDescription(caught)
        }
    }

    private func generate() {
        guard !working, media.prepared != nil else {
            error = appLocalized("录制素材尚在准备，请稍后再试。")
            return
        }
        generation = UUID()
        let id = generation
        let selectedStyle = style
        let requestedPrompt = prompt
        let selectedLanguage = language
        let currentPackage = package
        working = true
        plan = nil
        error = ""
        status = appLocalized("正在读取讲解和画面…")
        Task { await runGeneration(id: id, style: selectedStyle, prompt: requestedPrompt,
                                   language: selectedLanguage, package: currentPackage) }
    }

    @MainActor
    private func runGeneration(id: UUID, style: AutoOrganizeStyle, prompt: String,
                               language: String, package: URL) async {
        do {
            let result = try await AutoOrganizePlanner.makePlan(style: style, prompt: prompt,
                language: language, store: store, media: media, package: package, progress: { _ in })
            guard id == generation else { return }
            plan = result
            persist(result)
            status = ""
        } catch is CancellationError {
        } catch let caught {
            if id == generation { error = appErrorDescription(caught); status = "" }
        }
        if id == generation { working = false }
    }

    private func apply() {
        guard !applying, let plan, let prepared = media.prepared else { return }
        applying = true
        error = ""
        status = appLocalized("正在应用整理方案…")
        Task { @MainActor in
            let originalTimeline = store.project.timeline
            store.beginUndoBatch()
            defer { store.endUndoBatch(actionName: appLocalized("自动整理教程")) }
            do {
                var staged = store.project
                var timeline = staged.timeline
                let captionsSelected = plan.items.contains { $0.section == .captions && $0.selected }
                if captionsSelected, !plan.captions.isEmpty { timeline.subtitleCues = plan.captions }
                let zooms = plan.selectedZooms
                let existingIDs = Set(timeline.zoomClips.map(\.id))
                timeline.zoomClips.append(contentsOf: zooms.filter { !existingIDs.contains($0.id) })
                staged.timeline = timeline
                let cuts = plan.selectedPauses
                let recipe = plan.selectedRecipeItems
                try store.replaceTimeline(with: staged.timeline, actionName: appLocalized("自动整理教程"), discreteUndo: true)
                if !recipe.isEmpty {
                    try await TutorialRecipeApplication.apply(recipe, in: store, package: package,
                        expectedRevision: store.revision, duration: plan.duration,
                        beforeCommit: { _ in }, validate: {})
                }
                if !cuts.isEmpty {
                    let result = try TimelineRangeRemoval.apply(descending: cuts.sorted { $0.start > $1.start }.map { ($0.start, $0.end) },
                        to: store.project, durations: prepared.plan.timelineMap.sourceDurations)
                    try store.replaceTimeline(with: result.timeline, actionName: appLocalized("自动整理教程"), discreteUndo: true)
                }
                hostActions.saveProjectImmediately()
                if let draftToken {
                    try? AutoOrganizeDraftStore.remove(in: package, replacing: draftToken)
                }
                self.draftRecord = nil
                self.draftToken = nil
                playback.seek(to: 0)
                applied = true
                status = appLocalized("已应用，可继续编辑或导出 MP4。")
            } catch let caught {
                // A failed pause ripple or render must not leave a half-applied
                // semantic pass in the document. The open undo batch makes this
                // rollback invisible as a second user action.
                if store.project.timeline != originalTimeline {
                    try? store.replaceTimeline(with: originalTimeline)
                }
                error = appErrorDescription(caught)
                status = ""
            }
            applying = false
        }
    }

}
