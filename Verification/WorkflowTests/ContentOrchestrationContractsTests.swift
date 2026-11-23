import Foundation
import XCTest
@testable import SRECApp

final class ContentOrchestrationContractsTests: XCTestCase {
    func testProjectIntroductionRoundTripPreservesBriefAndEvidence() throws {
        let brief = SRECContentBrief(
            mode: .projectIntroduction,
            prompt: "用一段清晰的产品介绍",
            language: "zh-CN",
            audience: "第一次使用的用户",
            platform: "16:9",
            brandKitID: "srec-default",
            maximumMotionCount: 3
        )
        let evidence = SRECEvidence(
            id: "ocr-1", kind: .ocr, start: 1.2, duration: 2.4,
            text: "SREC", confidence: 0.92, source: "local-ocr",
            metadata: ["region": "hero"]
        )
        let plan = SRECContentOrchestrationPlan(
            brief: brief,
            evidence: [evidence],
            beats: [.init(kind: .hook, start: 0, duration: 3, title: "认识 SREC", evidenceIDs: [evidence.id])],
            visuals: [.init(intent: .chapterCard, start: 0, duration: 2, title: "SREC", evidenceIDs: [evidence.id])],
            render: .init(outputs: [.init(id: "landscape", width: 1920, height: 1080)])
        )

        let data = try JSONEncoder().encode(plan)
        let decoded = try JSONDecoder().decode(SRECContentOrchestrationPlan.self, from: data)

        XCTAssertEqual(decoded, plan)
        XCTAssertEqual(decoded.brief.mode, .projectIntroduction)
        XCTAssertEqual(decoded.usableEvidence.map(\.id), ["ocr-1"])
    }

    func testBriefDefaultsAllowOlderEnvelopeWithoutNewFields() throws {
        let data = Data(#"{"brief":{"prompt":"旧项目"},"evidence":[],"beats":[],"visuals":[],"render":{"engine":"native","outputs":[],"requiredCapabilities":[]},"source":"legacy"}"#.utf8)
        let plan = try JSONDecoder().decode(SRECContentOrchestrationPlan.self, from: data)

        XCTAssertEqual(plan.schemaVersion, 1)
        XCTAssertEqual(plan.brief.mode, .tutorial)
        XCTAssertEqual(plan.brief.language, "zh-CN")
        XCTAssertTrue(plan.brief.preserveNaturalPauses)
    }

    func testEvidenceUsabilityRejectsInvalidTimingAndEmptyID() {
        XCTAssertFalse(SRECEvidence(id: "", kind: .audio, start: 0, duration: 1).isUsable)
        XCTAssertFalse(SRECEvidence(id: "bad", kind: .audio, start: -1, duration: 1).isUsable)
        XCTAssertFalse(SRECEvidence(id: "bad", kind: .audio, start: 0, duration: 0).isUsable)
        XCTAssertTrue(SRECEvidence(id: "ok", kind: .audio, start: 0, duration: 1).isUsable)
    }

    func testLegacyContentModeValuesRemainStable() {
        XCTAssertEqual(SRECContentMode.tutorial.rawValue, "tutorial")
        XCTAssertEqual(SRECContentMode.productIntroduction.rawValue, "productIntroduction")
        XCTAssertEqual(SRECContentMode.projectIntroduction.rawValue, "projectIntroduction")
        XCTAssertEqual(SRECContentMode.talkingHead.rawValue, "talkingHead")
    }
}
