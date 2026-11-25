import AppKit
import RecorderCore
import SwiftUI

/// A single post-recording packaging pass. The workspace deliberately keeps
/// the backends out of the UI. The user reviews an editorial plan, then SREC
/// commits the selected timeline changes together.
enum AutoOrganizeStyle: String, Codable, CaseIterable, Identifiable, Sendable {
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

    func title(for mode: SRECContentMode) -> String {
        switch mode {
        case .tutorial:
            return title
        case .productIntroduction:
            switch self {
            case .sopcWalkthrough: return appLocalized("品牌演示")
            case .cleanSteps: return appLocalized("价值优先")
            case .concise: return appLocalized("快速发布")
            }
        case .projectIntroduction:
            switch self {
            case .sopcWalkthrough: return appLocalized("方案叙事")
            case .cleanSteps: return appLocalized("架构清晰")
            case .concise: return appLocalized("项目快报")
            }
        case .talkingHead:
            switch self {
            case .sopcWalkthrough: return appLocalized("自然口播")
            case .cleanSteps: return appLocalized("重点提炼")
            case .concise: return appLocalized("短视频节奏")
            }
        }
    }

    func description(for mode: SRECContentMode) -> String {
        switch mode {
        case .tutorial:
            return description
        case .productIntroduction:
            switch self {
            case .sopcWalkthrough: return appLocalized("完整讲清问题、演示、收益和下一步。")
            case .cleanSteps: return appLocalized("减少装饰，把产品证据和价值放在前面。")
            case .concise: return appLocalized("压缩成适合快速发布的一条产品介绍。")
            }
        case .projectIntroduction:
            switch self {
            case .sopcWalkthrough: return appLocalized("从背景讲到方案、架构、成果和下一步。")
            case .cleanSteps: return appLocalized("突出系统关系和可验证的项目结果。")
            case .concise: return appLocalized("用最少章节交代项目价值和进展。")
            }
        case .talkingHead:
            switch self {
            case .sopcWalkthrough: return appLocalized("保留自然表达，用字幕和少量包装辅助理解。")
            case .cleanSteps: return appLocalized("只强调观点、证据和关键屏幕画面。")
            case .concise: return appLocalized("减少切换，适合短而直接的口播内容。")
            }
        }
    }

    func directive(for mode: SRECContentMode) -> String {
        switch mode {
        case .tutorial:
            switch self {
            case .sopcWalkthrough: return appLocalized("完整保留章节、步骤、字幕和片尾，包装服务于教学顺序。")
            case .cleanSteps: return appLocalized("突出真实操作节点，减少装饰，保留自然讲解。")
            case .concise: return appLocalized("只保留少量关键章节和步骤，节奏紧凑。")
            }
        case .productIntroduction:
            switch self {
            case .sopcWalkthrough: return appLocalized("按价值、问题、演示、收益和行动召唤组织完整产品叙事。")
            case .cleanSteps: return appLocalized("按问题到证据的顺序组织，避免堆叠卖点。")
            case .concise: return appLocalized("优先保留一句价值、一个演示和一个下一步。")
            }
        case .projectIntroduction:
            switch self {
            case .sopcWalkthrough: return appLocalized("完整交代背景、方案、架构或流程、成果和下一步。")
            case .cleanSteps: return appLocalized("优先呈现系统关系、关键决策和可验证结果。")
            case .concise: return appLocalized("压缩成背景、方案、结果三段清晰叙事。")
            }
        case .talkingHead:
            switch self {
            case .sopcWalkthrough: return appLocalized("围绕主题推进，保留自然停顿，适度加入讲者信息和屏幕证据。")
            case .cleanSteps: return appLocalized("只在观点或证据出现时加字幕、屏幕聚焦和少量运镜。")
            case .concise: return appLocalized("保留最有信息量的表达，减少切换和装饰。")
            }
        }
    }
    var recipe: TutorialRecipe { self == .concise ? .concise : .walkthrough }
}

enum AutoOrganizeSection: String, Codable, CaseIterable, Identifiable {
    case hook
    case problem
    case demo
    case benefits
    case architecture
    case callToAction
    case lowerThird
    case chapters
    case steps
    case captions
    case retakes
    case pauses
    case motion
    case cameraChoreography
    case outro

