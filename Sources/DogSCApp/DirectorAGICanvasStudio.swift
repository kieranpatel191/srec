import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import RecorderCore
import SwiftUI

// MARK: - 1. Smart Vertical Reframer (16:9 -> 9:16 / 3:4 Intelligent Re-Composition)

enum DirectorVerticalTargetPreset: String, CaseIterable, Identifiable, Sendable {
    case portrait9x16
    case social3x4
    case restoreLandscape16x9

    var id: Self { self }

    var title: String {
        switch self {
        case .portrait9x16: return appLocalized("9:16 竖屏短视频（上屏 · 中字 · 下人像）")
        case .social3x4: return appLocalized("3:4 笔记画幅（小红书 / 紧凑竖版）")
        case .restoreLandscape16x9: return appLocalized("恢复 16:9 标准横屏构图")
        }
    }
}

enum SmartVerticalReframer {
    /// Non-destructively reframes a project into a high-aesthetic vertical layout
    /// (upper tracked screen + center-waist kinetic captions + lower Lumina speaker camera)
    /// inside a single `EditorStore` undo transaction.
    @MainActor
    static func apply(
        preset: DirectorVerticalTargetPreset,
        in store: EditorStore,
        pointerEvents: [PointerEventRecord],
        outputDuration: Double
    ) throws {
        var next = store.project
        let hasCamera = (next.media?.camera != nil || next.sources.contains(where: { $0.media.camera != nil }))
            && !next.camera.isHidden

        switch preset {
        case .portrait9x16:
            next.canvas.aspectRatio = .portrait
            next.canvas.padding = 28
            next.canvas.cornerRadius = 22
            next.canvas.contentScale = hasCamera ? 0.96 : 1.0
            next.canvas.contentPosition = NormalizedPoint(x: 0.5, y: hasCamera ? 0.23 : 0.44)
            if hasCamera {
                next.camera.position = NormalizedPoint(x: 0.5, y: 0.80)
                next.camera.size = 0.44
                next.camera.roundness = 0.24
            }
            next.timeline.subtitleStyle.bottomMargin = hasCamera ? 0.43 : 0.16
            next.timeline.subtitleStyle.fontScale = max(next.timeline.subtitleStyle.fontScale, 0.038)
            next.timeline.subtitleStyle.kineticMode = .wordKaraoke
            next.timeline.subtitleStyle.autoAvoidBottomActivity = true

        case .social3x4:
            next.canvas.aspectRatio = .standardPortrait
            next.canvas.padding = 32
            next.canvas.cornerRadius = 20
            next.canvas.contentScale = hasCamera ? 0.95 : 1.0
            next.canvas.contentPosition = NormalizedPoint(x: 0.5, y: hasCamera ? 0.25 : 0.46)
            if hasCamera {
                next.camera.position = NormalizedPoint(x: 0.5, y: 0.81)
                next.camera.size = 0.38
                next.camera.roundness = 0.26
            }
            next.timeline.subtitleStyle.bottomMargin = hasCamera ? 0.41 : 0.14
            next.timeline.subtitleStyle.fontScale = max(next.timeline.subtitleStyle.fontScale, 0.035)
            next.timeline.subtitleStyle.kineticMode = .accentPill

        case .restoreLandscape16x9:
            next.canvas.aspectRatio = .landscape
            next.canvas.padding = 80
            next.canvas.contentScale = 1.0
            next.canvas.contentPosition = NormalizedPoint(x: 0.5, y: 0.5)
            if hasCamera {
                next.camera.position = NormalizedPoint(x: 0.86, y: 0.82)
                next.camera.size = 0.28
                next.camera.roundness = 0.5
            }
            next.timeline.subtitleStyle.bottomMargin = 0.06
            next.timeline.subtitleStyle.fontScale = 0.032
        }

        // For vertical presets, synthesize horizontal-pan follow zooms on click clusters if none exist yet
        if preset != .restoreLandscape16x9, next.timeline.zoomClips.isEmpty, outputDuration >= 2.0 {
            let followZooms = buildVerticalFollowZooms(pointerEvents: pointerEvents, duration: outputDuration)
            next.timeline.zoomClips.append(contentsOf: followZooms)
        }

        try store.replaceProject(with: next, actionName: preset.title)
    }

