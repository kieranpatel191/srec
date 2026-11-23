import Foundation
import RecorderCore
import XCTest
@testable import SRECApp

final class AutoOrganizeDraftStoreTests: XCTestCase {
    private func package() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func plan() -> AutoOrganizePlan {
        let item = AutoOrganizePlanItem(id: UUID(), section: .steps, start: 2.2,
            title: "打开设置", detail: "", evidence: "点击设置", selected: true,
            duration: 3.5, confidence: 0.91, evidenceIDs: ["cue-1"],
            recipeItem: TutorialRecipeItem(kind: .step, start: 2.2, title: "打开设置",
                detail: "", evidence: "点击设置", confidence: 0.91, evidenceIDs: ["cue-1"]))
        return AutoOrganizePlan(style: .cleanSteps, prompt: "突出关键操作", duration: 18,
            narration: [.init(start: 2, end: 4, text: "点击设置")], items: [item], captions: [],
            basis: "basis", semanticSource: "Ollama · test")
    }

    func testRoundTripPreservesReviewedPlanAndMovesWithProject() throws {
        let root = try package()
        let original = root.appendingPathComponent("原稿.dogscproject")
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
        let expected = plan()
        let first = try AutoOrganizeDraftStore.save(expected, in: original, replacing: nil)
        let moved = root.appendingPathComponent("副本.dogscproject")
        try FileManager.default.moveItem(at: original, to: moved)
        let restored = try XCTUnwrap(try AutoOrganizeDraftStore.read(in: moved))
        XCTAssertEqual(restored.token, first)
        XCTAssertEqual(restored.plan, expected)
        try AutoOrganizeDraftStore.remove(in: moved, replacing: first)
        XCTAssertFalse(AutoOrganizeDraftStore.hasDraft(in: moved))
    }

    func testStaleWriterCannotReplaceReviewedPlan() throws {
        let package = try package()
        let first = try AutoOrganizeDraftStore.save(plan(), in: package, replacing: nil)
        _ = try AutoOrganizeDraftStore.save(plan(), in: package, replacing: first)
        XCTAssertThrowsError(try AutoOrganizeDraftStore.save(plan(), in: package, replacing: first))
        XCTAssertThrowsError(try AutoOrganizeDraftStore.remove(in: package, replacing: first))
    }
}
