import Foundation
import RecorderCore
import XCTest
@testable import SRECApp

final class TutorialRecipeApplicationTests: XCTestCase {
    private func item(_ kind: TutorialRecipeKind, _ start: Double, _ title: String) -> TutorialRecipeItem {
        .init(kind: kind, start: start, title: title, detail: "根据讲解", evidence: "该段讲解", isSelected: true)
    }

    @MainActor func testSelectedStepsUseOneUndoAndPortableAssets() async throws {
        let fm = FileManager.default, package = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: package) }
        let undo = UndoManager(), store = EditorStore(document: .init(project: .init()), undoManager: undo)
        var unused = item(.step, 6, "不插入")
        unused.isSelected = false
        let rows = [item(.step, 12, "<第二步>"), unused, item(.step, 0, "第一步")]
        let original = store.project
        try await TutorialRecipeApplication.apply(rows, in: store, package: package, expectedRevision: 0, duration: 22)
        let clips = store.project.timeline.animationClips
        XCTAssertEqual(clips.map(\.timing.startTime), [0, 12])
        XCTAssertEqual(clips.map { $0.properties["标题"] }, [.string("第一步"), .string("<第二步>")])
        XCTAssertEqual(clips.map { $0.properties["步骤"] }, [.string(String(format: appLocalized("步骤 %02d"), 1)), .string(String(format: appLocalized("步骤 %02d"), 2))])
        for c in clips { XCTAssertTrue(fm.fileExists(atPath: package.appendingPathComponent(c.sourcePath).path)) }
        let preview = try TutorialRecipeApplication.previewHTML(rows[0], stepNumber: 2)
        XCTAssertTrue(preview.contains("&lt;第二步&gt;"))
        XCTAssertFalse(preview.contains("><第二步></span>"))
        let changed = store.project
        undo.undo()
        XCTAssertEqual(store.project, original)
        XCTAssertFalse(undo.canUndo)
        undo.redo()
        XCTAssertEqual(store.project, changed)
    }

    @MainActor func testFailureMidRenderAndStaleDocumentLeaveNoPartialRecipe() async throws {
        let fm = FileManager.default, package = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: package) }
        let store = EditorStore(document: .init(project: .init()))
        let original = store.project, rows = [item(.step, 0, "步骤一"), item(.chapter, 7, "下一章")]
        let unavailable = SOPCComparisonRuntime(directory: package.appendingPathComponent("missing"))
        do {
            try await TutorialRecipeApplication.apply(rows, in: store, package: package, expectedRevision: 0, duration: 18, runtime: unavailable)
            XCTFail("Missing second render must abort the complete recipe")
        } catch {}
        XCTAssertEqual(store.project, original)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: package.path).isEmpty)

        let concurrent = AnimationClip(timing: .init(startTime: 17, duration: 1), sourcePath: "existing.dmhtml")
        do {
            try await TutorialRecipeApplication.apply(rows, in: store, package: package, expectedRevision: 0, duration: 18,
                progress: { index, _ in
                    if index == 2 {
                        var timeline = store.project.timeline
                        timeline.animationClips.append(concurrent)
                        try? store.replaceTimeline(with: timeline)
                    }
                })
            XCTFail("Stale recipe must not overwrite a concurrent edit")
        } catch {}
        XCTAssertEqual(store.project.timeline.animationClips, [concurrent])
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: package.path).isEmpty)

        let revision = store.revision
        let task = Task { @MainActor in
            try await TutorialRecipeApplication.apply(rows, in: store, package: package, expectedRevision: revision, duration: 18,
                progress: { index, _ in if index == 2 { withUnsafeCurrentTask { $0?.cancel() } } })
        }
        do { try await task.value; XCTFail("Cancelled render should throw") } catch is CancellationError {}
        XCTAssertEqual(store.project.timeline.animationClips, [concurrent])
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: package.path).isEmpty)
    }

    @MainActor func testPublishingFailureRollsBackEarlierAssetMoves() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let package = root.appendingPathComponent("教程.dogscproject", isDirectory: true)
        let runtime = SOPCComparisonRuntime(directory: root.appendingPathComponent("runtime"))
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        try fm.createDirectory(at: runtime.directory, withIntermediateDirectories: true)
        try Data().write(to: runtime.directory.appendingPathComponent("gsap.min.js"))
        let mediaFile = package.appendingPathComponent("media")
        let existing = Data("Existing project file".utf8)
        try existing.write(to: mediaFile)
        let sample = runtime.directory.appendingPathComponent("sample.mp4")
        try AudioToneFixture.runFFmpeg(["-f", "lavfi", "-i", "color=s=160x90:r=30:d=3", "-c:v", "libx264", sample.path])
        try """
        set -eu
        test "$1" = render
        /bin/cp "$(/usr/bin/dirname "$0")/sample.mp4" "$3"
        """.write(to: runtime.directory.appendingPathComponent("bridge.sh"), atomically: true, encoding: .utf8)

        let store = EditorStore(document: .init(project: .init()))
        let original = store.project
        do {
            try await TutorialRecipeApplication.apply([item(.step, 0, "标签"), item(.chapter, 8, "章节")],
                in: store, package: package, expectedRevision: store.revision, duration: 15, runtime: runtime)
            XCTFail("A preexisting file prevents publishing the second asset")
        } catch {}
        XCTAssertEqual(store.project, original)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: package.path), ["media"])
        XCTAssertEqual(try Data(contentsOf: mediaFile), existing)
    }

}
