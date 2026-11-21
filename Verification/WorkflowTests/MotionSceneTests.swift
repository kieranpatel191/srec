import RecorderCore
import XCTest
@testable import SRECApp

final class MotionSceneTests: XCTestCase {
    @MainActor
    func testApplyingAndRestoringInOneAppKitEventUndoSeparately() throws {
        let undo = UndoManager()
        let store = EditorStore(document: .init(project: .init()), undoManager: undo)
        var timeline = store.project.timeline
        var clip = VideoClip(timing: .init(startTime: 0, duration: 3), sourcePath: "original.mp4", width: 1, aspect: 0.5625, volume: 0)
        timeline.videoClips = [clip]
        try store.replaceTimeline(with: timeline, actionName: "插入片段", discreteUndo: true)
        clip.sourcePath = "updated.mp4"
        timeline.videoClips = [clip]
        try store.replaceTimeline(with: timeline, actionName: "修改动效片段", discreteUndo: true)
        timeline.videoClips[0].sourcePath = "restored.mp4"
        try store.replaceTimeline(with: timeline, actionName: "恢复版本", discreteUndo: true)
        undo.undo()
        XCTAssertEqual(store.project.timeline.videoClips.first?.sourcePath, "updated.mp4")
        undo.undo()
        XCTAssertEqual(store.project.timeline.videoClips.first?.sourcePath, "original.mp4")
    }

    @MainActor
    func testCreateEditRestoreAndUndoKeepOnlyTheSelectedOccurrenceAndItsAssets() async throws {
        let fm = FileManager.default
        let package = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dogscproject")
        defer { try? fm.removeItem(at: package) }
        let runtime = SOPCComparisonRuntime(directory: package.appendingPathComponent("fixture"))
        try fm.createDirectory(at: runtime.directory, withIntermediateDirectories: true)
        try Data().write(to: runtime.directory.appendingPathComponent("gsap.min.js"))
        let sample = runtime.directory.appendingPathComponent("sample.mp4")
        try AudioToneFixture.runFFmpeg(["-f","lavfi","-i","color=s=160x90:r=30:d=3","-c:v","libx264",sample.path])
        try """
        set -eu
        test "$1" = render
        test -f "$2/index.html"
        test -f "$2/assets/brand.png"
        test ! -e "$2/assets/left.jpg"
        /bin/cp "$(/usr/bin/dirname "$0")/sample.mp4" "$3"
        """.write(to: runtime.directory.appendingPathComponent("bridge.sh"), atomically: true, encoding: .utf8)
        let undo = UndoManager()
        let store = EditorStore(document: .init(project: .init()), undoManager: undo)
        let fields = MotionSceneText(title: "章节一", detail: "要点 A & B", brand: "SOPC")
        let id = try await MotionSceneEngine.apply(.create(.chapter, time: 6, duration: 12), text: fields,
                                                   store: store, package: package, runtime: runtime)
        let first = try XCTUnwrap(store.project.timeline.videoClips.first)
        XCTAssertEqual(first.id,id)
        XCTAssertEqual(first.timing.startTime,6)
        XCTAssertEqual(MotionSceneEngine.kind(of: first),.chapter)
        XCTAssertFalse(SOPCComparisonEngine.isCard(first))
        let before = try MotionSceneEngine.load(first.sourcePath, in: package)
        let originalMP4 = try Data(contentsOf: package.appendingPathComponent(first.sourcePath))
        let summaryID = try await MotionSceneEngine.apply(.create(.brandSummary,time: 12,duration: 12), text: fields,
                                                         store: store, package: package, runtime: runtime)
        let summary = try XCTUnwrap(store.project.timeline.videoClips.first { $0.id == summaryID })
        XCTAssertEqual(summary.timing.startTime,8)
        var edited = fields
        edited.title = "<示例> & 剪辑"
        try await MotionSceneEngine.apply(.text(first), text: edited, store: store, package: package, runtime: runtime)
        let second = try XCTUnwrap(store.project.timeline.videoClips.first { $0.id == id })
        XCTAssertEqual(second.timing, first.timing)
        XCTAssertNotEqual(second.sourcePath, first.sourcePath)
        let html = try String(contentsOf: package.appendingPathComponent(second.sourcePath).deletingLastPathComponent().appendingPathComponent("source/index.html"), encoding: .utf8)
        XCTAssertTrue(html.contains("&lt;示例&gt; &amp; 剪辑"))
        XCTAssertEqual(MotionSceneEngine.history(clip: second, package: package).map(\.text.title), [edited.title, fields.title])
        do {
            try await MotionSceneEngine.apply(.text(first), text: edited, store: store, package: package, runtime: runtime)
            XCTFail("Stale render replaced the current revision")
        } catch is SOPCComparisonError {}
        try await MotionSceneEngine.apply(.restore(second,before), text: edited, store: store, package: package, runtime: runtime)
        let third = try XCTUnwrap(store.project.timeline.videoClips.first { $0.id == id })
        XCTAssertEqual(MotionSceneEngine.history(clip: third, package: package).map(\.number), [3,2,1])
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(third.sourcePath)), originalMP4)
        XCTAssertEqual(store.project.timeline.videoClips.last, summary)
        undo.undo()
        XCTAssertEqual(store.project.timeline.videoClips.first?.sourcePath, second.sourcePath)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(first.sourcePath)), originalMP4)
        let locations = try XCTUnwrap(MotionSceneEngine.root(for: second.sourcePath, package: package))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: locations.deletingLastPathComponent().path).count, 3)
    }
}
