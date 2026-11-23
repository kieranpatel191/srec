import RecorderCore
import XCTest
@testable import SRECApp

final class CompositionHealthReportTests: XCTestCase {
    func testReportsZoomHiddenByFullScreenCard() {
        var project = RecorderProject()
        let card = VideoClip(
            timing: .init(startTime: 10, duration: 3),
            sourcePath: MotionSceneEngine.path(kind: .chapter, id: UUID())
        )
        project.timeline.videoClips = [card]
        project.timeline.zoomClips = [ZoomAnimationClip(
            startTime: 10.5, endTime: 12.5, scale: 1.2,
            focus: .init(x: 0.5, y: 0.5), origin: .automatic,
            easing: .spring, enterDuration: 0.3, exitDuration: 0.3
        )]

        let report = CompositionHealthReport.inspect(project: project, duration: 20)

        XCTAssertTrue(report.issues.contains { $0.id.hasPrefix("zoom-hidden-") })
        XCTAssertFalse(report.isHealthy)
    }

    func testReportsOverlappingAndOutOfRangeSubtitles() {
        var project = RecorderProject()
        project.timeline.subtitleCues = [
            .init(timing: .init(startTime: 1, duration: 2), text: "第一句"),
            .init(timing: .init(startTime: 2.5, duration: 1), text: "第二句"),
            .init(timing: .init(startTime: 19, duration: 3), text: "超出")
        ]

        let report = CompositionHealthReport.inspect(project: project, duration: 20)

        XCTAssertTrue(report.issues.contains { $0.id.hasPrefix("subtitle-overlap-") })
        XCTAssertTrue(report.blockingIssues.contains { $0.id.hasPrefix("subtitle-out-of-range-") })
    }
}
