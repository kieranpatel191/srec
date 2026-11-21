import XCTest
@testable import SRECApp

final class TutorialRecipeNarrationTests: XCTestCase {
    func testNestedCaptionsDoNotTriggerAnotherTranscription() {
        let cues = [
            SOPCCardNarration(start: 0, end: 24, text: "Full explanation"),
            SOPCCardNarration(start: 2, end: 3, text: "Speaker name"),
            SOPCCardNarration(start: 24, end: 30, text: "Final step")
        ]
        XCTAssertFalse(TutorialRecipeNarration.needsRecognition(cues: cues, duration: 30))
    }

    func testOpeningCaptionLeavesRemainingNarrationToAnalyze() {
        let title = SOPCCardNarration(start: 1, end: 4, text: "Welcome")
        XCTAssertTrue(TutorialRecipeNarration.needsRecognition(cues: [title], duration: 70))
        XCTAssertTrue(TutorialRecipeNarration.needsRecognition(cues: [], duration: 7))
    }
}
