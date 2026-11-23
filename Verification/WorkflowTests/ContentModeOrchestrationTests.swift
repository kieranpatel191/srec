import XCTest
@testable import SRECApp

final class ContentModeOrchestrationTests: XCTestCase {
    private func response(_ suggestions: [(String, String)]) -> AutoOrganizeSemanticAI.Response {
        let values = suggestions.map { intent, title in
            AutoOrganizeSemanticAI.Suggestion(
                start: Double(suggestions.firstIndex { $0.0 == intent && $0.1 == title } ?? 0) * 6,
                title: title,
                detail: "有时间和画面依据",
                reason: "录音与画面共同支持",
                confidence: 0.9,
                cueID: "cue-1",
                evidenceIDs: ["cue-1"],
                intent: intent
            )
        }
        return .init(chapters: values, steps: [], outro: nil, motion: [])
    }

    func testProductIntroductionUsesProductSections() {
        let result = AutoOrganizeSemanticAI.presentationItems(
            from: response([("hook", "一句话介绍"), ("demo", "产品演示"), ("benefit", "核心收益"), ("cta", "开始使用")]),
            mode: .productIntroduction,
            duration: 40,
            occupied: [],
            validEvidenceIDs: ["cue-1"]
        )

        XCTAssertEqual(result.map(\.section), [.hook, .demo, .benefits, .callToAction])
        XCTAssertTrue(result.allSatisfy { $0.selected && !$0.evidenceInvalid })
    }

    func testProjectIntroductionUsesArchitectureAndResultSections() {
        let result = AutoOrganizeSemanticAI.presentationItems(
            from: response([("background", "项目背景"), ("architecture", "系统架构"), ("result", "最终成果"), ("next", "下一步")]),
            mode: .projectIntroduction,
            duration: 40,
            occupied: [],
            validEvidenceIDs: ["cue-1"]
        )

        XCTAssertEqual(result.map(\.section), [.hook, .architecture, .demo, .callToAction])
    }

    func testTalkingHeadUsesSpeakerAndScreenFocusSections() {
        let result = AutoOrganizeSemanticAI.presentationItems(
            from: response([("topic", "今天讲什么"), ("lower_third", "讲者信息"), ("screen_focus", "屏幕重点")]),
            mode: .talkingHead,
            duration: 40,
            occupied: [],
            validEvidenceIDs: ["cue-1"]
        )

        XCTAssertEqual(result.map(\.section), [.hook, .lowerThird, .demo])
    }

    func testTutorialDoesNotUsePresentationPath() {
        let result = AutoOrganizeSemanticAI.presentationItems(
            from: response([("hook", "不应作为教程卡")]),
            mode: .tutorial,
            duration: 20,
            occupied: [],
            validEvidenceIDs: ["cue-1"]
        )

        XCTAssertTrue(result.isEmpty)
    }

    func testMissingEvidenceIsVisibleAndUnselected() {
        let result = AutoOrganizeSemanticAI.presentationItems(
            from: response([("demo", "待确认演示")]),
            mode: .productIntroduction,
            duration: 20,
            occupied: [],
            validEvidenceIDs: []
        )

        XCTAssertEqual(result.count, 1)
        XCTAssertFalse(result[0].selected)
        XCTAssertTrue(result[0].evidenceInvalid)
        XCTAssertLessThan(result[0].confidence, 0.55)
    }
}
