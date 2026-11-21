import Foundation
import RecorderCore
import XCTest
@testable import SRECApp

final class ProductionWorkspaceTests: XCTestCase {
    func testOriginalCaptionWinsOverRecognizedCopyAndSelectionKeepsClipIdentity() throws {
        let package = FileManager.default.temporaryDirectory
        let caption = SubtitleCue(timing: .init(startTime: 12, duration: 2), text: "核对声音", secondaryText: "Check the sound")
        let clip = VideoClip(timing: .init(startTime: 59, duration: 3),
            sourcePath: MotionSceneEngine.path(kind: .chapter, id: UUID()))
        var project = RecorderProject()
        project.timeline.subtitleCues = [caption]
        project.timeline.videoClips = [clip]
        let narration = [SOPCCardNarration(start: 12, end: 14, text: caption.text), .init(start: 25, end: 26, text: "导出工作台")]
        let items = ProductionOutlineItem.build(project: project, package: package, map: nil, narration: narration)
        XCTAssertEqual(items.map(\.time), [12, 25, 59])
        XCTAssertEqual(items.first?.selection, .subtitle(caption.id))
        XCTAssertTrue(try XCTUnwrap(items.first).matches("sound"))
        XCTAssertEqual(items.last?.selection, .videoClip(clip.id))
        project.timeline.videoClips[0].timing.startTime -= 3
        let trimmed = ProductionOutlineItem.build(project: project, package: package, map: nil, narration: [])
        XCTAssertEqual(trimmed.last?.timestamp, "00:56")
        XCTAssertEqual(trimmed.last?.id, clip.id.uuidString)
    }

    func testCachedNarrationRequiresMatchingCutLanguageAndEngine() throws {
        let package = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: package) }
        let record = ProductionNarrationIndex.Record(version: 1, basis: "beforeCut", language: "zh-CN", offline: true,
            cues: [.init(start: 1, end: 2, text: "打开素材")], includesCaptions: false, includesRecognition: true)
        try ProductionNarrationIndex.write(record, in: package)
        func read(_ key: String, _ lang: String, _ offline: Bool) -> ProductionNarrationIndex.Record? {
            ProductionNarrationIndex.read(in: package, basis: key, language: lang, offline: offline)
        }
        XCTAssertEqual(read("beforeCut","zh-CN",true)?.cues, record.cues)
        XCTAssertNil(read("afterCut","zh-CN",true))
        XCTAssertNil(read("beforeCut","en-US",true))
        XCTAssertNil(read("beforeCut","zh-CN",false))
        try Data("damaged".utf8).write(to: ProductionNarrationIndex.file(in: package))
        XCTAssertNil(read("beforeCut","zh-CN",true))
    }
}
