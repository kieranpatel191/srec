import XCTest
@testable import SRECApp

final class ContentOrchestrationQualityTests: XCTestCase {
    private func brief(mode: SRECContentMode = .tutorial, motionLimit: Int? = 4) -> SRECContentBrief {
        let skill = SRECContentSkillRegistry.skill(for: mode)
        return SRECContentBrief(mode: mode, prompt: "测试", maximumMotionCount: motionLimit,
                                skillID: skill.id, promptRevision: 2, promptDigest: "digest")
    }

    func testEvidenceBackedProposalPassesPreflight() {
        let evidence = SRECEvidence(id: "cue-1", kind: .narration, start: 2, duration: 1,
                                    text: "打开设置", confidence: 0.9)
        let visual = SRECVisualPlanItem(intent: .stepLabel, start: 2, duration: 2,
                                        title: "打开设置", evidenceIDs: ["cue-1"], confidence: 0.9)
        let report = SRECOrchestrationQualityAudit.inspect(
            SRECContentOrchestrationPlan(brief: brief(), evidence: [evidence], visuals: [visual])
        )

        XCTAssertTrue(report.isReadyToApply)
        XCTAssertEqual(report.selectedVisualCount, 1)
        XCTAssertEqual(report.evidenceBackedCount, 1)
        XCTAssertTrue(report.blockingIssues.isEmpty)
    }

    func testDuplicateOrInvalidSelectionBlocksApply() {
        let id = UUID()
        let first = SRECVisualPlanItem(id: id, intent: .chapterCard, start: 1, duration: 2,
                                       title: "章节", selected: true)
        let duplicate = SRECVisualPlanItem(id: id, intent: .outro, start: .nan, duration: 0,
                                           title: "片尾", selected: true)
        let report = SRECOrchestrationQualityAudit.inspect(
            SRECContentOrchestrationPlan(brief: brief(), visuals: [first, duplicate])
        )

        XCTAssertFalse(report.isReadyToApply)
        XCTAssertFalse(report.blockingIssues.isEmpty)
    }

    func testMotionBudgetIsVisibleWithoutBlockingUsefulOutput() {
        let visuals = (0..<5).map { index in
            SRECVisualPlanItem(intent: .zoom, start: Double(index * 4), duration: 1.5,
                               title: "聚焦", evidenceIDs: [], confidence: 0.8)
        }
        let report = SRECOrchestrationQualityAudit.inspect(
            SRECContentOrchestrationPlan(brief: brief(motionLimit: 3), visuals: visuals)
        )

        XCTAssertTrue(report.isReadyToApply)
        XCTAssertTrue(report.issues.contains { $0.id == "motion-budget" })
    }
}
