import XCTest
@testable import SRECApp

final class ContentOrchestrationPromptSettingsTests: XCTestCase {
    func testEveryContentModeHasAUserFacingDefault() {
        for mode in SRECContentMode.allCases {
            XCTAssertFalse(SRECOrchestrationPromptSettings.defaultUserPrompt(for: mode).isEmpty, mode.rawValue)
            XCTAssertNotEqual(
                SRECOrchestrationPromptSettings.defaultUserPrompt(for: mode),
                SRECOrchestrationPromptSettings.prompt(for: mode)
            )
        }
    }

    func testEveryContentModeHasAnEditorialPrompt() {
        for mode in SRECContentMode.allCases {
            XCTAssertFalse(SRECOrchestrationPromptSettings.prompt(for: mode).isEmpty, mode.rawValue)
            XCTAssertTrue(
                SRECOrchestrationPromptSettings.semanticPrompt(for: mode, userPrompt: "保留真实声音").contains(
                    SRECOrchestrationPromptSettings.prompt(for: mode)
                )
            )
        }
    }

    func testPromptOverrideAndReset() {
        let originalGlobal = SRECOrchestrationPromptSettings.globalPrompt
        let originalPrompts = Dictionary(uniqueKeysWithValues: SRECContentMode.allCases.map {
            ($0, SRECOrchestrationPromptSettings.prompt(for: $0))
        })
        defer {
            SRECOrchestrationPromptSettings.saveGlobalPrompt(originalGlobal)
            for mode in SRECContentMode.allCases {
                SRECOrchestrationPromptSettings.savePrompt(originalPrompts[mode] ?? "", for: mode)
            }
        }

        SRECOrchestrationPromptSettings.saveGlobalPrompt("只保留用户能验证的证据")
        SRECOrchestrationPromptSettings.savePrompt("只保留关键步骤", for: .tutorial)
        XCTAssertEqual(SRECOrchestrationPromptSettings.globalPrompt, "只保留用户能验证的证据")
        XCTAssertEqual(SRECOrchestrationPromptSettings.prompt(for: .tutorial), "只保留关键步骤")
        XCTAssertTrue(SRECOrchestrationPromptSettings.semanticPrompt(for: .tutorial, userPrompt: "少用装饰").contains("只保留关键步骤"))

        SRECOrchestrationPromptSettings.resetGlobalPrompt()
        SRECOrchestrationPromptSettings.resetPrompt(for: .tutorial)
        XCTAssertEqual(SRECOrchestrationPromptSettings.globalPrompt, SRECOrchestrationPromptSettings.defaultGlobalPrompt)
        XCTAssertEqual(SRECOrchestrationPromptSettings.prompt(for: .tutorial), SRECOrchestrationPromptSettings.defaultModePrompts[.tutorial])
    }

    func testSnapshotChangesWhenTheLocalSkillChanges() {
        let originalGlobal = SRECOrchestrationPromptSettings.globalPrompt
        let originalMode = SRECOrchestrationPromptSettings.prompt(for: .projectIntroduction)
        defer {
            SRECOrchestrationPromptSettings.saveGlobalPrompt(originalGlobal)
            SRECOrchestrationPromptSettings.savePrompt(originalMode, for: .projectIntroduction)
        }

        let initial = SRECOrchestrationPromptSettings.snapshot(
            for: .projectIntroduction,
            userPrompt: "突出架构决策"
        )
        SRECOrchestrationPromptSettings.savePrompt("只保留可以核对的架构证据", for: .projectIntroduction)
        let changed = SRECOrchestrationPromptSettings.snapshot(
            for: .projectIntroduction,
            userPrompt: "突出架构决策"
        )

        XCTAssertGreaterThan(changed.revision, initial.revision)
        XCTAssertNotEqual(changed.digest, initial.digest)
        XCTAssertEqual(changed.mode, .projectIntroduction)
        XCTAssertTrue(changed.mergedPrompt.contains("只保留可以核对的架构证据"))
    }
}
