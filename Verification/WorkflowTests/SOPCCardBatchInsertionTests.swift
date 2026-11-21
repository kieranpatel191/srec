import Foundation
import RecorderCore
import XCTest
@testable import SRECApp

final class SOPCCardBatchInsertionTests: XCTestCase {
    // Rendering uses the production process boundary and a small fixture movie;
    // the separate acceptance run uses the installed HyperFrames renderer.
    @MainActor
    private struct Fixture {
        let root: URL
        let package: URL
        let runtime: SOPCComparisonRuntime
        let store: EditorStore
        let undo = UndoManager()
        let durations = [RecordingSource.primaryID: 12.0]
        let old: VideoClip

        init(renderDuration: Int = 4, withOldCard: Bool = true) throws {
            let fm = FileManager.default
            root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            package = root.appendingPathComponent("教程.dogscproject")
            runtime = SOPCComparisonRuntime(directory: root.appendingPathComponent("runtime"))
            let media = package.appendingPathComponent("media")
            try fm.createDirectory(at: media, withIntermediateDirectories: true)
            try fm.createDirectory(at: runtime.directory, withIntermediateDirectories: true)
            try AudioToneFixture.runFFmpeg(["-f","lavfi","-i","testsrc2=s=160x90:r=12:d=12","-c:v","libx264",
                                             media.appendingPathComponent("screen.mp4").path])
            let render = runtime.directory.appendingPathComponent("mock.mp4")
            try AudioToneFixture.runFFmpeg(["-f","lavfi","-i","color=white:s=160x90:r=30:d=\(renderDuration)",
                                             "-c:v","libx264",render.path])
            try Data().write(to: runtime.directory.appendingPathComponent("gsap.min.js"))
            let bridge = """
            set -eu
            d="$(/usr/bin/dirname "$0")"
            test "$1" = render
            echo render >> "$d/calls"
            if /usr/bin/grep -q '测试第二张' "$2/index.html"; then
                test ! -f "$d/fail"
                if test -f "$d/pause"; then
                    /usr/bin/touch "$d/ready"
                    while test -f "$d/pause"; do /bin/sleep 0.05; done
                fi
            fi
            /bin/cp "$d/mock.mp4" "$3"
            """
            try bridge.write(to: runtime.directory.appendingPathComponent("bridge.sh"), atomically: true, encoding: .utf8)
            let screen = ProjectMediaReference(relativePath: "media/screen.mp4")
            var project = RecorderProject(title: "教程", media: ProjectMediaManifest(screen: screen))
            old = VideoClip(timing: .init(startTime: 4, duration: 4),
                            sourcePath: "media/sopc-comparisons/" + UUID().uuidString + "/render.mp4",
                            width: 1, aspect: 0.5625, opacity: 0)
            if withOldCard {
                let file = package.appendingPathComponent(old.sourcePath)
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: render, to: file)
                project.timeline.videoClips.append(old)
            }
            store = EditorStore(document: ProjectDocument(project: project), undoManager: undo)
        }

        func insert(_ cards: [SOPCCardSuggestion],
                    progress: @MainActor (Int, Int) -> Void = { _, _ in }) async throws -> [UUID] {
            var recipe = SOPCComparisonRecipe.standard
            recipe.prompt = "把讲解中的关键区别并排呈现"
            return try await SOPCComparisonEngine.applyBatch(cards: cards, recipe: recipe, savedRecipe: nil,
                    store: store, package: package, durations: durations, runtime: runtime, onProgress: progress)
        }

        var files: Set<String> {
            let path = package.appendingPathComponent("media/sopc-comparisons").path
            return Set((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [])
        }

        var renderCount: Int {
            let calls = runtime.directory.appendingPathComponent("calls")
            return (try? String(contentsOf: calls, encoding: .utf8))?.split(separator: "\n").count ?? 0
        }
    }

    private func card(at time: Double, _ title: String) -> SOPCCardSuggestion {
        .init(anchorTime: time, leftTime: 1, rightTime: 3, leftTitle: title, rightTitle: "另一侧", evidence: "讲解")
    }