    static func buildVerticalFollowZooms(
        pointerEvents: [PointerEventRecord],
        duration: Double
    ) -> [ZoomAnimationClip] {
        let clicks = pointerEvents.filter { $0.kind == .leftClick || $0.kind == .rightClick }
        guard !clicks.isEmpty else { return [] }
        var clips: [ZoomAnimationClip] = []
        for click in clicks {
            let start = max(0, click.time - 0.35)
            let end = min(duration, click.time + 2.4)
            guard end - start >= 1.2 else { continue }
            if let last = clips.last, start < last.endTime + 0.3 { continue }
            clips.append(
                ZoomAnimationClip(
                    startTime: start,
                    endTime: end,
                    scale: 1.56,
                    focus: click.location.constrained(to: 0),
                    origin: .automatic,
                    easing: .spring,
                    enterDuration: 0.45,
                    exitDuration: 0.50
                )
            )
            if clips.count >= 10 { break }
        }
        return clips
    }
}

// MARK: - 2. Transcript Strike-to-Cut Paper Editor (划词即剪视频)

enum TranscriptStrikeCutEngine {
    /// Removes user-struck subtitle/transcript intervals from the timeline in reverse
    /// chronological order and adds subtle jump-cut framing camouflage in one undoable batch.
    @MainActor
    static func applyStruckCues(
        struckIDs: Set<UUID>,
        allCues: [SubtitleCue],
        in store: EditorStore,
        sourceDurations: [UUID: Double]
    ) throws -> (removedCount: Int, removedSeconds: Double) {
        let targets = allCues
            .filter { struckIDs.contains($0.id) }
            .map { ($0.timing.startTime, $0.timing.endTime) }
            .filter { $0.1 > $0.0 + 0.08 }
            .sorted { $0.0 < $1.0 }
        guard !targets.isEmpty else { return (0, 0) }

        // Coalesce adjacent/overlapping struck spans
        var merged: [(Double, Double)] = []
        for span in targets {
            if let last = merged.last, span.0 <= last.1 + 0.04 {
                merged[merged.count - 1] = (last.0, max(last.1, span.1))
            } else {
                merged.append(span)
            }
        }

        let descending = merged.sorted { $0.0 > $1.0 }
        store.beginUndoBatch()
        defer { store.endUndoBatch(actionName: appLocalized("文稿划词剪片")) }

        var removal = try TimelineRangeRemoval.apply(
            descending: descending,
            to: store.project,
            durations: sourceDurations
        )
        let camouflage = RetakeAndFillerDetector.jumpCutCamouflageZooms(
            appliedCutsDescending: removal.applied,
            resultingDuration: removal.duration,
            existingZooms: removal.timeline.zoomClips,
            occupiedOverlays: TutorialRecipePlanner.occupied(in: removal.timeline)
        )
        if !camouflage.isEmpty {
            removal.timeline.zoomClips.append(contentsOf: camouflage)
        }
        try store.replaceTimeline(with: removal.timeline, actionName: appLocalized("文稿划词剪片"), discreteUndo: true)
        return (removal.count, removal.removed)
    }
}

struct TranscriptStrikeEditorSheet: View {
    @ObservedObject var store: EditorStore
    @ObservedObject var media: EditorMediaSession
    let playback: EditorPlaybackController
    @Environment(\.dismiss) private var dismiss

    @State private var struckIDs: Set<UUID> = []
    @State private var errorMessage = ""

    private var cues: [SubtitleCue] {
        store.project.timeline.subtitleCues.sorted { $0.timing.startTime < $1.timing.startTime }
    }

