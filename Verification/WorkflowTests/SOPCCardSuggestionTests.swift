import XCTest
@testable import SRECApp

final class SOPCCardSuggestionTests: XCTestCase {
    private let narration = [
        SOPCCardNarration(start: 1, end: 4, text: "我们先看草稿视图。"),
        SOPCCardNarration(start: 5, end: 8, text: "草稿视图和印刷预览。"),
        SOPCCardNarration(start: 9, end: 13, text: "印刷预览能看到裁切线。")
    ]

    private let screens = [
        SOPCCardObservation(time: 2, words: ["草稿视图", "段落样式"], signature: [40, 42, 39, 40]),
        SOPCCardObservation(time: 5, words: ["草稿视图", "段落样式"], signature: [40, 41, 39, 40]),
        SOPCCardObservation(time: 10, words: ["印刷预览", "裁切线"], signature: [170, 172, 165, 167]),
        SOPCCardObservation(time: 12.5, words: ["印刷预览", "裁切线"], signature: [171, 172, 165, 167])
    ]

    func testRequestedSideOrderAndNarratedAnchor() throws {
        let normal = try SOPCCardSuggester.suggest(prompt: "用两张图讲清草稿视图和印刷预览的区别。", recipe: .standard,
                                                   narration: narration, observations: screens, duration: 15)
        XCTAssertEqual(normal.leftTitle, "草稿视图")
        XCTAssertEqual(normal.rightTitle, "印刷预览")
        XCTAssertLessThan(normal.leftTime, 8)
        XCTAssertGreaterThan(normal.rightTime, 8)
        XCTAssertTrue(narration.contains { $0.start == normal.anchorTime })
        let reversed = try SOPCCardSuggester.suggest(prompt: "先看印刷预览，再看草稿视图", recipe: .standard,
                                                     narration: narration, observations: screens, duration: 15)
        XCTAssertGreaterThan(reversed.leftTime, reversed.rightTime)
        XCTAssertEqual(reversed.leftTitle, "印刷预览")
        XCTAssertEqual(reversed.rightTitle, "草稿视图")
    }

    func testGenericPromptInfersNamedAlternativesWithoutReusingPreviousProjectTitles() throws {
        var oldStyle = SOPCComparisonRecipe.standard
        oldStyle.id = UUID()
        oldStyle.leftTitle = "旧项目第一幕"
        oldStyle.rightTitle = "旧项目第二幕"
        for prompt in [SOPCComparisonRecipe.standard.prompt, "选出最能看出前后变化的两张图"] {
            let result = try SOPCCardSuggester.suggest(prompt: prompt, recipe: oldStyle, narration: narration,
                                                       observations: screens, duration: 15)
            XCTAssertEqual(result.leftTitle, "草稿视图")
            XCTAssertEqual(result.rightTitle, "印刷预览")
            XCTAssertLessThan(result.leftTime, result.rightTime)
        }
    }

    func testMissingNarrationUnrelatedSubjectsCommonNavigationAndIdenticalPicturesAreDeclined() {
        func declines(_ prompt: String, _ speech: [SOPCCardNarration], _ frames: [SOPCCardObservation]) {
            XCTAssertThrowsError(try SOPCCardSuggester.suggest(prompt: prompt, recipe: .standard, narration: speech,
                                                               observations: frames, duration: 15))
        }
        declines("做一张对照卡", [], screens)
        declines("对比汽车设置和合同设置", narration, screens)
        declines("比较账户设置和网络代理设置", narration, screens.map {
            .init(time: $0.time, words: $0.words + ["设置"], signature: $0.signature)
        })
        declines("对比草稿视图和印刷预览", narration, screens.map {
            .init(time: $0.time, words: $0.words, signature: screens[0].signature)
        })
        // The two requested labels are present only in persistent navigation.
        let chrome = screens.map { SOPCCardObservation(time: $0.time, words: ["价目列表", "购物车"], signature: $0.signature) }
        declines("对照价目列表和购物车", narration, chrome)
    }

    func testSmallTextRegionCanChangeButBurnedInNarrationAloneIsInsufficient() throws {
        let speech = [SOPCCardNarration(start: 0, end: 4, text: "执行查询，查看当前位置。"),
                      SOPCCardNarration(start: 5, end: 10, text: "现在列出文件，观察三行输出。")]
        let original = [UInt8](repeating: 10, count: 1008)
        var changed = original
        for i in 100..<125 { changed[i] = 58 }
        let frames = [SOPCCardObservation(time: 3, words: ["当前位置", "pwd", "Desktop"], signature: original),
                      SOPCCardObservation(time: 8, words: ["列出文件", "notes.md", "report.pdf", "photo.jpg"], signature: changed)]
        let result = try SOPCCardSuggester.suggest(prompt: "对比当前位置和列出文件", recipe: .standard,
                                                   narration: speech, observations: frames, duration: 11)
        XCTAssertEqual(result.leftTime, 3)
        XCTAssertEqual(result.rightTime, 8)
        var subtitle = original
        for i in 900..<1008 { subtitle[i] = 230 }
        let captionsOnly = [SOPCCardObservation(time: 3, words: ["执行查询", "查看当前位置"], signature: original),
                            SOPCCardObservation(time: 8, words: ["现在列出文件", "观察三行输出"], signature: subtitle)]
        XCTAssertThrowsError(try SOPCCardSuggester.suggest(prompt: "对比当前位置和列出文件", recipe: .standard,
                                                           narration: speech, observations: captionsOnly, duration: 11))
    }
}