    @MainActor
    func testSelectedCardsCommitTogetherAndSurviveUndoRedoAndReopen() async throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let initialFiles = f.files
        let before = f.store.project.timeline
        var progress: [Int] = []
        let ids = try await f.insert([card(at: 0, "我改过的标题"), card(at: 8, "测试第二张")]) { index, count in
            XCTAssertEqual(count, 2)
            progress.append(index)
            XCTAssertEqual(f.files, initialFiles)
            XCTAssertEqual(f.store.project.timeline, before)
        }
        let after = f.store.project.timeline
        XCTAssertEqual(progress, [1, 2])
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(Array(after.videoClips.dropFirst()).map(\.id), ids)
        XCTAssertEqual(after.videoClips.first, f.old)
        XCTAssertEqual(f.renderCount, 2)
        XCTAssertEqual(after.videoClips.map(\.timing.startTime), [4, 0, 8])
        XCTAssertEqual(f.files.count, initialFiles.count + 2)
        let details = try XCTUnwrap(SOPCComparisonEngine.details(clip: after.videoClips[1], package: f.package))
        XCTAssertEqual(details.recipe.leftTitle, "我改过的标题")
        XCTAssertEqual(details.recipe.prompt, "把讲解中的关键区别并排呈现")
        XCTAssertEqual(f.store.selection, .videoClip(ids[0]))
        XCTAssertTrue(f.undo.canUndo)
        f.undo.undo()
        XCTAssertEqual(f.store.project.timeline, before)
        XCTAssertFalse(f.undo.canUndo)
        f.undo.redo()
        XCTAssertEqual(f.store.project.timeline, after)
        XCTAssertEqual(f.renderCount, 2)
        let session = RecordingSession(packageURL: f.package)
        let staged = try ProjectStore.stageProject(f.store.project, session: session)
        try ProjectStore.commitStagedProject(at: staged, session: session)
        let reopened = try ProjectOpenSnapshot.load(at: f.package)
        XCTAssertEqual(reopened.project.timeline, after)
        for clip in after.videoClips { XCTAssertTrue(FileManager.default.fileExists(atPath: f.package.appendingPathComponent(clip.sourcePath).path)) }

        // Replaying the selected batch cannot silently insert duplicate cards.
        do {
            _ = try await f.insert([card(at: 0, "重试")])
            XCTFail("重复时间应在渲染前拦截")
        } catch is SOPCComparisonError {}
        XCTAssertEqual(f.renderCount, 2)
        XCTAssertEqual(f.store.project.timeline, after)
    }

    @MainActor
    func testFailureAndCancellationPublishNoFilesOrUndoCommands() async throws {
        let f = try Fixture(withOldCard: false)
        defer { try? FileManager.default.removeItem(at: f.root) }
        let items = [card(at: 0, "第一张"), card(at: 8, "测试第二张")]
        let folder = f.package.appendingPathComponent("media/sopc-comparisons")
        let fm = FileManager.default
        let noCards = try await f.insert([])
        XCTAssertTrue(noCards.isEmpty)
        XCTAssertEqual(f.renderCount, 0)
        let flag = f.runtime.directory.appendingPathComponent("fail")
        try Data().write(to: flag)
        do {
            _ = try await f.insert(items)
            XCTFail("第二张渲染失败时应丢弃整批")
        } catch is SOPCComparisonError {}
        XCTAssertEqual(f.renderCount, 2)
        XCTAssertFalse(fm.fileExists(atPath: folder.path))
        XCTAssertFalse(f.undo.canUndo)

        try fm.removeItem(at: flag)
        let pause = f.runtime.directory.appendingPathComponent("pause")
        try Data().write(to: pause)
        let pending = Task { try await f.insert(items) }
        let timeout = ContinuousClock.now.advanced(by: .seconds(6))
        let ready = f.runtime.directory.appendingPathComponent("ready")
        while !fm.fileExists(atPath: ready.path) && ContinuousClock.now < timeout {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertTrue(fm.fileExists(atPath: ready.path))
        pending.cancel()
        try fm.removeItem(at: pause)
        do {
            _ = try await pending.value
            XCTFail("取消时应丢弃整批")
        } catch is CancellationError {}
        XCTAssertEqual(f.renderCount, 4)
        XCTAssertTrue(f.store.project.timeline.videoClips.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: folder.path))
        XCTAssertFalse(f.undo.canUndo)
    }

    @MainActor
    func testConflictsRecheckedForActualRenderLengthAndLatestTimeline() async throws {
        let f = try Fixture(renderDuration: 5, withOldCard: false)
        defer { try? FileManager.default.removeItem(at: f.root) }
        let items = [card(at: 0, "第一张"), card(at: 4, "测试第二张")]
        do {
            _ = try await f.insert(items)
            XCTFail("真实渲染长于预览估值时仍应避免两张卡互相遮盖")
        } catch is SOPCComparisonError {}
        XCTAssertEqual(f.renderCount, 2)
        XCTAssertTrue(f.store.project.timeline.videoClips.isEmpty)
        XCTAssertTrue(f.files.isEmpty)
        let initial = f.store.project.timeline
        var edited = initial
        edited.videoClips = [f.old]
        do {
            _ = try await f.insert([card(at: 0, "第一张"), card(at: 7, "测试第二张")]) { i, _ in
                if i == 2 {
                    do { try f.store.replaceTimeline(with: edited, actionName: "其他编辑") }
                    catch { XCTFail("模拟编辑失败：\(error)") }
                }
            }
            XCTFail("渲染中出现重叠的隐藏卡时应保留最新编辑并停止批量插入")
        } catch is SOPCComparisonError {}
        XCTAssertEqual(f.store.project.timeline, edited)
        XCTAssertTrue(f.files.isEmpty)
        f.undo.undo()
        XCTAssertEqual(f.store.project.timeline, initial)
        XCTAssertFalse(f.undo.canUndo)
    }
}