    private var totalStruckSeconds: Double {
        cues.filter { struckIDs.contains($0.id) }.reduce(0) { $0 + $1.timing.duration }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "text.redaction")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(EditorTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(appLocalized("逐字文稿划词剪片")).font(.title3.weight(.semibold))
                    Text(appLocalized("像改文档一样划掉废话或重说句，一键无缝收拢时间轴并自动掩蔽跳剪（支持 ⌘Z 一键撤回）。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(appLocalized("关闭")) { dismiss() }
            }
            .padding(18)

            Divider()

            if cues.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "captions.bubble")
                        .font(.system(size: 28)).foregroundStyle(.secondary)
                    Text(appLocalized("当前项目还没有可划选的时间轴文稿"))
                        .font(.headline)
                    Text(appLocalized("请先在字幕栏点击「从原声生成字幕」或使用「AI 自动成片编排」，即可在此处直接划词剪视频。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
            } else {
                HStack {
                    Button(appLocalized("智能标记水词与重说句")) {
                        autoMarkDisfluencies()
                    }
                    .buttonStyle(.bordered)
                    if !struckIDs.isEmpty {
                        Button(appLocalized("清空标记")) {
                            struckIDs.removeAll()
                        }
                        .buttonStyle(.link)
                    }
                    Spacer()
                    Text(String(format: appLocalized("已划掉 %d 句 · 预计精简 %.1f 秒"), struckIDs.count, totalStruckSeconds))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(cues) { cue in
                            let isStruck = struckIDs.contains(cue.id)
                            HStack(spacing: 10) {
                                Button {
                                    playback.seek(to: cue.timing.startTime, pausing: true)
                                } label: {
                                    Text(SubtitleSRTDisplay.time(cue.timing.startTime))
                                        .font(.caption.monospacedDigit())
                                }
                                .buttonStyle(.link)

                                Text(cue.text)
                                    .font(.body)
                                    .strikethrough(isStruck, color: .red)
                                    .foregroundStyle(isStruck ? .secondary : .primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if isStruck { struckIDs.remove(cue.id) }
                                        else { struckIDs.insert(cue.id) }
                                    }

                                Button {
                                    if isStruck { struckIDs.remove(cue.id) }
                                    else { struckIDs.insert(cue.id) }
                                } label: {
                                    Label(
                                        appLocalized(isStruck ? "恢复保留" : "划掉删片"),
                                        systemImage: isStruck ? "arrow.uturn.backward" : "scissors"
                                    )
                                    .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .tint(isStruck ? .secondary : .red)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                isStruck ? Color.red.opacity(0.08) : Color.primary.opacity(0.03),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 14)
                }
            }

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption).foregroundStyle(.red)
                    .padding(.horizontal, 18).padding(.bottom, 6)
            }

            Divider()

            HStack {
                Spacer()
                Button(appLocalized("取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(String(format: appLocalized("一键剪除所划语句（%d）"), struckIDs.count)) {
                    commitCuts()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(struckIDs.isEmpty || media.prepared == nil)
            }
            .padding(16)
        }
        .frame(width: 640, height: 520)
    }

    private func autoMarkDisfluencies() {
        let narration = cues.map { SOPCCardNarration(start: $0.timing.startTime, end: $0.timing.endTime, text: $0.text) }
        let proposals = RetakeAndFillerDetector.analyze(
            narration: narration,
            pointerEvents: [],
            duration: media.outputDuration
        )
        for prop in proposals {
            for cue in cues where cue.timing.startTime < prop.cutRange.end && cue.timing.endTime > prop.cutRange.start {
                struckIDs.insert(cue.id)
            }
        }
    }

    private func commitCuts() {
        guard let durations = media.prepared?.plan.timelineMap.sourceDurations else { return }
        do {
            _ = try TranscriptStrikeCutEngine.applyStruckCues(
                struckIDs: struckIDs,
                allCues: cues,
                in: store,
                sourceDurations: durations
            )
            struckIDs.removeAll()
            dismiss()
        } catch {
            errorMessage = appErrorDescription(error)
        }
    }
}

// MARK: - 3. Canvas Point-to-Edit (`⌘K` Spatial Marquee + Instant A/B Hold Compare)

enum CanvasPointToEditQuickIntent: String, CaseIterable, Identifiable, Sendable {
    case spotlightCallout
    case springZoom
    case perspective3D
    case privacyBlur

    var id: Self { self }

    var title: String {
        switch self {
        case .spotlightCallout: return appLocalized("引线聚光标注")
        case .springZoom: return appLocalized("弹簧聚焦放大")
        case .perspective3D: return appLocalized("3D 景深特写")
        case .privacyBlur: return appLocalized("柔和毛玻璃遮挡")
        }
    }

    var symbol: String {
        switch self {
        case .spotlightCallout: return "scope"
        case .springZoom: return "plus.magnifyingglass"
        case .perspective3D: return "cube.transparent"
        case .privacyBlur: return "eye.slash"
        }
    }
}

enum CanvasPointToEditExecutor {
    /// Routes a natural-language prompt on a drawn canvas marquee either to an instant
    /// deterministic local action (<30ms) or returns `nil` so the caller can forward
    /// the region context to `AgentChatModel`.
    static func inferLocalIntent(from prompt: String) -> CanvasPointToEditQuickIntent? {
        let lower = prompt.lowercased()
        if lower.contains("打码") || lower.contains("模糊") || lower.contains("遮挡") || lower.contains("隐私") || lower.contains("马赛克") || lower.contains("blur") {
            return .privacyBlur
        }
        if lower.contains("3d") || lower.contains("倾斜") || lower.contains("透视") || lower.contains("立体") {
            return .perspective3D
        }
        if lower.contains("标注") || lower.contains("引线") || lower.contains("箭头") || lower.contains("说明") || lower.contains("高亮") || lower.contains("callout") {
            return .spotlightCallout
        }
        if lower.contains("放大") || lower.contains("拉近") || lower.contains("聚焦") || lower.contains("特写") || lower.contains("zoom") {
            return .springZoom
        }
        return nil
    }

    @MainActor
    static func execute(
        intent: CanvasPointToEditQuickIntent,
        region: NormalizedOverlayRect,
        customTitle: String = "",
        at time: Double,
        outputDuration: Double,
        artStyle: SRECMotionArtStyle,
        brand: BrandIdentityProfile,
        enableMicroSFX: Bool,
        in store: EditorStore,
        package: URL?
    ) throws {
        let clamped = region.clamped()
        let center = NormalizedPoint(
            x: clamped.x + clamped.width / 2,
            y: clamped.y + clamped.height / 2
        ).constrained(to: 0)
        let safeStart = min(max(time, 0), max(outputDuration - 0.5, 0))
        let span = min(3.2, max(1.2, outputDuration - safeStart))

        switch intent {
        case .spotlightCallout:
            guard let package else {
                throw SOPCComparisonError(appLocalized("请先保存工程，再插入动态引线标注。"))
            }
            let titleText = customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? appLocalized("重点关注此处操作")
                : customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let accent = brand.showsSignature ? brand.accentHex : artStyle.tokens.defaultAccent
            let payload = SRECMotionComponentPayload(
                kind: .spotlightCallout,
                artStyle: artStyle,
                badge: "FOCUS",
                title: titleText,
                focusX: center.x,
                focusY: center.y,
                accentHex: accent,
                duration: span
            )
            _ = try MotionDesignSystem.insert(
                payload: payload,
                in: store,
                package: package,
                at: safeStart,
                outputDuration: outputDuration,
                enableMicroSFX: enableMicroSFX,
                actionName: appLocalized("画布圈选引线标注")
            )

        case .springZoom:
            let computedScale = min(max(0.72 / max(max(clamped.width, clamped.height), 0.22), 1.28), 2.4)
            var focus = FocusEffect()
            focus.shape = .radial
            focus.target = .animation
            focus.size = max(max(clamped.width, clamped.height) * 1.25, 0.32)
            focus.blur = 0.25
            focus.dimming = 0.16
            var clip = ZoomAnimationClip(
                startTime: safeStart,
                endTime: safeStart + span,
                scale: computedScale,
                focus: center,
                origin: .manual,
                easing: .spring,
                enterDuration: 0.45,
                exitDuration: 0.45
            )
            clip.focusEffect = focus
            var timeline = store.project.timeline
            timeline.zoomClips.append(clip)
            try store.replaceTimeline(with: timeline, actionName: appLocalized("画布圈选聚焦放大"))

        case .perspective3D:
            let tiltY = center.x < 0.5 ? 7.5 : -7.5
            let tiltX = center.y < 0.5 ? -3.5 : 3.5
            var focus = FocusEffect()
            focus.shape = .radial
            focus.target = .animation
            focus.size = 0.45
            focus.blur = 0.28
            focus.dimming = 0.18
            let clip = ScreenMotionClip(
                timing: TransitionTiming(
                    startTime: safeStart,
                    duration: span,
                    leadInDuration: 0.48,
                    easing: .spring,
                    returnDuration: 0.48
                ),
                target: ScreenMotionState(
                    position: center,
                    scale: 1.22,
                    rotationX: tiltX,
                    rotationY: tiltY,
                    rotationZ: 0,
                    perspective: 0.68
                ),
                focusEffect: focus
            )
            var timeline = store.project.timeline
            timeline.screenMotionClips.append(clip)
            try store.replaceTimeline(with: timeline, actionName: appLocalized("画布圈选 3D 特写"))

        case .privacyBlur:
            let mosaic = MosaicClip(
                timing: OverlayTiming(startTime: safeStart, duration: span),
                sourceRect: clamped,
                cornerRadius: 0.10,
                style: .blur,
                intensity: 0.62,
                transitionStyle: .smooth,
                transitionInDuration: 0.25,
                transitionOutDuration: 0.25
            )
            var timeline = store.project.timeline
            timeline.mosaicClips.append(mosaic)
            try store.replaceTimeline(with: timeline, actionName: appLocalized("画布圈选隐私遮挡"))
        }
    }
}

struct EditorCanvasPointToEditOverlay: View {
    @ObservedObject var store: EditorStore
    @ObservedObject var media: EditorMediaSession
    let playback: EditorPlaybackController
    let packageURL: URL?
    let artStyle: SRECMotionArtStyle
    let enableMicroSFX: Bool
    let onForwardToAIChat: (String) -> Void
    let onClose: () -> Void

    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var selectedRegion: NormalizedOverlayRect = NormalizedOverlayRect(x: 0.34, y: 0.32, width: 0.32, height: 0.28)
    @State private var hasCustomMarquee = false
    @State private var promptDraft = ""
    @State private var beforeTimelineSnapshot: ProjectTimeline?
    @GestureState private var isHoldingCompareBefore = false

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = max(geo.size.height, 1)
            let activeRect = currentMarqueeRect(in: geo.size)

            ZStack(alignment: .topLeading) {
                // Interactive spatial marquee capture layer
                Color.black.opacity(0.14)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 4)
                            .onChanged { value in
                                if dragStart == nil { dragStart = value.startLocation }
                                dragCurrent = value.location
                            }
                            .onEnded { value in
                                let s = dragStart ?? value.startLocation
                                let e = value.location
                                let minX = min(s.x, e.x) / w
                                let minY = min(s.y, e.y) / h
                                let rw = max(abs(e.x - s.x) / w, 0.06)
                                let rh = max(abs(e.y - s.y) / h, 0.06)
                                selectedRegion = NormalizedOverlayRect(x: minX, y: minY, width: rw, height: rh).clamped()
                                hasCustomMarquee = true
                                dragStart = nil
                                dragCurrent = nil
                            }
                    )

                // Glowing selection marquee frame
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(EditorTheme.accent, style: StrokeStyle(lineWidth: 2, dash: hasCustomMarquee ? [] : [6, 4]))
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(EditorTheme.accent.opacity(0.08))
                    )
                    .frame(width: activeRect.width, height: activeRect.height)
                    .position(x: activeRect.midX, y: activeRect.midY)
                    .allowsHitTesting(false)

