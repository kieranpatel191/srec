import RecorderCore
import XCTest
@testable import SRECApp

final class EditorialConflictResolverTests: XCTestCase {
    func testMotionMovesAfterFullScreenChapterInsteadOfBeingHidden() throws {
        let candidate = ZoomAnimationClip(
            startTime: 21.11, endTime: 23.51, scale: 1.2,
            focus: .init(x: 0.5, y: 0.5), origin: .automatic,
            easing: .spring, enterDuration: 0.55, exitDuration: 0.55)
        let chapter = OverlayTiming(startTime: 21.11, duration: 3)

        let resolved = try XCTUnwrap(EditorialConflictResolver.visibleMotion(
            candidate, avoiding: [chapter], duration: 30))

        XCTAssertEqual(resolved.startTime, 24.11, accuracy: 0.0001)
        XCTAssertEqual(resolved.endTime, 26.51, accuracy: 0.0001)
        XCTAssertGreaterThanOrEqual(resolved.duration, EditorialConflictResolver.minimumMotionDuration)
    }

    func testMotionIsDroppedWhenNoVisibleWindowRemains() {
        let candidate = ZoomAnimationClip(
            startTime: 10, endTime: 13, scale: 1.2,
            focus: .init(x: 0.5, y: 0.5), origin: .automatic,
            easing: .spring, enterDuration: 0.55, exitDuration: 0.55)
        let reserved = [OverlayTiming(startTime: 0, duration: 30)]

        XCTAssertNil(EditorialConflictResolver.visibleMotion(candidate, avoiding: reserved, duration: 30))
    }

    func testBatchKeepsMotionCandidatesSeparatedFromEachOther() {
        let candidates = [
            ZoomAnimationClip(startTime: 2, endTime: 5, origin: .automatic),
            ZoomAnimationClip(startTime: 4, endTime: 7, origin: .automatic),
        ]

        let resolved = EditorialConflictResolver.visibleMotions(candidates, avoiding: [], duration: 20)

        XCTAssertEqual(resolved.count, 2)
        XCTAssertFalse(resolved[0].startTime < resolved[1].endTime && resolved[1].startTime < resolved[0].endTime)
    }
}

final class SubtitleQualityPassTests: XCTestCase {
    func testRemovesFillersAndMergesAdjacentUnfinishedCues() {
        let cues = [
            SubtitleCue(timing: .init(startTime: 1, duration: 1), text: "嗯   先打开"),
            SubtitleCue(timing: .init(startTime: 2.05, duration: 1), text: "设置面板"),
            SubtitleCue(timing: .init(startTime: 5, duration: 1), text: "然后导出。"),
        ]

        let normalized = SubtitleQualityPass.normalize(cues)

        XCTAssertEqual(normalized.count, 2)
        XCTAssertEqual(normalized[0].timing.startTime, 1, accuracy: 0.0001)
        XCTAssertEqual(normalized[0].timing.endTime, 3.05, accuracy: 0.0001)
        XCTAssertFalse(normalized[0].text.hasPrefix("嗯"))
        XCTAssertTrue(normalized[0].text.contains("打开"))
    }
}
