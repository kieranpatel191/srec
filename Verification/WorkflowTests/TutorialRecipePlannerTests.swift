import RecorderCore
import XCTest
@testable import SRECApp

final class TutorialRecipePlannerTests: XCTestCase {
    private let cues = [
        SOPCCardNarration(start: 1, end: 5, text: "今天是我的第一堂摄影课。"),
        SOPCCardNarration(start: 9, end: 12, text: "先导入相机原片。"),
        SOPCCardNarration(start: 19, end: 22, text: "调整曝光补偿。"),
        SOPCCardNarration(start: 31, end: 34, text: "添加暗部蒙版。"),
        SOPCCardNarration(start: 43, end: 46, text: "打开直方图。"),
        SOPCCardNarration(start: 54, end: 57, text: "导出冲印文件。")
    ]
    private func arrange(_ recipe: TutorialRecipe = .walkthrough, _ prompt: String = "",
                         occupied: [OverlayTiming] = []) throws -> [TutorialRecipeItem] {
        try TutorialRecipePlanner.plan(recipe: recipe, prompt: prompt, narration: cues, duration: 65, occupied: occupied)
    }

    func testOutlineHonorsRecipeUsesSpeechAndAvoidsAlreadyAppliedIntervals() throws {
        let items = try arrange()
        XCTAssertEqual(Set(items.map(\.kind)), [.chapter, .step, .summary])
        XCTAssertEqual(items.last?.start, 61)
        XCTAssertTrue(items.filter { $0.kind != .summary }.allSatisfy { item in
            cues.contains { $0.start == item.start && $0.text == item.evidence }
        })
        XCTAssertGreaterThan(items.count, try arrange(.concise).count)
        try TutorialRecipePlanner.validate(items, duration: 65, occupied: [])
        let occupied = items.map { OverlayTiming(startTime: $0.start, duration: $0.duration) }
        XCTAssertTrue(try arrange(occupied: occupied).isEmpty)
    }

    func testBriefCanKeepOnlyStepsExcludeTopicAndRequestASpecificSubject() throws {
        let steps = try arrange(.walkthrough, "不要片尾，只要步骤，跳过曝光")
        XCTAssertGreaterThanOrEqual(steps.count, 2)
        XCTAssertTrue(steps.allSatisfy { $0.kind == .step && !$0.evidence.contains("曝光") })
        XCTAssertFalse(steps.contains { $0.evidence == cues[0].text }, "An introduction is not an action.")
        let only = try arrange(.concise, "只讲暗部蒙版")
        XCTAssertFalse(only.isEmpty)
        XCTAssertTrue(only.allSatisfy { $0.evidence.contains("暗部蒙版") })
        XCTAssertTrue(try arrange(.walkthrough, "只讲微生物标本").isEmpty)
    }

    func testExplicitNumberCapsInChineseAndArabic() throws {
        let items = try arrange(.walkthrough, "最多一个章节、2 个步骤和片尾总结")
        XCTAssertEqual(items.filter { $0.kind == .chapter }.count, 1)
        XCTAssertEqual(items.filter { $0.kind == .step }.count, 2)
        XCTAssertEqual(items.filter { $0.kind == .summary }.count, 1)
        let steps = try arrange(.walkthrough, "只要两个步骤")
        XCTAssertEqual(steps.map(\.kind), [.step, .step])
    }

    func testCommentaryDoesNotFillOutAnEmptyStepRecipe() throws {
        let commentary = [
            SOPCCardNarration(start: 1, end: 4, text: "这就是我的摄影工作室。"),
            SOPCCardNarration(start: 13, end: 17, text: "窗边的是一张桌子。")
        ]
        let items = try TutorialRecipePlanner.plan(recipe: .walkthrough, prompt: "只要步骤", narration: commentary,
                                                  duration: 30, occupied: [])
        XCTAssertTrue(items.isEmpty)
    }