    var id: Self { self }
    var title: String {
        switch self {
        case .hook: return appLocalized("开场 Hook")
        case .problem: return appLocalized("问题背景")
        case .demo: return appLocalized("产品演示")
        case .benefits: return appLocalized("核心收益")
        case .architecture: return appLocalized("方案与架构")
        case .callToAction: return appLocalized("行动召唤")
        case .lowerThird: return appLocalized("讲者信息")
        case .chapters: return appLocalized("章节")
        case .steps: return appLocalized("步骤标签")
        case .captions: return appLocalized("字幕")
        case .retakes: return appLocalized("口误与水词精剪")
        case .pauses: return appLocalized("停顿剪辑")
        case .motion: return appLocalized("自动运镜")
        case .cameraChoreography: return appLocalized("灵动机位与 3D 聚光")
        case .outro: return appLocalized("片尾总结")
        }
    }
    var symbol: String {
        switch self {
        case .hook: return "sparkles"
        case .problem: return "questionmark.bubble"
        case .demo: return "play.rectangle"
        case .benefits: return "checkmark.seal"
        case .architecture: return "point.3.connected.trianglepath.dotted"
        case .callToAction: return "arrow.right.circle"
        case .lowerThird: return "person.text.rectangle"
        case .chapters: return "square.split.2x1"
        case .steps: return "list.number"
        case .captions: return "captions.bubble"
        case .retakes: return "waveform.and.mic"
        case .pauses: return "scissors"
        case .motion: return "viewfinder"
        case .cameraChoreography: return "video.badge.waveform"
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
    var directorComponent: SRECMotionComponentPayload?
    var cameraMotion: CameraMotionClip?
    var screenMotion3D: ScreenMotionClip?

    private enum CodingKeys: String, CodingKey {
        case id, section, start, title, detail, evidence, selected, duration, confidence,
             evidenceIDs, evidenceInvalid, subtitle, pauseStart, pauseDuration, zoom, recipeItem,
             directorComponent, cameraMotion, screenMotion3D
    }

    init(id: UUID, section: AutoOrganizeSection, start: Double, title: String, detail: String,
         evidence: String, selected: Bool, duration: Double, confidence: Double = 0.75,
         evidenceIDs: [String] = [], evidenceInvalid: Bool = false, subtitle: SubtitleCue? = nil, pause: MediaTimeRange? = nil,
         zoom: ZoomAnimationClip? = nil, recipeItem: TutorialRecipeItem? = nil,
         directorComponent: SRECMotionComponentPayload? = nil,
         cameraMotion: CameraMotionClip? = nil,
         screenMotion3D: ScreenMotionClip? = nil) {
        self.id = id; self.section = section; self.start = start; self.title = title
        self.detail = detail; self.evidence = evidence; self.selected = selected
        self.duration = duration; self.confidence = confidence; self.evidenceIDs = evidenceIDs
        self.evidenceInvalid = evidenceInvalid
        self.subtitle = subtitle; self.pause = pause; self.zoom = zoom; self.recipeItem = recipeItem
        self.directorComponent = directorComponent
        self.cameraMotion = cameraMotion
        self.screenMotion3D = screenMotion3D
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
        directorComponent = try c.decodeIfPresent(SRECMotionComponentPayload.self, forKey: .directorComponent)
        cameraMotion = try c.decodeIfPresent(CameraMotionClip.self, forKey: .cameraMotion)
        screenMotion3D = try c.decodeIfPresent(ScreenMotionClip.self, forKey: .screenMotion3D)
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
        try c.encodeIfPresent(directorComponent, forKey: .directorComponent)
        try c.encodeIfPresent(cameraMotion, forKey: .cameraMotion)
        try c.encodeIfPresent(screenMotion3D, forKey: .screenMotion3D)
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
    /// The content mode is optional for backward compatibility with drafts
    /// created before the unified orchestration contract existed.
    var contentMode: SRECContentMode? = .tutorial
    var artStyle: SRECMotionArtStyle? = .pureAir
    var brandProfileID: String? = BrandIdentityProfile.cleanNoneID
    var enableMicroSFX: Bool? = true
    var prompt: String
    var duration: Double
    var narration: [SOPCCardNarration]
    var items: [AutoOrganizePlanItem]
    var captions: [SubtitleCue]
    var basis: String
    var semanticSource: String
    var orchestration: SRECContentOrchestrationPlan? = nil

    var selectedDirectorItems: [AutoOrganizePlanItem] {
        items.filter { $0.selected && $0.directorComponent != nil }.sorted { $0.start < $1.start }
    }

    var selectedLegacyRecipeItems: [TutorialRecipeItem] {
        items.compactMap { item in
            guard item.selected, item.directorComponent == nil, var recipe = item.recipeItem else { return nil }
            recipe.title = item.title
            recipe.detail = item.detail
            recipe.isSelected = true
            return recipe
        }
    }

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
        let raw = items.compactMap { $0.selected ? $0.pause : nil }.sorted { $0.start < $1.start }
        var merged: [MediaTimeRange] = []
        for r in raw {
            if let last = merged.last, r.start <= last.end + 0.02 {
                if let combined = MediaTimeRange(start: last.start, duration: max(last.end, r.end) - last.start) {
                    merged[merged.count - 1] = combined
                }
            } else {
                merged.append(r)
            }
        }
        return merged
    }

    var selectedZooms: [ZoomAnimationClip] {
        items.compactMap { $0.selected ? $0.zoom : nil }
    }

    var selectedCameraMotions: [CameraMotionClip] {
        items.compactMap { $0.selected ? $0.cameraMotion : nil }
    }

    var selectedScreenMotions3D: [ScreenMotionClip] {
        items.compactMap { $0.selected ? $0.screenMotion3D : nil }
    }

    mutating func refreshDirectorStyling(artStyle: SRECMotionArtStyle, brand: BrandIdentityProfile) {
        self.artStyle = artStyle
        self.brandProfileID = brand.id
        let accent = brand.showsSignature ? brand.accentHex : artStyle.tokens.defaultAccent
        for idx in items.indices {
            guard var comp = items[idx].directorComponent else { continue }
            comp.artStyle = artStyle
            comp.title = items[idx].title
            comp.detail = items[idx].detail
            comp.brandName = brand.showsSignature ? brand.name : ""
            comp.brandSubtitle = brand.subtitle
            comp.brandLogoDataURI = brand.logoDataURI
            comp.accentHex = accent
            items[idx].directorComponent = comp
        }
    }

    /// Keeps `orchestration.visuals` synchronized with user checkbox/title edits on `items`
    /// so `SRECOrchestrationQualityAudit` preflight checks reflect live user selections.
    mutating func synchronizeOrchestrationVisuals() {
        guard var orch = orchestration else { return }
        orch.visuals = items.map { item in
            let intent: SRECVisualIntent = switch item.section {
            case .hook, .problem: .chapterCard
            case .demo, .benefits, .architecture: .callout
            case .callToAction: .outro
            case .lowerThird: .lowerThird
            case .chapters: .chapterCard
            case .steps: .stepLabel
            case .captions: .caption
            case .pauses, .retakes: .audioDuck
            case .motion, .cameraChoreography: .zoom
            case .outro: .outro
            }
            return SRECVisualPlanItem(
                intent: intent,
                start: item.start,
                duration: item.duration,
                title: item.title,
                evidenceIDs: item.evidenceIDs,
                confidence: item.confidence,
                selected: item.selected
            )
        }
        orchestration = orch
    }
}

enum AutoOrganizePlanner {
    @MainActor
    static func makePlan(style: AutoOrganizeStyle, prompt: String, language: String,
                         mode: SRECContentMode = .tutorial,
                         artStyle: SRECMotionArtStyle = .pureAir,
                         brandProfile: BrandIdentityProfile = .cleanNone,
                         enableMicroSFX: Bool = true,
                         store: EditorStore, media: EditorMediaSession, package: URL,
                         progress: @escaping @MainActor @Sendable (String) -> Void) async throws -> AutoOrganizePlan {
        guard let prepared = media.prepared else {
            throw SOPCComparisonError(appLocalized("录制素材尚在准备，请稍后再试。"))
        }
        let skill = SRECContentSkillRegistry.skill(for: mode)
        let promptSnapshot = SRECOrchestrationPromptSettings.snapshot(for: mode, userPrompt: prompt)
        let project = store.project
        let evidence = try await TutorialRecipeNarration.read(project: project, media: prepared,
            language: language, recovery: appLocalized("请在字幕面板确认录音语言和原声音量。"), onProgress: progress)
        try Task.checkCancellation()
        progress(appLocalized("正在安排章节、停顿和运镜…"))
        let occupied = TutorialRecipePlanner.occupied(in: project.timeline)
        let modeDirection = [
            promptSnapshot.mergedPrompt,
            "呈现方向：\(style.directive(for: mode))"
        ].joined(separator: "\n")
        let fallbackRecipeItems = try TutorialRecipePlanner.plan(recipe: style.recipe,
            prompt: modeDirection,
            narration: evidence.cues, duration: prepared.outputDuration, occupied: occupied)
        let pointerEvents = media.pointerEventsBySource.values.flatMap { $0 }
            .sorted { $0.time < $1.time }
        progress(appLocalized("正在用本机视觉引擎识别屏幕按钮与焦点…"))
        let visualClicks = await SRECDirectorVisionAnalyzer.analyzeClickedControls(
            project: project,
            media: prepared,
            pointerEvents: pointerEvents
        )
        progress(appLocalized("正在让本机 AI 理解教程结构…"))
        let semantic = evidence.cues.isEmpty ? nil : await AutoOrganizeSemanticAI.suggest(.init(
            duration: prepared.outputDuration, prompt: prompt, mode: mode, style: style,
            promptSnapshot: promptSnapshot, narration: evidence.cues,
            occupied: occupied, pointerEvents: pointerEvents, visualClicks: visualClicks))
        let validEvidenceIDs = Set(evidence.cues.indices.map { "cue-\($0 + 1)" }
            + pointerEvents.indices.map { "pointer-\($0 + 1)" }
            + visualClicks.map(\.id))
        let presentationItems = semantic.map {
            AutoOrganizeSemanticAI.presentationItems(from: $0, mode: mode,
                                                     duration: prepared.outputDuration,
                                                     occupied: occupied,
                                                     validEvidenceIDs: validEvidenceIDs)
        } ?? []
        let recipeItems: [TutorialRecipeItem]
        if mode == .tutorial {
            recipeItems = semantic.map {
                AutoOrganizeSemanticAI.recipeItems(from: $0, duration: prepared.outputDuration,
                                                   narration: evidence.cues, occupied: occupied,
                                                   fallback: fallbackRecipeItems,
                                                   validEvidenceIDs: validEvidenceIDs)
            } ?? fallbackRecipeItems
        } else if presentationItems.isEmpty {
            // Keep the product usable when the model is unavailable or returns
            // no recognized intent. The local planner remains the safe fallback.
            recipeItems = fallbackRecipeItems
        } else {
            recipeItems = []
        }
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
        let retakeProposals = RetakeAndFillerDetector.analyze(
            narration: evidence.cues,
            pointerEvents: pointerEvents,
            duration: prepared.outputDuration
        )
        let retakeItems = retakeProposals.map { proposal in
            let labelTitle = proposal.kind == .retake
                ? String(format: appLocalized("消隐重说口误（%.1f 秒）"), proposal.cutRange.duration)
                : String(format: appLocalized("清理语气水词「%@」"), proposal.removedText)
            let detailText = proposal.kind == .retake
                ? String(format: appLocalized("剔除废遍「%@」，保留流畅遍「%@」"), proposal.removedText, proposal.keptText)
                : appLocalized("孤立停顿语气词，剪后自动保留呼吸余量与跳剪掩蔽")
            return AutoOrganizePlanItem(
                id: proposal.id,
                section: .retakes,
                start: proposal.cutRange.start,
                title: labelTitle,
                detail: detailText,
                evidence: proposal.removedText,
                selected: true,
                duration: proposal.cutRange.duration,
                confidence: proposal.confidence,
                pause: proposal.cutRange
            )
        }
        let pauseReview = try? await NarrationPauseReview.analyze(project: project, media: prepared)
        let pauseItems = (pauseReview?.candidates ?? []).filter { candidate in
            guard !candidate.preserve else { return false }
            return !retakeProposals.contains {
                candidate.cut.start < $0.cutRange.end && $0.cutRange.start < candidate.cut.end
            }
        }.map { candidate in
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
        func evidenceIDs(for clip: ZoomAnimationClip) -> [String] {
            let cueIDs = evidence.cues.enumerated().compactMap { index, cue in
                cue.end >= clip.startTime && cue.start <= clip.endTime ? "cue-\(index + 1)" : nil
            }
            let pointerIDs = pointerEvents.enumerated().compactMap { index, event in
                event.time >= clip.startTime && event.time <= clip.endTime ? "pointer-\(index + 1)" : nil
            }
            return Array((cueIDs + pointerIDs).prefix(4))
        }
        let motionItems = motionCandidates.map { clip in
            let ids = evidenceIDs(for: clip)
            return AutoOrganizePlanItem(id: clip.id, section: .motion, start: clip.startTime,
                title: appLocalized("聚焦操作位置"), detail: semantic == nil && pointerEvents.isEmpty
                    ? appLocalized("根据讲解中的操作动词安排轻微放大")
                    : appLocalized("根据讲解、点击和指针活动安排轻微放大"),
                evidence: ids.isEmpty
                    ? appLocalized("根据讲解中的操作动词安排轻微放大")
                    : appLocalized("依据对应讲解和指针活动安排"), selected: true, duration: clip.duration,
                confidence: ids.isEmpty ? 0.58 : 0.78,
                evidenceIDs: ids, subtitle: nil,
                pause: nil, zoom: clip, recipeItem: nil)
        }
        let rawVisualItems = recipeItems.map(AutoOrganizePlanItem.recipe) + presentationItems
        var sectionCounters: [AutoOrganizeSection: Int] = [:]
        let accent = brandProfile.showsSignature ? brandProfile.accentHex : artStyle.tokens.defaultAccent
        let enrichedVisualItems: [AutoOrganizePlanItem] = rawVisualItems.map { rawItem in
            var item = rawItem
            let ordinal = (sectionCounters[item.section] ?? 0)
            sectionCounters[item.section] = ordinal + 1
            let compKind = MotionDesignSystem.recommendedComponent(
                for: item.section,
                mode: mode,
                title: item.title,
                detail: item.detail,
                indexInSection: ordinal
            )
            let nearbyVision = visualClicks.min {
                abs($0.time - item.start) < abs($1.time - item.start)
            }.flatMap { abs($0.time - item.start) <= 2.8 ? $0 : nil }
            let nearbyPointer = pointerEvents.min {
                abs($0.time - item.start) < abs($1.time - item.start)
            }
            let fx = nearbyVision?.clickLocation.x
                ?? (nearbyPointer.map { abs($0.time - item.start) <= 2.5 ? $0.location.x : 0.56 }) ?? 0.56
            let fy = nearbyVision?.clickLocation.y
                ?? (nearbyPointer.map { abs($0.time - item.start) <= 2.5 ? $0.location.y : 0.46 }) ?? 0.46
            if let nearbyVision {
                if !item.evidenceIDs.contains(nearbyVision.id) {
                    item.evidenceIDs.append(nearbyVision.id)
                }
                if item.detail.isEmpty {
                    item.detail = String(format: appLocalized("界面焦点：%@"), nearbyVision.recognizedLabel)
                }
            }
            let badge: String = switch compKind {
            case .rollingStep: String(format: "%02d", ordinal + 1)
            case .chapterPill: String(format: "CH.%02d", ordinal + 1)
            case .heroOpener: mode.title
            case .tactileKeycap: "⌘"
            case .spotlightCallout: nearbyVision?.recognizedLabel ?? item.section.title
            case .metricCounter: item.section.title
            default: item.section.title
            }
            let metricMatch: String = {
                let text = item.title + " " + item.detail
                if let range = text.range(of: #"[0-9]+(?:\.[0-9]+)?\s*(?:%|倍|x|X|ms|秒|fps|FPS)"#, options: .regularExpression) {
                    return String(text[range])
                }
                return item.title
            }()
            let compDuration = min(compKind.defaultDuration, max(1.2, prepared.outputDuration - item.start))
            item.duration = compDuration
            item.directorComponent = SRECMotionComponentPayload(
                kind: compKind,
                artStyle: artStyle,
                badge: badge,
                title: item.title,
                detail: item.detail,
                metricValue: compKind == .metricCounter ? metricMatch : "",
                secondaryLabel: item.section == .problem ? appLocalized("原流程痛点") : "",
                focusX: fx,
                focusY: fy,
                brandName: brandProfile.showsSignature ? brandProfile.name : "",
                brandSubtitle: brandProfile.subtitle,
                brandLogoDataURI: brandProfile.logoDataURI,
                accentHex: accent,
                duration: compDuration
            )
            return item
        }

        let camClips = SmartCameraChoreographer.planCameraMotions(
            project: project,
            duration: prepared.outputDuration,
            narration: evidence.cues,
            pointerEvents: pointerEvents,
            existingClips: project.timeline.cameraMotionClips
        )
        let fullCardSpans = enrichedVisualItems
            .filter { $0.selected && ($0.directorComponent?.kind.isFullCanvasMoment == true) }
            .map { OverlayTiming(startTime: $0.start, duration: $0.duration) }
        let hero3DClips = SmartCameraChoreographer.plan3DScreenHighlights(
            visualClicks: visualClicks,
            duration: prepared.outputDuration,
            existing3D: project.timeline.screenMotionClips,
            occupiedOverlays: occupied + fullCardSpans,
            maxCount: style == .concise ? 1 : 2
        )
        let choreographyItems: [AutoOrganizePlanItem] = camClips.map { clip in
            let isEnlarge = clip.target.size > project.camera.size * 1.12
            return AutoOrganizePlanItem(
                id: clip.id,
                section: .cameraChoreography,
                start: clip.timing.startTime,
                title: isEnlarge ? appLocalized("纯口播段柔和放大讲者画幅") : appLocalized("真人头像弹簧让路（避开鼠标点击）"),
                detail: isEnlarge ? appLocalized("无屏幕操作期间增强面对面交流感") : appLocalized("检测到指针进入摄像头角落，自动滑向安全象限"),
                evidence: appLocalized("基于指针轨迹与语音区间自动编排"),
                selected: true,
                duration: clip.timing.duration,
                confidence: 0.86,
                cameraMotion: clip
            )
        } + hero3DClips.map { clip in
            let matchedVision = visualClicks.min { abs($0.time - clip.timing.startTime) < abs($1.time - clip.timing.startTime) }
            return AutoOrganizePlanItem(
                id: clip.id,
                section: .cameraChoreography,
                start: clip.timing.startTime,
                title: appLocalized("3D 微倾聚光特写镜头"),
                detail: matchedVision.map { String(format: appLocalized("聚焦界面按钮「%@」并柔化周边背景"), $0.recognizedLabel) }
                    ?? appLocalized("空间透视微倾 + 光学景深暗角聚焦"),
                evidence: matchedVision?.recognizedLabel ?? "",
                selected: true,
                duration: clip.timing.duration,
                confidence: 0.84,
                evidenceIDs: matchedVision.map { [$0.id] } ?? [],
                screenMotion3D: clip
            )
        }

        let sidecarShortcuts = KeystrokeSidecarRecorder.load(in: package)
        let keycapSidecarItems: [AutoOrganizePlanItem] = sidecarShortcuts.prefix(8).compactMap { sc in
            guard sc.time >= 0, sc.time < prepared.outputDuration - 0.5 else { return nil }
            let dur = min(2.2, max(1.0, prepared.outputDuration - sc.time))
            let accentHex = brandProfile.showsSignature ? brandProfile.accentHex : artStyle.tokens.defaultAccent
            return AutoOrganizePlanItem(
                id: sc.id,
                section: .steps,
                start: sc.time,
                title: String(format: appLocalized("按键操作：%@"), sc.displayShortcut),
                detail: appLocalized("来自录制快捷键侧车，自动生成 3D 按压键帽与微音效"),
                evidence: sc.displayShortcut,
                selected: true,
                duration: dur,
                confidence: 0.92,
                directorComponent: SRECMotionComponentPayload(
                    kind: .tactileKeycap,
                    artStyle: artStyle,
                    badge: sc.displayShortcut,
                    title: appLocalized("快捷键操作"),
                    accentHex: accentHex,
                    duration: dur
                )
            )
        }

        let items = enrichedVisualItems + keycapSidecarItems + captionItems + retakeItems + pauseItems + motionItems + choreographyItems
        guard !items.isEmpty || !captions.isEmpty else {
            throw SOPCComparisonError(appLocalized("没有找到可整理的讲解，请检查录音声音或先生成字幕。"))
        }
        let basis = (try? TutorialRecipeWorkspace.basis(project: project, package: package,
            duration: prepared.outputDuration)) ?? ""
        let brief = SRECContentBrief(mode: mode, prompt: prompt, language: language,
                                     preserveNaturalPauses: true,
                                     maximumMotionCount: skill.maximumMotionCount,
                                     skillID: skill.id,
                                     promptRevision: promptSnapshot.revision,
                                     promptDigest: promptSnapshot.digest)
        let evidenceGraph = evidence.cues.enumerated().map { index, cue in
            SRECEvidence(id: "cue-\(index + 1)", kind: .narration, start: cue.start,
                         duration: max(0.01, cue.end - cue.start), text: cue.text,
                         confidence: 0.9, source: "local-transcription")
        } + pointerEvents.enumerated().map { index, event in
            SRECEvidence(id: "pointer-\(index + 1)", kind: .pointer, start: event.time,
                         duration: 0.1, confidence: 0.85, source: "pointer-track",
                         metadata: ["kind": event.kind.rawValue,
                                    "x": String(event.location.x),
                                    "y": String(event.location.y)])
        } + visualClicks.map { hit in
            SRECEvidence(id: hit.id, kind: .scene, start: hit.time,
                         duration: 0.25, text: hit.recognizedLabel,
                         confidence: hit.confidence, source: "apple-vision-ocr",
                         metadata: ["x": String(hit.clickLocation.x), "y": String(hit.clickLocation.y)])
        }
        let beats = enrichedVisualItems.map { item in
            let kind: SRECBeatKind = switch item.section {
                case .hook: .hook
                case .problem: .problem
                case .demo: .demo
                case .benefits: .benefit
                case .architecture: .context
                case .callToAction, .outro: .outro
                case .lowerThird, .chapters: .context
                case .steps: .step
                default: .step
            }
            return SRECBeat(kind: kind, start: item.start, duration: item.duration, title: item.title,
                     summary: item.detail, evidenceIDs: item.evidenceIDs,
                     confidence: item.confidence, selected: item.selected)
        }
        let visuals = items.map { item in
            let intent: SRECVisualIntent = switch item.section {
                case .hook, .problem: .chapterCard
                case .demo, .benefits, .architecture: .callout
                case .callToAction: .outro
                case .lowerThird: .lowerThird
                case .chapters: .chapterCard
                case .steps: .stepLabel
                case .captions: .caption
                case .pauses, .retakes: .audioDuck
                case .motion, .cameraChoreography: .zoom
                case .outro: .outro
            }
            return SRECVisualPlanItem(intent: intent, start: item.start, duration: item.duration, title: item.title,
                                evidenceIDs: item.evidenceIDs, confidence: item.confidence,
                                selected: item.selected)
        }
        let orchestration = SRECContentOrchestrationPlan(brief: brief, evidence: evidenceGraph,
                                                         beats: beats, visuals: visuals,
                                                         render: .init(engine: "native-director-dmhtml",
                                                                       outputs: [SRECOutputVariant(id: "master-16x9", width: 1920, height: 1080)]),
                                                         source: semantic?.source ?? "local-fallback")
        return AutoOrganizePlan(style: style, contentMode: mode, artStyle: artStyle,
            brandProfileID: brandProfile.id, enableMicroSFX: enableMicroSFX,
            prompt: prompt, duration: prepared.outputDuration,
            narration: evidence.cues, items: items, captions: captions, basis: basis,
            semanticSource: semantic?.source ?? appLocalized("本机规则规划（AI 不可用时的保底）"),
            orchestration: orchestration)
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
    @AppStorage("srec.director.artStyle") private var persistedArtStyleRaw = SRECMotionArtStyle.pureAir.rawValue
    @AppStorage("srec.director.microSFX") private var enableMicroSFX = true
    @ObservedObject private var brandStore = BrandIdentityStore.shared
    @State private var style: AutoOrganizeStyle = .sopcWalkthrough
    @State private var contentMode: SRECContentMode = .tutorial
    @State private var artStyle: SRECMotionArtStyle = .pureAir
    @State private var prompt = SRECOrchestrationPromptSettings.defaultUserPrompt(for: .tutorial)
    @State private var plan: AutoOrganizePlan?
    @State private var status = ""
    @State private var error = ""
    @State private var working = false
    @State private var applying = false
    @State private var generation = UUID()
    @State private var applied = false
    @State private var draftRecord: AutoOrganizeDraftStore.Record?
    @State private var draftToken: UUID?
    @State private var evidenceTrace: AutoOrganizeEvidenceTrace?

    private var groupedSections: [(AutoOrganizeSection, [AutoOrganizePlanItem])] {
        guard let plan else { return [] }
        return AutoOrganizeSection.allCases.compactMap { section in
            let rows = plan.items.filter { $0.section == section }
            return rows.isEmpty ? nil : (section, rows)
        }
    }

    private var visibleSections: [AutoOrganizeSection] {
        AutoOrganizeSection.allCases.filter { section in
            plan?.items.contains(where: { $0.section == section }) == true
        }
    }

    private var qualityReport: SRECOrchestrationQualityReport? {
        guard let orchestration = plan?.orchestration else { return nil }
        return SRECOrchestrationQualityAudit.inspect(orchestration)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if plan == nil {
                        setup.transition(.opacity)
                    } else {
                        preview.transition(.opacity)
                    }
                }
                .padding(20)
                .animation(.easeOut(duration: 0.18), value: plan != nil)
            }
            Divider()
            footer
        }
        .frame(minWidth: 660, idealWidth: 740, minHeight: 560, idealHeight: 740)
        .background(EditorTheme.backgroundDeep)
        .onAppear {
            if let saved = SRECMotionArtStyle(rawValue: persistedArtStyleRaw) {
                artStyle = saved
            }
        }
        .onChange(of: brandStore.selectedProfileID) { _, _ in
            guard var current = plan else { return }
            current.refreshDirectorStyling(artStyle: artStyle, brand: brandStore.selectedProfile)
            plan = current
            persist(current)
        }
        .task(id: package) { await loadDraft() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "wand.and.stars").font(.system(size: 18, weight: .semibold))
                .foregroundStyle(EditorTheme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(appLocalized("自动编排这段内容")).font(.title3.weight(.semibold))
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
                                    draftRecord.plan.style.title(for: draftRecord.plan.contentMode ?? .tutorial),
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
            Text(appLocalized("内容类型")).font(.headline)
            modeChooser
            Text(contentMode.description).font(.caption).foregroundStyle(.secondary)
            Text(appLocalized("视觉审美套系（6 套内置风格）")).font(.headline)
            artStyleChooser
            Text(artStyle.summary).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 16) {
                BrandIdentityPickerBar(brandStore: brandStore)
                Spacer()
                Toggle(appLocalized("配套微音效（轻风声 / 按键声）"), isOn: $enableMicroSFX)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.caption)
            }
            Text(appLocalized("叙事节奏密度")).font(.headline)
            styleChooser
            Text(style.description(for: contentMode)).font(.caption).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 7) {
                Text(appLocalized("整体要求")).font(.headline)
                TextField(appLocalized("例如：突出快捷键，少用片头，保持节奏紧凑"), text: $prompt, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(2...4)
                    .accessibilityIdentifier("auto-organize.prompt")
            }
            VStack(alignment: .leading, spacing: 7) {
                Label(appLocalized("SREC 会根据讲解找位置并生成一份可修改的方案"), systemImage: "sparkles")
                    .font(.subheadline)
            Text(appLocalized("章节、步骤标签、字幕、停顿、运镜和片尾会先列在方案里。插件在后台按需调用。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if working { ProgressView(status).controlSize(.small) }
            if !error.isEmpty { errorView }
        }
    }

    private var modeChooser: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(SRECContentMode.allCases) { mode in
                Button {
                    let oldDefault = SRECOrchestrationPromptSettings.defaultUserPrompt(for: contentMode)
                    contentMode = mode
                    if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || prompt == oldDefault {
                        prompt = SRECOrchestrationPromptSettings.defaultUserPrompt(for: mode)
                    }
                } label: {
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: symbol(for: mode))
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 20)
                            .foregroundStyle(mode == contentMode ? EditorTheme.accent : EditorTheme.secondaryText)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(mode.title).font(.subheadline.weight(.semibold))
                            Text(mode.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, minHeight: 67, alignment: .leading)
                    .background(mode == contentMode ? EditorTheme.accent.opacity(0.10) : Color.primary.opacity(0.035),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(mode == contentMode ? EditorTheme.accent.opacity(0.65) : Color.primary.opacity(0.08), lineWidth: mode == contentMode ? 1.5 : 1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.title)
                .accessibilityValue(mode == contentMode ? appLocalized("已选择") : "")
                .accessibilityAddTraits(mode == contentMode ? .isSelected : [])
            }
        }
    }

