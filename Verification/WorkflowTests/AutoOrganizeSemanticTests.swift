import RecorderCore
import XCTest
@testable import SRECApp

final class AutoOrganizeSemanticTests: XCTestCase {
    func testPromptContainsActualEvidenceAndUserDirection() {
        let context = AutoOrganizeSemanticAI.Context(
            duration: 42,
            prompt: "突出导出步骤",
            narration: [SOPCCardNarration(start: 8, end: 11, text: "现在导出 MP4")],
            occupied: [OverlayTiming(startTime: 20, duration: 3)],
            pointerEvents: [PointerEventRecord(time: 9, location: .init(x: 0.7, y: 0.4), kind: .leftClick)]
        )

        let prompt = AutoOrganizeSemanticAI.makePrompt(context)
        XCTAssertTrue(prompt.contains("42.00"))
        XCTAssertTrue(prompt.contains("突出导出步骤"))
        XCTAssertTrue(prompt.contains("现在导出 MP4"))
        XCTAssertTrue(prompt.contains("leftClick"))
        XCTAssertTrue(prompt.contains("cue-1"))
        XCTAssertTrue(prompt.contains("pointer-1"))
        XCTAssertFalse(prompt.contains("(context.prompt)"))
        XCTAssertFalse(prompt.contains("(json(cues))"))
    }

    func testDecoderAcceptsWrappedModelOutput() throws {
        let data = Data(#"assistant: {"chapters":[{"start":4,"title":"导入素材","confidence":0.42,"cueID":"cue-2","evidenceIDs":["pointer-1"]}],"steps":[],"outro":null,"motion":[]}"#.utf8)
        let response = try XCTUnwrap(AutoOrganizeSemanticAI.decode(data))
        XCTAssertEqual(response.chapters.first?.start, 4)
        XCTAssertEqual(response.chapters.first?.title, "导入素材")
        XCTAssertEqual(try XCTUnwrap(response.chapters.first?.confidence), 0.42, accuracy: 0.001)
        XCTAssertEqual(response.chapters.first?.cueID, "cue-2")
        XCTAssertEqual(response.chapters.first?.evidenceIDs, ["pointer-1"])
    }

    func testMotionSuggestionsAreClampedAndAvoidExistingClips() {
        let response = AutoOrganizeSemanticAI.Response(
            chapters: [], steps: [], outro: nil,
            motion: [
                .init(start: 5, duration: 4, scale: 2.4, x: -0.4, y: 1.4),
                .init(start: 8, duration: 3, scale: 1.4, x: 0.5, y: 0.5)
            ]
        )
        let existing = [ZoomAnimationClip(startTime: 10, endTime: 11, scale: 1.2,
                                           focus: .init(x: 0.5, y: 0.5), origin: .manual,
                                           easing: .linear, enterDuration: 0.2, exitDuration: 0.2)]
        let clips = AutoOrganizeSemanticAI.motionClips(from: response, duration: 20, existing: existing)
        XCTAssertEqual(clips.count, 1)
        XCTAssertEqual(clips[0].scale, 1.8)
        XCTAssertGreaterThanOrEqual(clips[0].focus.x, 0)
        XCTAssertLessThanOrEqual(clips[0].focus.x, 1)
        XCTAssertGreaterThanOrEqual(clips[0].focus.y, 0)
        XCTAssertLessThanOrEqual(clips[0].focus.y, 1)
    }

    func testRecipeSuggestionsAreAnchoredAndNonOverlapping() {
        let response = AutoOrganizeSemanticAI.Response(
            chapters: [.init(start: 4, title: "章节")],
            steps: [.init(start: 4, title: "步骤"), .init(start: 10, title: "下一步")],
            outro: .init(start: 25, title: "总结"), motion: [])
        let items = AutoOrganizeSemanticAI.recipeItems(
            from: response, duration: 35,
            narration: [
                .init(start: 3.8, end: 5, text: "先打开设置"),
                .init(start: 10, end: 12, text: "然后导出文件")
            ], occupied: [], fallback: [])
        for lhs in items {
            for rhs in items where lhs.id != rhs.id {
                XCTAssertFalse(lhs.start < rhs.start + rhs.duration && rhs.start < lhs.start + lhs.duration)
            }
        }
        XCTAssertEqual(items.first?.start, 3.8)
    }

    func testInvalidEvidenceIsDemotedAndNotSelectedByDefault() {
        let response = AutoOrganizeSemanticAI.Response(
            chapters: [.init(start: 4, title: "无效依据", confidence: 0.95, cueID: "cue-99")],
            steps: [], outro: nil, motion: [])
        let items = AutoOrganizeSemanticAI.recipeItems(
            from: response, duration: 20,
            narration: [.init(start: 4, end: 5, text: "打开设置")],
            occupied: [], fallback: [], validEvidenceIDs: ["cue-1"])
        XCTAssertEqual(items.count, 1)
        XCTAssertLessThan(items[0].confidence, 0.55)
        XCTAssertTrue(items[0].evidenceIDs.isEmpty)
    }

    func testProjectIntroductionMapsSemanticIntentsToReviewableSections() {
        let response = AutoOrganizeSemanticAI.Response(
            chapters: [
                .init(start: 1, title: "为什么做", evidenceIDs: ["cue-1"], intent: "background"),
                .init(start: 8, title: "整体架构", evidenceIDs: ["cue-2"], intent: "architecture")
            ],
            steps: [
                .init(start: 16, title: "看到实际结果", evidenceIDs: ["cue-3"], intent: "result")
            ],
            outro: .init(start: 28, title: "下一步", evidenceIDs: ["cue-4"], intent: "next"),
            motion: [])
        let items = AutoOrganizeSemanticAI.presentationItems(
            from: response, mode: .projectIntroduction, duration: 40,
            occupied: [], validEvidenceIDs: ["cue-1", "cue-2", "cue-3", "cue-4"])

        let sections: [AutoOrganizeSection] = items.map { $0.section }
        XCTAssertEqual(sections, [.hook, .architecture, .demo, .callToAction])
        XCTAssertTrue(items.allSatisfy { $0.recipeItem != nil && $0.selected })
    }

    func testTutorialModeKeepsLegacyRecipeSections() {
        let response = AutoOrganizeSemanticAI.Response(
            chapters: [.init(start: 1, title: "开始", intent: "background")],
            steps: [], outro: nil, motion: [])
        XCTAssertTrue(AutoOrganizeSemanticAI.presentationItems(
            from: response, mode: .tutorial, duration: 20,
            occupied: [], validEvidenceIDs: ["cue-1"]).isEmpty)
    }
}