    func testActionTitleKeepsItsObjectAndSkipsQuestionsFromTheNextWhisperCue() throws {
        let sparse = [
            SOPCCardNarration(start: 0.5, end: 3, text: "今天介绍音频处理工具。"),
            SOPCCardNarration(start: 7, end: 8, text: "也可以"),
            SOPCCardNarration(start: 8, end: 12, text: "AudioLab会自动生成两个不同的降噪预设"),
            SOPCCardNarration(start: 12, end: 13, text: "听见了吗"),
            SOPCCardNarration(start: 19, end: 23, text: "可以自定义的东西就会更加多了"),
            SOPCCardNarration(start: 23, end: 24, text: "真的么"),
            SOPCCardNarration(start: 32, end: 35, text: "接下来可以生成一些")
        ]
        let items = try TutorialRecipePlanner.plan(recipe: .walkthrough, prompt: "只要步骤和总结",
            narration: sparse, duration: 40, occupied: [])
        let steps = items.filter { $0.kind == .step }
        XCTAssertEqual(steps.count, 1)
        let step = try XCTUnwrap(steps.first)
        XCTAssertTrue(step.title.contains("生成") && step.title.contains("降噪预设"), step.title)
        XCTAssertEqual(step.start, 8)
        XCTAssertFalse(items.contains { $0.evidence.contains("听见了吗") || $0.evidence.contains("真的么") || $0.detail.contains("自定义东西") })
    }

    func testContinuousCaptionFragmentsRetainClauseTimingAndRespectHardCuts() throws {
        let items = try TutorialRecipePlanner.plan(recipe: .walkthrough, prompt: "只要步骤，重点是颜色",
            narration: [.init(start: 2, end: 6, text: "今天来认识界面，"), .init(start: 6, end: 9, text: "调整颜色曲线。")],
            duration: 19, occupied: [])
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(try XCTUnwrap(items.first).start, 6, accuracy: 0.01)
    }

    func testOnlyCheckedRowsAreValidatedAgainstTheProgrammeAndExistingOverlays() throws {
        var rows = try arrange()
        let original = try XCTUnwrap(rows.first)
        rows[0].start = .nan
        XCTAssertThrowsError(try TutorialRecipePlanner.validate(rows,duration: 65,occupied: []))
        rows[0].isSelected = false
        try TutorialRecipePlanner.validate(rows,duration: 65,occupied: [])
        XCTAssertThrowsError(try TutorialRecipePlanner.validate([original],duration: 65,occupied: [.init(startTime: 0,duration: 65)]))
        var copy = original
        copy.title = "  "
        XCTAssertThrowsError(try TutorialRecipePlanner.validate([copy],duration: 65,occupied: []))
    }
}

final class AutoOrganizeSemanticAITests: XCTestCase {
    func testPromptContainsActualContextAndDecodesModelEnvelope() throws {
        let cue = SOPCCardNarration(start: 2, end: 5, text: "点击导出，然后保存文件")
        let prompt = AutoOrganizeSemanticAI.makePrompt(.init(
            duration: 18, prompt: "突出导出", narration: [cue], occupied: [], pointerEvents: []))
        XCTAssertTrue(prompt.contains("18.00"))
        XCTAssertTrue(prompt.contains("点击导出"))

        let response = try XCTUnwrap(AutoOrganizeSemanticAI.decode(Data("""
        ```json
        {"chapters":[{"start":2,"title":"导出","detail":"","reason":"讲解"}],"steps":[],"outro":null,"motion":[]}
        ```
        """.utf8)))
        XCTAssertEqual(response.chapters.first?.title, "导出")
    }

    func testNoPointerActionCueGetsConservativeSemanticMotion() {
        let clips = AutoOrganizeSemanticAI.semanticFallbackMotionClips(
            narration: [
                SOPCCardNarration(start: 1, end: 3, text: "先点击设置按钮"),
                SOPCCardNarration(start: 12, end: 14, text: "然后保存文件")
            ], duration: 20, existing: [])
        XCTAssertEqual(clips.count, 2)
        XCTAssertTrue(clips.allSatisfy { $0.origin == .automatic && $0.scale < 1.3 })
        XCTAssertTrue(clips[0].startTime < 1 && clips[1].startTime > 10)
    }
}