    private var artStyleChooser: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(SRECMotionArtStyle.allCases) { candidate in
                let accentHex = HexColor(candidate.tokens.defaultAccent) ?? HexColor(rgb24: 0x60A5FA)
                let c = accentHex.components
                Button {
                    artStyle = candidate
                    persistedArtStyleRaw = candidate.rawValue
                    if var current = plan {
                        current.refreshDirectorStyling(artStyle: candidate, brand: brandStore.selectedProfile)
                        plan = current
                        persist(current)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color(red: c.red, green: c.green, blue: c.blue))
                                .frame(width: 8, height: 8)
                            Text(candidate.title).font(.subheadline.weight(.semibold))
                            Spacer(minLength: 2)
                            Text(candidate.badgeTag)
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                        }
                        Text(candidate.summary)
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                    .background(candidate == artStyle ? EditorTheme.accent.opacity(0.11) : Color.primary.opacity(0.035),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(candidate == artStyle ? EditorTheme.accent.opacity(0.70) : Color.primary.opacity(0.08), lineWidth: candidate == artStyle ? 1.5 : 1)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var styleChooser: some View {
        HStack(spacing: 10) {
            ForEach(AutoOrganizeStyle.allCases) { candidate in
                Button {
                    style = candidate
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(candidate.title(for: contentMode)).font(.subheadline.weight(.semibold))
                        Text(candidate.description(for: contentMode)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                    .background(candidate == style ? EditorTheme.accent.opacity(0.10) : Color.primary.opacity(0.035),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(candidate == style ? EditorTheme.accent.opacity(0.65) : Color.primary.opacity(0.08), lineWidth: candidate == style ? 1.5 : 1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(candidate.title(for: contentMode))
                .accessibilityValue(candidate == style ? appLocalized("已选择") : "")
                .accessibilityAddTraits(candidate == style ? .isSelected : [])
            }
        }
    }

    private func symbol(for mode: SRECContentMode) -> String {
        switch mode {
        case .tutorial: return "book.pages"
        case .productIntroduction: return "sparkles.rectangle.stack"
        case .projectIntroduction: return "square.stack.3d.up"
        case .talkingHead: return "person.wave.2"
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
                Menu {
                    ForEach(SRECMotionArtStyle.allCases) { candidate in
                        Button {
                            artStyle = candidate
                            persistedArtStyleRaw = candidate.rawValue
                            if var current = plan {
                                current.refreshDirectorStyling(artStyle: candidate, brand: brandStore.selectedProfile)
                                plan = current
                                persist(current)
                            }
                        } label: {
                            if candidate == artStyle {
                                Label("\(candidate.title) · \(candidate.badgeTag)", systemImage: "checkmark")
                            } else {
                                Text("\(candidate.title) · \(candidate.badgeTag)")
                            }
                        }
                    }
                } label: {
                    Label(artStyle.title, systemImage: "paintpalette")
                }
                Button(appLocalized("重新生成")) { generate() }.disabled(working || applying)
            }
            HStack(spacing: 14) {
                BrandIdentityPickerBar(brandStore: brandStore)
                Spacer()
                Toggle(appLocalized("配套微音效"), isOn: $enableMicroSFX)
                    .toggleStyle(.switch).controlSize(.small).font(.caption)
            }
            if let qualityReport {
                AutoOrganizeQualityBanner(report: qualityReport)
            }
            ForEach(visibleSections) { section in
                let rows = plan?.items.filter { $0.section == section } ?? []
                sectionView(section, rows: rows)
            }
            if visibleSections.count < AutoOrganizeSection.allCases.count {
                Label(appLocalized("没有候选的包装类型已隐藏，避免干扰预览。"), systemImage: "line.3.horizontal.decrease.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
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
                    if let comp = row.directorComponent {
                        Text(comp.kind.title)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(EditorTheme.accent)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(EditorTheme.accent.opacity(0.12), in: Capsule())
                    }
                    if isEditableTitle(row.section) {
                        TextField(appLocalized("标题"), text: Binding(
                            get: { plan?.items.first(where: { $0.id == row.id })?.title ?? row.title },
                            set: { value in update(row.id) {
                                $0.title = value
                                $0.directorComponent?.title = value
                            } }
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
            if let currentPlan = plan {
                let trace = AutoOrganizeEvidenceResolver.trace(for: row, plan: currentPlan)
                Button {
                    evidenceTrace = trace
                } label: {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(EditorTheme.secondaryText)
                }
                .buttonStyle(.plain)
                .help(appLocalized("查看为什么安排和来源证据"))
                .popover(item: $evidenceTrace) { trace in
                    AutoOrganizeEvidenceInspector(trace: trace)
                }
            }
        }
        .padding(.vertical, 6)
        .opacity(row.selected ? 1 : 0.48)
    }

    private var footer: some View {
        HStack {
            if plan != nil {
                Button(appLocalized("改风格与要求")) {
                    withAnimation(.easeOut(duration: 0.18)) {
                        plan = nil
                        applied = false
                        error = ""
                    }
                }
            }
            Spacer()
            if plan == nil {
                Button(appLocalized("生成整理方案"), action: generate)
                    .buttonStyle(.appSheet(.primary, large: true)).disabled(working)
                    .accessibilityIdentifier("auto-organize.generate")
            } else if applied {
                Button(appLocalized("完成并关闭"), action: onDismiss)
                    .buttonStyle(.appSheet(.primary, large: true))
                    .accessibilityIdentifier("auto-organize.done")
            } else {
                Button(appLocalized("一键应用"), action: apply)
                    .buttonStyle(.appSheet(.primary, large: true)).disabled(applying || working || !canApply)
                    .accessibilityIdentifier("auto-organize.apply")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 13)
    }

    private var selectedCount: Int { plan?.items.filter(\.selected).count ?? 0 }
    private var canApply: Bool {
        selectedCount > 0 && (qualityReport?.isReadyToApply ?? true)
    }
    private var summaryText: String {
        guard let plan else { return "" }
        let captions = plan.captions.count
        let selected = plan.items.filter(\.selected).count
        let counts = visibleSections.map { section in
            "\(section.title) \(plan.items.filter { $0.section == section }.count)"
        }.joined(separator: " · ")
        let summary = String(format: appLocalized("%d 个包装片段 · %d 条字幕 · 已选 %d 项"), plan.items.count, captions, selected)
        return counts.isEmpty ? summary : summary + " · " + counts
    }

    private func isEditableTitle(_ section: AutoOrganizeSection) -> Bool {
        switch section {
        case .hook, .problem, .demo, .benefits, .architecture, .callToAction,
             .lowerThird, .chapters, .steps, .outro:
            return true
        case .captions, .retakes, .pauses, .motion, .cameraChoreography:
            return false
        }
    }

    private var errorView: some View {
        Label(error, systemImage: "exclamationmark.triangle")
            .font(.caption).foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func setSelected(_ value: Bool, section: AutoOrganizeSection) {
        guard var plan else { return }
        for index in plan.items.indices where plan.items[index].section == section { plan.items[index].selected = value }
        plan.synchronizeOrchestrationVisuals()
        applied = false
        self.plan = plan
        persist(plan)
    }

    private func update(_ id: UUID, _ change: (inout AutoOrganizePlanItem) -> Void) {
        guard var plan, let index = plan.items.firstIndex(where: { $0.id == id }) else { return }
        change(&plan.items[index])
        plan.synchronizeOrchestrationVisuals()
        applied = false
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
        contentMode = draftRecord.plan.contentMode ?? .tutorial
        if let savedArt = draftRecord.plan.artStyle {
            artStyle = savedArt
            persistedArtStyleRaw = savedArt.rawValue
        }
        if let savedBrandID = draftRecord.plan.brandProfileID {
            brandStore.selectedProfileID = savedBrandID
        }
        if let savedSFX = draftRecord.plan.enableMicroSFX {
            enableMicroSFX = savedSFX
        }
        prompt = draftRecord.plan.prompt
        applied = false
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
        let selectedMode = contentMode
        let requestedPrompt = prompt
        let selectedLanguage = language
        let currentPackage = package
        let selectedArtStyle = artStyle
        let selectedBrand = brandStore.selectedProfile
        let useSFX = enableMicroSFX
        working = true
        applied = false
        plan = nil
        error = ""
        status = appLocalized("正在读取讲解和画面…")
        Task { await runGeneration(id: id, style: selectedStyle, mode: selectedMode,
                                   artStyle: selectedArtStyle, brandProfile: selectedBrand,
                                   enableMicroSFX: useSFX, prompt: requestedPrompt,
                                   language: selectedLanguage, package: currentPackage) }
    }

    @MainActor
    private func runGeneration(id: UUID, style: AutoOrganizeStyle, mode: SRECContentMode,
                               artStyle: SRECMotionArtStyle, brandProfile: BrandIdentityProfile,
                               enableMicroSFX: Bool, prompt: String,
                               language: String, package: URL) async {
        do {
            let result = try await AutoOrganizePlanner.makePlan(
                style: style,
                prompt: prompt,
                language: language,
                mode: mode,
                artStyle: artStyle,
                brandProfile: brandProfile,
                enableMicroSFX: enableMicroSFX,
                store: store,
                media: media,
                package: package,
                progress: { stage in
                    if id == generation {
                        status = stage
                    }
                }
            )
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
        if let orchestration = plan.orchestration,
           !SRECOrchestrationQualityAudit.inspect(orchestration).isReadyToApply {
            error = appLocalized("请先处理编排检查中的问题，再应用到时间线。")
            return
        }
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
                if captionsSelected, !plan.captions.isEmpty {
                    timeline.subtitleCues = plan.captions
                    timeline.subtitleStyle = (plan.artStyle ?? artStyle).preferredSubtitleStyle(existing: timeline.subtitleStyle)
                }
                let zooms = plan.selectedZooms
                let existingIDs = Set(timeline.zoomClips.map(\.id))
                timeline.zoomClips.append(contentsOf: zooms.filter { !existingIDs.contains($0.id) })
                let camMotions = plan.selectedCameraMotions
                let existingCamIDs = Set(timeline.cameraMotionClips.map(\.id))
                timeline.cameraMotionClips.append(contentsOf: camMotions.filter { !existingCamIDs.contains($0.id) })
                let screen3D = plan.selectedScreenMotions3D
                let existing3DIDs = Set(timeline.screenMotionClips.map(\.id))
                timeline.screenMotionClips.append(contentsOf: screen3D.filter { !existing3DIDs.contains($0.id) })
                staged.timeline = timeline
                let cuts = plan.selectedPauses
                let directorItems = plan.selectedDirectorItems
                let legacyRecipe = plan.selectedLegacyRecipeItems
                try store.replaceTimeline(with: staged.timeline, actionName: appLocalized("自动整理教程"), discreteUndo: true)
                for item in directorItems {
                    guard var payload = item.directorComponent else { continue }
                    payload.title = item.title
                    payload.detail = item.detail
                    _ = try MotionDesignSystem.insert(
                        payload: payload,
                        in: store,
                        package: package,
                        at: item.start,
                        outputDuration: plan.duration,
                        enableMicroSFX: enableMicroSFX,
                        actionName: appLocalized("自动整理教程")
                    )
                }
                if !legacyRecipe.isEmpty {
                    try await TutorialRecipeApplication.apply(legacyRecipe, in: store, package: package,
                        expectedRevision: store.revision, duration: plan.duration,
                        beforeCommit: { _ in }, validate: {})
                }
                if !cuts.isEmpty {
                    let descending = cuts.sorted { $0.start > $1.start }.map { ($0.start, $0.end) }
                    var result = try TimelineRangeRemoval.apply(descending: descending,
                        to: store.project, durations: prepared.plan.timelineMap.sourceDurations)
                    let camZooms = RetakeAndFillerDetector.jumpCutCamouflageZooms(
                        appliedCutsDescending: result.applied,
                        resultingDuration: result.duration,
                        existingZooms: result.timeline.zoomClips,
                        occupiedOverlays: TutorialRecipePlanner.occupied(in: result.timeline)
                    )
                    if !camZooms.isEmpty {
                        result.timeline.zoomClips.append(contentsOf: camZooms)
                    }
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
