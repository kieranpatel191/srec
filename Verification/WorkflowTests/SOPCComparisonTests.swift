import Foundation
import RecorderCore
import XCTest
@testable import SRECApp

final class SOPCComparisonTests: XCTestCase {
    /// Moving the renderer behind a test bridge exercises the normal process,
    /// package and editor paths without downloading an engine in swift test.
    @MainActor
    func testReturnSaveReuseAndOpeningTrim() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let library = root.appendingPathComponent("Recipes")
        let tools = root.appendingPathComponent("Runtime")
        try fm.createDirectory(at: tools, withIntermediateDirectories: false)
        let runtime = SOPCComparisonRuntime(directory: tools)
        try Data().write(to: tools.appendingPathComponent("gsap.min.js"))
        let bridge = """
            set -eu
            case "$1" in
              render) test ! -f "$2/fail-render"; /bin/cp "$(/usr/bin/dirname "$0")/test.mp4" "$3";;
              edit) /bin/mkdir -p "$3"; /bin/cp -R "$2" "$3/source"; echo '{"url":"http://127.0.0.1:4173/"}';;
              pull) /bin/cp -R "$2/source" "$3";;
              close) exit 0;;
              *) exit 2;;
            esac
            """
        try bridge.write(to: tools.appendingPathComponent("bridge.sh"), atomically: true, encoding: .utf8)
        try AudioToneFixture.runFFmpeg(["-f","lavfi","-i","color=c=white:s=320x180:r=30:d=4",
                                        "-c:v","libx264",tools.appendingPathComponent("test.mp4").path])
        func tutorial(_ color: String) throws -> (URL, EditorStore) {
            let package = root.appendingPathComponent(color + ".dogscproject")
            try fm.createDirectory(at: package.appendingPathComponent("media"), withIntermediateDirectories: true)
            let reference = ProjectMediaReference(relativePath: "media/screen.mp4")
            try AudioToneFixture.runFFmpeg(["-f","lavfi","-i","color=c=\(color):s=320x180:r=30:d=8",
                                            "-vf","drawbox=color=black:t=fill:enable='gte(t,5)'",
                                            "-c:v","libx264",package.appendingPathComponent(reference.relativePath).path])
            let project = RecorderProject(title: color, media: ProjectMediaManifest(screen: reference))
            return (package, EditorStore(document: ProjectDocument(project: project)))
        }
        let durations = [RecordingSource.primaryID: 8.0]
        let (first, original) = try tutorial("red")
        var recipe = SOPCComparisonRecipe.standard
        recipe.leftTitle = "编辑前 < A"
        recipe.prompt = "用两个真实画面对照，保留原声。"
        let id = try await SOPCComparisonEngine.apply(recipe: recipe, savedRecipe: nil, leftTime: 1, rightTime: 2,
                                                       anchorTime: 3, store: original, package: first,
                                                       durations: durations, runtime: runtime, library: library)
        let before = try XCTUnwrap(original.project.timeline.videoClips.first)
        XCTAssertEqual(before.id, id)
        let originalDir = first.appendingPathComponent(before.sourcePath).deletingLastPathComponent()
        XCTAssertTrue(SOPCComparisonEngine.isCard(before))
        var plainMovie = before
        plainMovie.sourcePath = "media/render.mp4"
        XCTAssertFalse(SOPCComparisonEngine.isCard(plainMovie))
        // Existing 0.3.0 drafts used a per-source directory. Only the named
        // original occurrence may resume it after a split duplicates the path.
        let legacy = SOPCStudioSession(clipID: before.id, sourcePath: before.sourcePath,
                                       url: URL(string: "http://127.0.0.1:1234/")!)
        try JSONEncoder().encode(legacy).write(to: originalDir.appendingPathComponent("studio-session.json"))
        XCTAssertEqual(SOPCComparisonEngine.studioSession(clip: before, package: first), legacy)
        var split = before
        split.id = UUID()
        XCTAssertNil(SOPCComparisonEngine.studioSession(clip: split, package: first))
        let otherSession = try await SOPCComparisonEngine.openInStudio(clip: split, package: first, runtime: runtime)
        XCTAssertEqual(otherSession.clipID, split.id)
        let splitDraft = originalDir.appendingPathComponent("studio-" + split.id.uuidString + "/source/index.html")
        let session = try await SOPCComparisonEngine.openInStudio(clip: before, package: first, runtime: runtime)
        let editedIndex = originalDir.appendingPathComponent("studio/source/index.html")
        let html = try String(contentsOf: editedIndex, encoding: .utf8)
        XCTAssertTrue(html.contains("编辑前 &lt; A"))
        let editedSource = editedIndex.deletingLastPathComponent()
        let editedPrompt = "停两秒让观众看清操作前后的变化。"
        try editedPrompt.write(to: editedSource.appendingPathComponent("Motion.md"), atomically: true, encoding: .utf8)
        try html.replacingOccurrences(of: "#ed4e32", with: "#da6611")
            .replacingOccurrences(of: "编辑前 &lt; A", with: "调整前 &amp; 调整后")
            .write(to: editedIndex, atomically: true, encoding: .utf8)
        XCTAssertEqual(try String(contentsOf: splitDraft, encoding: .utf8), html)
        await SOPCComparisonEngine.closeStudio(otherSession, package: first, runtime: runtime)
        let manifests = editedSource.appendingPathComponent(".hyperframes")
        try fm.createDirectory(at: manifests, withIntermediateDirectories: false)
        for filename in ["studio-motion.json", "video-state.json"] { try Data("{}".utf8).write(to: manifests.appendingPathComponent(filename)) }
        let failRender = editedSource.appendingPathComponent("fail-render")
        try Data().write(to: failRender)
        do {
            try await SOPCComparisonEngine.acceptStudio(session, store: original, package: first, runtime: runtime)
            XCTFail("返回渲染失败时应保留旧版")
        } catch is SOPCComparisonError {}
        XCTAssertEqual(original.project.timeline.videoClips.first, before)
        try fm.removeItem(at: failRender)
        var checks = 0
        do {
            try await SOPCComparisonEngine.acceptStudio(session, store: original, package: first, runtime: runtime) {
                checks += 1
                if checks > 1 { throw CancellationError() }
            }
            XCTFail("切换工程时应停止应用旧会话")
        } catch is CancellationError {}
        XCTAssertEqual(original.project.timeline.videoClips.first, before)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: originalDir.deletingLastPathComponent().path), [originalDir.lastPathComponent])
        try await SOPCComparisonEngine.acceptStudio(session, store: original, package: first, runtime: runtime)
        let updated = try XCTUnwrap(original.project.timeline.videoClips.first)
        XCTAssertEqual(updated.id, before.id)
        XCTAssertEqual(updated.timing, before.timing)
        XCTAssertNotEqual(updated.sourcePath, before.sourcePath)
        XCTAssertTrue(fm.fileExists(atPath: first.appendingPathComponent(before.sourcePath).path))
        let returned = try XCTUnwrap(SOPCComparisonEngine.metadata(clip: updated, package: first))
        XCTAssertEqual(returned.prompt, editedPrompt)
        XCTAssertEqual(returned.leftTitle, "调整前 & 调整后")
        try await verifyInPlaceEditing(updated, project: original.project, package: first,
                                       durations: durations, runtime: runtime)
        let saved = try SOPCComparisonEngine.saveRecipe(clip: updated, package: first, name: "教学对照",
                                                         prompt: returned.prompt, library: library)
        let savedSource = library.appendingPathComponent(saved.id.uuidString).appendingPathComponent("source")
        XCTAssertFalse(fm.fileExists(atPath: savedSource.appendingPathComponent("assets/left.jpg").path))
        XCTAssertFalse(fm.fileExists(atPath: savedSource.appendingPathComponent("assets/right.jpg").path))
        XCTAssertTrue(fm.fileExists(atPath: savedSource.appendingPathComponent(".hyperframes/studio-motion.json").path))
        XCTAssertFalse(fm.fileExists(atPath: savedSource.appendingPathComponent(".hyperframes/video-state.json").path))
        XCTAssertEqual(try SOPCComparisonEngine.recipes(library: library), [saved])
        XCTAssertEqual(try String(contentsOf: savedSource.appendingPathComponent("Motion.md"), encoding: .utf8), returned.prompt)
        let (second, reused) = try tutorial("blue")
        _ = try await SOPCComparisonEngine.apply(recipe: saved, savedRecipe: saved.id, leftTime: 1, rightTime: 2,
                                                  anchorTime: 3, store: reused, package: second, durations: durations,
                                                  runtime: runtime, library: library)
        let repeated = try XCTUnwrap(reused.project.timeline.videoClips.first)
        let source = second.appendingPathComponent(repeated.sourcePath).deletingLastPathComponent().appendingPathComponent("source")
        XCTAssertTrue(try String(contentsOf: source.appendingPathComponent("index.html"), encoding: .utf8).contains("#da6611"))
        for name in ["left","right"] {
            XCTAssertNotEqual(try Data(contentsOf: source.appendingPathComponent("assets/\(name).jpg")),
                              try Data(contentsOf: originalDir.appendingPathComponent("source/assets/\(name).jpg")))
        }
        try reused.trimPrimarySegment(id: TimelineMap.fullRecordingSegmentID, edge: .left, toOutputTime: 1,
                                      sourceDurations: durations)
        let persistence = RecordingSession(packageURL: second)
        let staged = try ProjectStore.stageProject(reused.project, session: persistence)
        try ProjectStore.commitStagedProject(at: staged, session: persistence)
        let reopened = try ProjectOpenSnapshot.load(at: second).project
        let card = try XCTUnwrap(reopened.timeline.videoClips.first)
        let map = try TimelineMap(sourceSequence: reopened.timeline.sourceSequence, sourceDurations: durations)
        XCTAssertEqual(card.timing.startTime, 2, accuracy: 1.0 / 30)
        XCTAssertEqual(try XCTUnwrap(map.sourcePosition(atOutputTime: card.timing.startTime)).time, 3, accuracy: 1.0 / 30)
        XCTAssertEqual(SOPCComparisonEngine.metadata(clip: card, package: second), saved)
        XCTAssertTrue(fm.fileExists(atPath: second.appendingPathComponent(card.sourcePath).path))
    }

    @MainActor
    private func verifyInPlaceEditing(_ original: VideoClip, project: RecorderProject, package: URL,
                                      durations: [UUID: Double], runtime: SOPCComparisonRuntime) async throws {
        let manager = UndoManager()
        let store = EditorStore(document: ProjectDocument(project: project), undoManager: manager)
        var clip = original
        clip.sourceStart = 0.5
        clip.timing.duration = 1.5
        clip.layerIndex = 2
        clip.opacity = 0.75
        var timeline = store.project.timeline
        timeline.videoClips = [clip]
        try store.replaceTimeline(with: timeline, actionName: "调整片段")
        let before = try XCTUnwrap(SOPCComparisonEngine.details(clip: clip, package: package))
        try await SOPCComparisonEngine.update(clip: clip, leftTitle: "左 < 新 & 标题", rightTitle: before.recipe.rightTitle,
                                              rightTime: 6, store: store, package: package, durations: durations, runtime: runtime)
        let revised = try XCTUnwrap(store.project.timeline.videoClips.first)
        XCTAssertEqual(store.project.timeline.videoClips.count, 1)
        XCTAssertNotEqual(clip.sourcePath, revised.sourcePath)
        var expected = clip
        expected.sourcePath = revised.sourcePath
        XCTAssertEqual(revised, expected)
        let after = try XCTUnwrap(SOPCComparisonEngine.details(clip: revised, package: package))
        XCTAssertEqual(after.leftSourceTime, before.leftSourceTime)
        XCTAssertEqual(after.rightSourceTime, 6)
        XCTAssertEqual(after.recipe.prompt, before.recipe.prompt)
        XCTAssertEqual(try Data(contentsOf: before.leftImage), try Data(contentsOf: after.leftImage))
        XCTAssertNotEqual(try Data(contentsOf: before.rightImage), try Data(contentsOf: after.rightImage))
        let design = after.leftImage.deletingLastPathComponent().deletingLastPathComponent()
        let html = try String(contentsOf: design.appendingPathComponent("index.html"), encoding: .utf8)
        XCTAssertTrue(html.contains("左 &lt; 新 &amp; 标题"))
        XCTAssertTrue(html.contains("#da6611"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: design.appendingPathComponent(".hyperframes/studio-motion.json").path))
        manager.undo()
        XCTAssertEqual(store.project.timeline.videoClips, [clip])
        manager.redo()
        XCTAssertEqual(store.project.timeline.videoClips, [revised])
        do {
            try await SOPCComparisonEngine.update(clip: clip, leftTitle: "过期", rightTitle: "卡片",
                                                  store: store, package: package, durations: durations, runtime: runtime)
            XCTFail("旧修订不能覆盖在途修改")
        } catch is SOPCComparisonError {}
        XCTAssertEqual(store.project.timeline.videoClips, [revised])
    }
}
