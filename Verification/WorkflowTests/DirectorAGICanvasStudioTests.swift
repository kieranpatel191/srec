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
}