                // Floating AGI Command Palette
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "viewfinder.rectangular")
                            .foregroundStyle(EditorTheme.accent)
                        Text(hasCustomMarquee ? appLocalized("已圈选目标区域 · 选择动作或输入指令") : appLocalized("在画面拖拽圈选目标区域，或直接下达指令"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(EditorTheme.primaryText)
                        Spacer()
                        if beforeTimelineSnapshot != nil {
                            Text(isHoldingCompareBefore ? appLocalized("正在预览修改前") : appLocalized("按住对比修改前"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(isHoldingCompareBefore ? .orange : EditorTheme.accent)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(EditorTheme.controlWell, in: Capsule())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .updating($isHoldingCompareBefore) { _, state, _ in
                                            state = true
                                        }
                                )
                        }
                        Button(action: onClose) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(EditorTheme.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 6) {
                        ForEach(CanvasPointToEditQuickIntent.allCases) { intent in
                            Button {
                                runQuickIntent(intent)
                            } label: {
                                Label(intent.title, systemImage: intent.symbol)
                                    .font(.system(size: 11, weight: .medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(EditorTheme.controlWell, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(EditorTheme.accent)
                        TextField(appLocalized("输入精修指令（如：加引线写『点击导出』，或交给 AI 深度修改）…"), text: $promptDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .onSubmit(submitPrompt)
                        Button(appLocalized("执行")) {
                            submitPrompt()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(promptDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(EditorTheme.controlWell, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .padding(12)
                .frame(width: min(max(w - 28, 360), 560))
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(EditorTheme.panelRaised.opacity(0.96))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(EditorTheme.hairline, lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
                )
                .position(x: w / 2, y: min(max(activeRect.maxY + 68, 76), h - 68))
            }
        }
        .onChange(of: isHoldingCompareBefore) { _, holding in
            guard let before = beforeTimelineSnapshot else { return }
            if holding {
                store.beginInteraction(tool: .select, selection: .canvas)
                store.updateInteraction { $0.timeline = before }
            } else {
                store.cancelInteraction()
            }
        }
        .onDisappear {
            if isHoldingCompareBefore {
                store.cancelInteraction()
            }
        }
    }

    private func currentMarqueeRect(in size: CGSize) -> CGRect {
        if let s = dragStart, let e = dragCurrent {
            return CGRect(
                x: min(s.x, e.x),
                y: min(s.y, e.y),
                width: max(abs(e.x - s.x), 24),
                height: max(abs(e.y - s.y), 24)
            )
        }
        return CGRect(
            x: selectedRegion.x * size.width,
            y: selectedRegion.y * size.height,
            width: selectedRegion.width * size.width,
            height: selectedRegion.height * size.height
        )
    }

    private func runQuickIntent(_ intent: CanvasPointToEditQuickIntent, customTitle: String = "") {
        playback.pause()
        if beforeTimelineSnapshot == nil {
            beforeTimelineSnapshot = store.project.timeline
        }
        do {
            try CanvasPointToEditExecutor.execute(
                intent: intent,
                region: selectedRegion,
                customTitle: customTitle,
                at: playback.outputTime,
                outputDuration: media.outputDuration,
                artStyle: artStyle,
                brand: BrandIdentityStore.shared.selectedProfile,
                enableMicroSFX: enableMicroSFX,
                in: store,
                package: packageURL
            )
        } catch {
            store.reportError?(appErrorDescription(error))
        }
    }

    private func submitPrompt() {
        let trimmed = promptDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let localIntent = CanvasPointToEditExecutor.inferLocalIntent(from: trimmed) {
            runQuickIntent(localIntent, customTitle: trimmed)
            promptDraft = ""
            return
        }
        // Forward spatial coordinates + timestamp directly to AI Agent Chat when connected
        let contextPrompt = String(
            format: "[画布圈选精修 t=%.2fs, 区域 x=%.2f y=%.2f w=%.2f h=%.2f] %@",
            playback.outputTime,
            selectedRegion.x, selectedRegion.y, selectedRegion.width, selectedRegion.height,
            trimmed
        )
        promptDraft = ""
        onForwardToAIChat(contextPrompt)
    }
}
