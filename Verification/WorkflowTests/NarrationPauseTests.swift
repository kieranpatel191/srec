import Foundation
import RecorderCore
import XCTest
@testable import SRECApp

final class NarrationPauseTests: XCTestCase {
    func testQuietRangeReviewProtectsMouseDemonstrationAndSubtitles() throws {
        let range = try XCTUnwrap(MediaTimeRange(start: 0, duration: 12))
        let motion = [PointerEventRecord(time: 4.3, location: .init(x: 0.22, y: 0.5), kind: .move),
                      PointerEventRecord(time: 4.6, location: .init(x: 0.68, y: 0.5), kind: .move)]
        let plan = try ProjectTimelineMediaPlan(sourceSequence: .fullRecording, sources: [
            RecordingSource.primaryID: .init(manifest: nil, videoRange: range, systemAudioRange: range, pointerEvents: motion)
        ])
        var project = RecorderProject()
        project.timeline.subtitleCues = [.init(timing: .init(startTime: 7.5, duration: 0.35), text: "讲解")]
        let audible = NarrationPauseReview.audibleRecordingRanges(in: plan, project: project)
        let gaps = [(1.0, 2.0), (4.0, 2.5), (7.0, 2.0), (10.0, 0.7)].compactMap { MediaTimeRange(start: $0, duration: $1) }
        let rows = NarrationPauseReview.proposals(gaps: gaps, audible: audible, plan: plan, timeline: project.timeline)
        XCTAssertEqual(rows.map(\.preserve), [false, true, true])
        XCTAssertEqual(rows[0].cut.start, 1.15, accuracy: 0.0001)
        XCTAssertEqual(rows[0].cut.duration, 1.7, accuracy: 0.0001)
        XCTAssertTrue(NarrationPauseReview.proposals(gaps: [range], audible: audible, plan: plan, timeline: project.timeline).isEmpty)
        project.audio.isSystemMuted = true
        XCTAssertTrue(NarrationPauseReview.audibleRecordingRanges(in: plan, project: project).isEmpty)
    }

    @MainActor
    func testSelectedCutsRippleTogetherAndUndoAsOne() throws {
        let history = UndoManager()
        history.groupsByEvent = false
        let durations = [RecordingSource.primaryID: 12.0]
        var project = RecorderProject()
        project.timeline.subtitleCues = [.init(timing: .init(startTime: 9, duration: 1), text: "手工校对过的讲解")]
        let store = EditorStore(document: .init(project: project), undoManager: history)
        let result = try TimelineRangeRemoval.apply(descending: [(5.0, 7.0), (1.0, 2.3)], to: project, durations: durations)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.duration, 8.7, accuracy: 0.0001)
        XCTAssertEqual(result.timeline.subtitleCues[0].timing.startTime, 5.7, accuracy: 0.0001)
        XCTAssertEqual(store.project.timeline, project.timeline)
        history.beginUndoGrouping()
        try store.replaceTimeline(with: result.timeline, actionName: "精简停顿")
        history.endUndoGrouping()
        history.undo()
        XCTAssertEqual(store.project.timeline, project.timeline)
        XCTAssertFalse(history.canUndo)
        history.redo()
        XCTAssertEqual(store.project.timeline, result.timeline)
    }

    func testAutoEditorRetainedOffsetsAreInOriginalProgrammeTime() throws {
        let json = Data(#"{"version":"3","timebase":"100/1","a":[[{"start":0,"offset":10,"dur":100},{"start":100,"offset":350,"dur":50}]]}"#.utf8)
        let gaps = try AutoEditorEngine.quietRanges(decisionList: json, duration: 4.5)
        XCTAssertEqual(gaps, [.init(start: 0, duration: 0.1)!, .init(start: 1.1, duration: 2.4)!, .init(start: 4, duration: 0.5)!])
    }
}
