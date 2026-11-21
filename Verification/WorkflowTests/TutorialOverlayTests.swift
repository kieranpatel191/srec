import Foundation
import RecorderCore
import XCTest
@testable import SRECApp

final class TutorialOverlayTests: XCTestCase {
    @MainActor func testBuiltInsTravelWithTheProjectAndUndoInOneStep() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("教程.dogscproject")
        let undo = UndoManager()
        undo.groupsByEvent = false
        let store = EditorStore(document: ProjectDocument(project: RecorderProject(title: "教程")), undoManager: undo)
        for (index, preset) in TutorialOverlayPreset.allCases.enumerated() {
            let original = store.project.timeline
            undo.beginUndoGrouping()
            let id = try preset.insert(in: store, package: package, at: Double(index * 4), outputDuration: 15)
            undo.endUndoGrouping()
            let clip = try XCTUnwrap(store.project.timeline.animationClips.last)
            XCTAssertEqual(clip.id, id)
            XCTAssertEqual(clip.width, 1)
            XCTAssertEqual(clip.timing.startTime, Double(index * 4))
            XCTAssertEqual(store.selection, .animation(id))
            XCTAssertEqual(TutorialOverlayPreset.preset(for: clip.sourcePath), preset)
            let file = package.appendingPathComponent(clip.sourcePath)
            let fields = HTMLMotion.declaredParams(path: file.path)
            XCTAssertEqual(fields.count, 3)
            XCTAssertEqual(fields.last?.name, "强调色")
            XCTAssertEqual(HTMLMotion.declaredDuration(path: file.path), clip.timing.duration)
            undo.undo()
            XCTAssertEqual(store.project.timeline, original)
            undo.redo()
            XCTAssertEqual(store.project.timeline.animationClips.last, clip)
        }
        let restored = try JSONDecoder().decode(RecorderProject.self, from: JSONEncoder().encode(store.project))
        let moved = root.appendingPathComponent("改名后.dogscproject")
        try FileManager.default.moveItem(at: package, to: moved)
        for clip in restored.timeline.animationClips {
            XCTAssertTrue(FileManager.default.fileExists(atPath: moved.appendingPathComponent(clip.sourcePath).path))
        }
    }

    @MainActor func testEditingDurationKeepsNextOverlayAndClipEndInBounds() throws {
        let package = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: package) }
        let store = EditorStore(document: ProjectDocument(project: RecorderProject(title: "时长")))
        let first = try TutorialOverlayPreset.keycap.insert(in: store, package: package, at: 2, outputDuration: 12)
        let second = try TutorialOverlayPreset.speaker.insert(in: store, package: package, at: 7, outputDuration: 12)
        try TutorialOverlayPreset.setDuration(30, of: first, in: store, outputDuration: 12)
        XCTAssertEqual(store.project.timeline.animationClips[0].timing.endTime, 7)
        try TutorialOverlayPreset.setDuration(30, of: second, in: store, outputDuration: 12)
        XCTAssertEqual(store.project.timeline.animationClips[1].timing.endTime, 12)
        try TutorialOverlayPreset.setDuration(0.75, of: first, in: store, outputDuration: 12)
        XCTAssertEqual(store.project.timeline.animationClips[0].timing.duration, 0.75)
    }
}
