import Foundation
import RecorderCore
import XCTest
@testable import SRECApp

final class ProjectDeliveryTests: XCTestCase {
    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    func testReopeningAndRenamingPreserveHistoryButCopiesAndReplacementsStaySeparate() throws {
        let root = try directory()
        let project = root.appendingPathComponent("Lesson.dogscproject", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let ledgerURL = root.appendingPathComponent("Ledger", isDirectory: true)
        let ledger = ProjectDeliveryLedger(directory: ledgerURL)
        let file = root.appendingPathComponent("Tutorial.mp4")
        try Data("verified".utf8).write(to: file)
        let info = ExportedMediaInfo(duration: 20, hasVideo: true, hasAudio: true, byteCount: 8)
        let receipt = try ProjectDeliveryReceipt(outputURL: file, media: info, isSelection: true)
        try ledger.record(receipt, for: project)

        let movedProject = root.appendingPathComponent("Renamed.dogscproject", isDirectory: true)
        try FileManager.default.moveItem(at: project, to: movedProject)
        try FileManager.default.copyItem(at: movedProject, to: project)
        let reopened = ProjectDeliveryLedger(directory: ledgerURL)
        XCTAssertNil(reopened.latest(for: project))
        let record = try XCTUnwrap(reopened.latest(for: movedProject))
        XCTAssertEqual(record.id, receipt.id)
        XCTAssertTrue(record.isSelection)
        XCTAssertEqual(record.media, info)
        let movedFile = root.appendingPathComponent("Renamed.mp4")
        try FileManager.default.moveItem(at: file, to: movedFile)
        XCTAssertEqual(record.resolvedURL()?.standardizedFileURL.path, movedFile.standardizedFileURL.path)
        // Same name and byte length cannot turn a replacement into the verified output.
        try Data("different".prefix(8).utf8).write(to: movedFile, options: .atomic)
        try Data("replaced".utf8).write(to: file)
        XCTAssertNil(record.resolvedURL())
    }

    func testRejectsMissingSoundTruncatedFileAndWrongKindBeforePublication() async throws {
        let root = try directory()
        let file = root.appendingPathComponent("silent.mp4")
        try AudioToneFixture.runFFmpeg(["-f", "lavfi", "-i", "color=c=blue:s=128x72:r=30:d=1",
                                        "-c:v", "libx264", "-pix_fmt", "yuv420p", file.path])
        let silent = try await ExportedMediaInfo.inspect(file, kind: .video, expectedDuration: 1,
                                                         requiresAudio: false, frameRate: 30)
        XCTAssertTrue(silent.hasVideo)
        XCTAssertFalse(silent.hasAudio)
        let cases: [(ExportOutputKind, Double, Bool)] = [(.video, 1, true), (.video, 2, false), (.audio, 1, true)]
        for (kind, duration, audio) in cases {
            do {
                _ = try await ExportedMediaInfo.inspect(file, kind: kind, expectedDuration: duration,
                                                        requiresAudio: audio, frameRate: 30)
                XCTFail("Expected export verification to reject \(kind), \(duration), \(audio)")
            } catch is VideoExporterError {}
        }
    }

    func testOnlyOneParallelPublicationCanClaimAnOutputName() async throws {
        let root = try directory()
        let output = root.appendingPathComponent("export.mp4")
        let workers = try (0..<8).map { number in
            let temporary = ExportFileTransaction.makeTemporaryURL(for: output)
            try Data([UInt8(number)]).write(to: temporary)
            return (temporary, number)
        }
        var winners: [Int] = []
        await withTaskGroup(of: Int?.self) { group in
            for (temporary, number) in workers {
                group.addTask {
                    do {
                        try ExportFileTransaction.promote(temporaryURL: temporary, to: output, allowsReplacement: false)
                        return number
                    } catch { return nil }
                }
            }
            for await winner in group {
                if let winner { winners.append(winner) }
            }
        }
        XCTAssertEqual(winners.count, 1)
        XCTAssertEqual(try Data(contentsOf: output), Data([UInt8(try XCTUnwrap(winners.first))]))
    }
}
