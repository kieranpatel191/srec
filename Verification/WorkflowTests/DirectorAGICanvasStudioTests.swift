import Foundation
import Testing
@testable import SRECApp
import RecorderCore

@Suite("Director 0.19 AGI Canvas Point-to-Edit, Transcript Strike-Cut & Vertical Reframer Tests")
struct DirectorAGICanvasStudioTests {

    @Test("SmartVerticalReframer transforms 16:9 project into 9:16 and 3:4 with upper screen, center karaoke captions, and lower speaker")
    @MainActor
    func smartVerticalReframerLayouts() throws {
        var initial = RecorderProject()
        initial.media = ProjectMediaManifest(
            screen: ProjectMediaReference(relativePath: "screen.mov"),
            camera: ProjectMediaReference(relativePath: "camera.mov")
        )
        initial.camera.isHidden = false
        let store = EditorStore(document: .init(project: initial))
        let clicks: [PointerEventRecord] = [
            .init(time: 1.5, location: NormalizedPoint(x: 0.22, y: 0.40), kind: .leftClick),
            .init(time: 5.5, location: NormalizedPoint(x: 0.78, y: 0.35), kind: .leftClick),
        ]

        try SmartVerticalReframer.apply(
            preset: .portrait9x16,
            in: store,
            pointerEvents: clicks,
            outputDuration: 10.0
        )
        #expect(store.project.canvas.aspectRatio == .portrait)
        #expect(store.project.canvas.contentPosition.y < 0.30)
        #expect(store.project.camera.position.y > 0.75)
        #expect(store.project.timeline.subtitleStyle.kineticMode == .wordKaraoke)
        #expect(store.project.timeline.subtitleStyle.bottomMargin > 0.38)
        #expect(store.project.timeline.zoomClips.count == 2)

        try SmartVerticalReframer.apply(
            preset: .social3x4,
            in: store,
            pointerEvents: clicks,
            outputDuration: 10.0
        )
        #expect(store.project.canvas.aspectRatio == .standardPortrait)

        try SmartVerticalReframer.apply(
            preset: .restoreLandscape16x9,
            in: store,
            pointerEvents: clicks,
            outputDuration: 10.0
        )
        #expect(store.project.canvas.aspectRatio == .landscape)
        #expect(abs(store.project.canvas.contentPosition.y - 0.5) < 0.01)
    }

    @Test("TranscriptStrikeCutEngine removes struck spoken cues and inserts jump-cut camouflage cleanly")
    @MainActor
    func transcriptStrikeToCutRemovesRanges() throws {
        var project = RecorderProject()
        let srcID = RecordingSource.primaryID
        project.timeline.sourceSequence = .edited([
            RecordingSegment(id: UUID(), sourceStart: 0, sourceDuration: 12.0, sourceID: srcID),
        ])
        let cue1 = SubtitleCue(timing: OverlayTiming(startTime: 0.5, duration: 2.0), text: "第一句保留")
        let cue2 = SubtitleCue(timing: OverlayTiming(startTime: 3.0, duration: 2.0), text: "第二句口误重说需要划掉")
        let cue3 = SubtitleCue(timing: OverlayTiming(startTime: 5.5, duration: 3.0), text: "第三句正常保留")
        project.timeline.subtitleCues = [cue1, cue2, cue3]

        let store = EditorStore(document: .init(project: project))
        let result = try TranscriptStrikeCutEngine.applyStruckCues(
            struckIDs: [cue2.id],
            allCues: [cue1, cue2, cue3],
            in: store,
            sourceDurations: [srcID: 12.0]
        )
        #expect(result.removedCount >= 1)
        #expect(abs(result.removedSeconds - 2.0) < 0.05)
        let newMap = try TimelineMap(sourceSequence: store.project.timeline.sourceSequence, sourceDurations: [srcID: 12.0])
        #expect(abs(newMap.outputDuration - 10.0) < 0.05)
        #expect(store.project.timeline.subtitleCues.count == 2)
        #expect(!store.project.timeline.zoomClips.isEmpty)
    }

