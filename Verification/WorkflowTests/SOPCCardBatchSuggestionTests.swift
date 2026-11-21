import RecorderCore
import XCTest
@testable import SRECApp

final class SOPCCardBatchSuggestionTests: XCTestCase {
    private let narration = [
        SOPCCardNarration(start: 1, end: 3, text: "先看草稿视图。"),
        SOPCCardNarration(start: 5, end: 8, text: "请看印刷预览。"),
        SOPCCardNarration(start: 22, end: 25, text: "这是原始图像。"),
        SOPCCardNarration(start: 27, end: 31, text: "然后查看色彩曲线。")
    ]

    private var frames: [SOPCCardObservation] {
        let labels = ["草稿视图", "印刷预览", "原始图像", "色彩曲线"]
        let brightness: [UInt8] = [12, 90, 150, 235]
        return narration.indices.flatMap { i in
            [narration[i].start + 0.3, narration[i].end - 0.1].map { time in
                SOPCCardObservation(time: time, words: [labels[i], "窗口", "菜单"],
                                    signature: Array(repeating: brightness[i], count: 4))
            }
        }
    }

    private func result(_ prompt: String = "", occupied: [OverlayTiming] = []) throws -> [SOPCCardSuggestion] {
        try SOPCCardBatchSuggester.suggest(prompt: prompt, recipe: .standard, narration: narration,
                                           observations: frames, duration: 33, occupied: occupied)
    }

    func testFindsTwoNarratedTransitionsThroughTheSameRecipeAndKeepsChronologicalOrder() throws {
        let cards = try result()
        XCTAssertEqual(cards.map(\.anchorTime), [5, 27])
        XCTAssertEqual(cards.map(\.leftTitle), ["草稿视图", "原始图像"])
        XCTAssertEqual(cards.map(\.rightTitle), ["印刷预览", "色彩曲线"])
        XCTAssertTrue(cards.allSatisfy { $0.leftTime < $0.rightTime && $0.evidence.contains($0.rightTitle) })

        var saved = SOPCComparisonRecipe.standard
        saved.prompt = "讲到两种工作界面时并排展示真实画面，保留原声，用 SOPC 标注主题。"
        let fromSavedRecipe = try SOPCCardBatchSuggester.suggest(prompt: " ", recipe: saved, narration: narration,
                                                                  observations: frames, duration: 33, occupied: [])
        XCTAssertEqual(fromSavedRecipe, cards)
        XCTAssertEqual(try result("帮新手挑出值得对照的操作，标题短一点"), cards)
    }

    func testAllExistingIntervalsIncludingHiddenCardsSuppressJustTheirOwnLecture() throws {
        let original = try result()
        let occupied = original.map { SOPCComparisonEngine.cardTiming(at: $0.anchorTime, duration: 33) }
        XCTAssertEqual(try result(occupied: [occupied[0]]), [original[1]])
        XCTAssertTrue(try result(occupied: occupied).isEmpty)
        XCTAssertEqual(try result(occupied: [.init(startTime: 7.5, duration: 4)]), [original[1]])
    }

    func testUsingAFrameAcrossAnUnrelatedCardIsAllowed() throws {
        let cues = [narration[0], SOPCCardNarration(start: 16, end: 19, text: "接着查看印刷预览。")]
        let observations = [frames[0], frames[1],
            SOPCCardObservation(time: 16.3, words: ["印刷预览"], signature: [190, 190, 190, 190]),
            SOPCCardObservation(time: 18.9, words: ["印刷预览"], signature: [190, 190, 190, 190])]
        let cards = try SOPCCardBatchSuggester.suggest(prompt: "比较草稿视图和印刷预览", recipe: .standard, narration: cues,
                                                        observations: observations, duration: 22,
                                                        occupied: [.init(startTime: 7, duration: 4)])
        let card = try XCTUnwrap(cards.first)
        XCTAssertEqual(cards.count, 1)
        XCTAssertLessThan(card.leftTime, 7)
        XCTAssertGreaterThan(card.rightTime, 11)
        XCTAssertEqual(card.anchorTime, 16)
    }

    func testSpecificSubjectsAudienceAndExclusionsCanShareAnInstruction() throws {
        let specific = try result("给新手看，重点是草稿和印刷；不要推荐购买域名")
        XCTAssertEqual(specific.count, 1)
        XCTAssertEqual(specific.first?.leftTitle, "草稿")
        XCTAssertEqual(specific.first?.rightTitle, "印刷")
        XCTAssertEqual(try result("跳过色彩曲线").map(\.rightTitle), ["印刷预览"])
        XCTAssertTrue(try result("只比较购买域名和网站备案").isEmpty)
    }

    func testNamingTwoFilesInAListDoesNotMakeThemAComparison() throws {
        let speech = [SOPCCardNarration(start: 5, end: 8, text: "海报和报告")]
        let files = SOPCCardObservation(time: 5, words: ["目录列表", "poster.png", "report.pdf"],
                                        signature: [30, 32, 30, 31])
        let next = SOPCCardObservation(time: 8.5, words: ["命令摘要", "路径", "文件名"],
                                       signature: [170, 172, 170, 171])
        let cards = try SOPCCardBatchSuggester.suggest(prompt: "", recipe: .standard, narration: speech,
                                                        observations: [files, next], duration: 12, occupied: [])
        XCTAssertTrue(cards.isEmpty)
    }

    func testMissingNarrationAndUnchangedScreensDoNotCreateFillerCards() throws {
        let missing = try SOPCCardBatchSuggester.suggest(prompt: "", recipe: .standard, narration: [],
                                                          observations: frames, duration: 33, occupied: [])
        XCTAssertTrue(missing.isEmpty)
        let sameScreen = frames.map { SOPCCardObservation(time: $0.time, words: $0.words, signature: frames[0].signature) }
        let still = try SOPCCardBatchSuggester.suggest(prompt: "", recipe: .standard, narration: narration,
                                                        observations: sameScreen, duration: 33, occupied: [])
        XCTAssertTrue(still.isEmpty)
    }
}
