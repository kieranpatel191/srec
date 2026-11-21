import RecorderCore
import XCTest
@testable import SRECApp

final class SOPCCardSamplingTests: XCTestCase {
    func testHourLongTutorialSamplesLocalPairsThroughTheLastMinute() throws {
        let map = try TimelineMap(sourceSequence: .fullRecording, sourceDurations: [RecordingSource.primaryID: 3600])
        func cues(every interval: Int) -> [SOPCCardNarration] {
            stride(from: 0, to: 3600, by: interval).map {
                let start = Double($0) + 0.73
                return .init(start: start, end: start + 2, text: "讲解")
            }
        }
        let regular = cues(every: 6)
        let times = SOPCCardAnalysis.sampleTimes(map: map, narration: regular)
        XCTAssertLessThanOrEqual(times.count, 224)
        func hasFrame(at cue: SOPCCardNarration) -> Bool {
            times.contains { abs($0 - (cue.start + 0.65)) < 0.45 }
        }
        let pairs = zip(regular, regular.dropFirst()).filter { hasFrame(at: $0) && hasFrame(at: $1) }
        for start in stride(from: 0, to: 3600, by: 300) {
            XCTAssertTrue(pairs.contains { (Double(start)..<Double(start + 300)).contains($0.0.start) })
        }
        XCTAssertTrue(pairs.contains { $0.0.start < 60 })
        XCTAssertTrue(pairs.contains { $0.1.start > 3540 })

        let sparse = cues(every: 45)
        let isolated = SOPCCardAnalysis.sampleTimes(map: map, narration: sparse)
        let speechFrames = sparse.filter { cue in isolated.contains { abs($0 - (cue.start + 0.65)) < 0.45 } }
        XCTAssertEqual(speechFrames.count, 48)
    }
}
