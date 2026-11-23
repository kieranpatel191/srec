import XCTest
@testable import SRECApp

final class ContentSkillRegistryTests: XCTestCase {
    func testRegistryHasOneStableSkillPerContentMode() {
        let skills = SRECContentSkillRegistry.all

        XCTAssertEqual(skills.count, SRECContentMode.allCases.count)
        XCTAssertEqual(Set(skills.map(\.mode)).count, skills.count)
        XCTAssertEqual(Set(skills.map(\.id)).count, skills.count)
        XCTAssertTrue(skills.allSatisfy { $0.version >= 1 && !$0.title.isEmpty && !$0.summary.isEmpty })
    }

    func testEachSkillDeclaresAUsefulNativeFallback() {
        for mode in SRECContentMode.allCases {
            let skill = SRECContentSkillRegistry.skill(for: mode)

            XCTAssertTrue(skill.nativeFallback.enabled)
            XCTAssertFalse(skill.nativeFallback.label.isEmpty)
            XCTAssertTrue(skill.nativeFallback.preservedCapabilities.contains(.captions))
            XCTAssertTrue(skill.supports(SRECContentSkillCapability.captions))
            XCTAssertGreaterThan(skill.maximumMotionCount, 0)
            XCTAssertLessThanOrEqual(skill.maximumMotionCount, 8)
            XCTAssertFalse(skill.beatOrder.isEmpty)
            XCTAssertFalse(skill.preferredVisualIntents.isEmpty)
        }
    }

    func testTalkingHeadUsesAConservativeMotionBudget() {
        XCTAssertEqual(SRECContentSkillRegistry.maximumMotionCount(for: .talkingHead), 3)
        XCTAssertFalse(SRECContentSkillRegistry.supports(.steps, mode: .talkingHead))
        XCTAssertTrue(SRECContentSkillRegistry.supports(.lowerThird, mode: .talkingHead))
        XCTAssertTrue(SRECContentSkillRegistry.supports(.architecture, mode: .projectIntroduction))
    }

    func testDescriptorRoundTripsWithoutLosingPluginOrFallbackMetadata() throws {
        let original = SRECContentSkillRegistry.skill(for: .projectIntroduction)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SRECContentSkillDescriptor.self, from: data)

        XCTAssertEqual(decoded, original)
        XCTAssertTrue(decoded.optionalPluginIDs.contains("openmotion"))
        XCTAssertTrue(decoded.nativeFallback.preservedCapabilities.contains(.architecture))
    }
}
