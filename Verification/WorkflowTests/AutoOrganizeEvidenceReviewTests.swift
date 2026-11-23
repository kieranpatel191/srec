import XCTest
@testable import DogSCApp

final class AutoOrganizeEvidenceReviewTests: XCTestCase {
    func testTraceResolvesSourceEvidenceAndQuality() throws {
        let evidence = SRECEvidence(id: "cue-1", kind: .narration, start: 4.2, duration: 2.1,
                                    text: "打开导出设置", confidence: 0.92, source: "local-transcription")
        let item = AutoOrganizePlanItem(id: UUID(), section: .steps, start: 4.2,
                                        title: "打开导出设置", detail: "根据讲解安排", evidence: "讲到导出设置",
                                        selected: true, duration: 3, confidence: 0.88,
                                        evidenceIDs: ["cue-1"])
        let plan = AutoOrganizePlan(style: .cleanSteps, contentMode: .tutorial, prompt: "",
                                    duration: 20, narration: [], items: [item], captions: [],
                                    basis: "basis", semanticSource: "local",
                                    orchestration: SRECContentOrchestrationPlan(
                                        brief: .init(), evidence: [evidence]))

        let trace = AutoOrganizeEvidenceResolver.trace(for: item, plan: plan)
        XCTAssertEqual(trace.evidence.map(\.id), ["cue-1"])
        XCTAssertEqual(trace.quality, .strong)
        XCTAssertTrue(trace.evidenceSummary.contains("打开导出设置"))
        XCTAssertTrue(trace.reason.contains("讲到导出设置"))
    }

    func testMissingEvidenceIsMarkedUnavailableAndRecommendationExcludesIt() {
        let item = AutoOrganizePlanItem(id: UUID(), section: .motion, start: 2,
                                        title: "聚焦操作", detail: "", evidence: "", selected: true,
                                        duration: 2, confidence: 0.91, evidenceIDs: ["pointer-missing"])
        let plan = AutoOrganizePlan(style: .sopcWalkthrough, contentMode: .tutorial, prompt: "",
                                    duration: 20, narration: [], items: [item], captions: [],
                                    basis: "basis", semanticSource: "local",
                                    orchestration: SRECContentOrchestrationPlan(brief: .init()))

        let trace = AutoOrganizeEvidenceResolver.trace(for: item, plan: plan)
        XCTAssertEqual(trace.quality, .unavailable)
        XCTAssertTrue(AutoOrganizeEvidenceResolver.recommendedSelection(for: plan).isEmpty)
        XCTAssertTrue(trace.reason.contains("指针") || trace.reason.contains("时间线"))
    }

    func testReviewQualityRemainsRecommendedWhenEvidenceIsUsable() {
        let evidence = SRECEvidence(id: "pointer-1", kind: .pointer, start: 5, duration: 0.1,
                                    confidence: 0.85, source: "pointer-track")
        let item = AutoOrganizePlanItem(id: UUID(), section: .motion, start: 5,
                                        title: "聚焦操作", detail: "", evidence: "",
                                        selected: true, duration: 2, confidence: 0.62,
                                        evidenceIDs: ["pointer-1"])
        let plan = AutoOrganizePlan(style: .sopcWalkthrough, contentMode: .tutorial, prompt: "",
                                    duration: 20, narration: [], items: [item], captions: [],
                                    basis: "basis", semanticSource: "local",
                                    orchestration: SRECContentOrchestrationPlan(
                                        brief: .init(), evidence: [evidence]))

        let trace = AutoOrganizeEvidenceResolver.trace(for: item, plan: plan)
        XCTAssertEqual(trace.quality, .review)
        XCTAssertTrue(AutoOrganizeEvidenceResolver.recommendedSelection(for: plan).contains(item.id))
    }
}