    @Test("CanvasPointToEditExecutor routes local spatial intents and applies all 4 precision canvas edits")
    @MainActor
    func canvasPointToEditIntentsAndExecution() throws {
        #expect(CanvasPointToEditExecutor.inferLocalIntent(from: "给这块区域打码模糊") == .privacyBlur)
        #expect(CanvasPointToEditExecutor.inferLocalIntent(from: "来一个 3D 立体倾斜视角") == .perspective3D)
        #expect(CanvasPointToEditExecutor.inferLocalIntent(from: "加个引线标注说明") == .spotlightCallout)
        #expect(CanvasPointToEditExecutor.inferLocalIntent(from: "把这里放大拉近") == .springZoom)
        #expect(CanvasPointToEditExecutor.inferLocalIntent(from: "帮我翻译整片双语字幕并配一段爵士乐") == nil)

        let pkg = FileManager.default.temporaryDirectory.appendingPathComponent("srec-p2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pkg) }

        let store = EditorStore(document: .init(project: RecorderProject()))
        let marquee = NormalizedOverlayRect(x: 0.60, y: 0.20, width: 0.24, height: 0.18)

        for intent in CanvasPointToEditQuickIntent.allCases {
            try CanvasPointToEditExecutor.execute(
                intent: intent,
                region: marquee,
                customTitle: "点击导出成片",
                at: 1.0,
                outputDuration: 10.0,
                artStyle: .cupertinoGlass,
                brand: .cleanNone,
                enableMicroSFX: true,
                in: store,
                package: pkg
            )
        }

        #expect(store.project.timeline.animationClips.count == 1)
        #expect(store.project.timeline.zoomClips.count == 1)
        #expect(store.project.timeline.screenMotionClips.count == 1)
        #expect(store.project.timeline.mosaicClips.count == 1)
    }

    @Test("Timeline track eye bypass disables subtitles, overlay layers, effects, zoom, and audio in FrameScene & programAudioClips without deleting clips, plus batch delete undo")
    @MainActor
    func trackEyeBypassAndBatchDeleteInvariants() throws {
        var project = RecorderProject()
        let timing = OverlayTiming(startTime: 1.0, duration: 4.0)
        project.timeline.subtitleCues = [
            SubtitleCue(id: UUID(), timing: timing, text: "第一条测试字幕"),
            SubtitleCue(id: UUID(), timing: OverlayTiming(startTime: 6.0, duration: 2.0), text: "第二条测试字幕"),
            SubtitleCue(id: UUID(), timing: OverlayTiming(startTime: 9.0, duration: 2.0), text: "第三条测试字幕")
        ]
        var bRoll = VideoClip(timing: timing, sourcePath: "/tmp/broll.mp4")
        bRoll.layerIndex = 0
        bRoll.volume = 1.0
        project.timeline.videoClips = [bRoll]

        var anim = AnimationClip(timing: timing, sourcePath: "/tmp/card.dmhtml")
        anim.layerIndex = 1
        project.timeline.animationClips = [anim]

        project.timeline.mosaicClips = [
            MosaicClip(timing: timing, sourceRect: NormalizedOverlayRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3))
        ]
        project.timeline.zoomClips = [
            ZoomAnimationClip(startTime: 0.5, endTime: 4.5, scale: 1.8, focus: NormalizedPoint(x: 0.5, y: 0.5))
        ]
        var bgm = AudioClip(id: UUID(), timing: timing, sourcePath: "/tmp/bgm.mp3", sourceStart: 0, volume: 0.8, fadeIn: 0, fadeOut: 0, kind: .music)
        bgm.lane = 0
        project.timeline.audioClips = [bgm]

        // 1. All eyes ON: FrameScene renders subtitle, Layer 0 video, Layer 1 animation, mosaic, and zoom
        let enabledPlan = FrameSceneEvaluator.renderPlan(
            project: project,
            presentationTime: 2.0,
            outputDuration: 15.0,
            frameRate: 60,
            canvasSize: CompositionSize(width: 1920, height: 1080),
            sourceAspectRatio: 16.0 / 9.0
        )
        #expect(enabledPlan.scene.subtitle != nil)
        #expect(enabledPlan.scene.videos.count == 1)
        #expect(enabledPlan.scene.animations.count == 1)
        #expect(enabledPlan.scene.screen.mosaics.count == 1)
        #expect(project.timeline.programAudioClips.allSatisfy { !$0.isMuted })

        // 2. Toggle eye OFF on Subtitles, Layer 0 Video (keep Layer 1 Animation ON!), Mosaics, Zoom, and Audio lane 0
        project.timeline.disabledTracks.subtitles = true
        project.timeline.disabledTracks.visualLayers.insert(0)
        project.timeline.disabledTracks.mosaics = true
        project.timeline.disabledTracks.zoom = true
        project.timeline.disabledTracks.audioLanes.insert(0)

        let bypassedPlan = FrameSceneEvaluator.renderPlan(
            project: project,
            presentationTime: 2.0,
            outputDuration: 15.0,
            frameRate: 60,
            canvasSize: CompositionSize(width: 1920, height: 1080),
            sourceAspectRatio: 16.0 / 9.0
        )
        #expect(bypassedPlan.scene.subtitle == nil)
        #expect(bypassedPlan.scene.videos.isEmpty)
        #expect(bypassedPlan.scene.animations.count == 1) // Layer 1 stays visible!
        #expect(bypassedPlan.scene.screen.mosaics.isEmpty)
        // Both audio lane 0 AND disabled Layer 0 video's audio are muted in programAudioClips!
        #expect(project.timeline.programAudioClips.allSatisfy { $0.isMuted })
        // Clips themselves remain safely preserved on the timeline!
        #expect(project.timeline.subtitleCues.count == 3)
        #expect(project.timeline.videoClips.count == 1)

        // 3. Codable round-trip preserves disabledTracks
        let encoded = try JSONEncoder().encode(project.timeline)
        let decoded = try JSONDecoder().decode(ProjectTimeline.self, from: encoded)
        #expect(decoded.disabledTracks == project.timeline.disabledTracks)

        // 4. Batch subtitle deletion & batch media asset removal with single-step Undo
        let undoManager = UndoManager()
        let store = EditorStore(document: .init(project: project), undoManager: undoManager)
        let idsToDelete = Set(project.timeline.subtitleCues.prefix(2).map(\.id))
        let remaining = store.project.timeline.subtitleCues.filter { !idsToDelete.contains($0.id) }
        try store.replaceSubtitles(remaining, actionName: "批量删除字幕")
        #expect(store.project.timeline.subtitleCues.count == 1)

        undoManager.undo()
        #expect(store.project.timeline.subtitleCues.count == 3)
    }
}
