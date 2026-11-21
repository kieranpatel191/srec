import Foundation
import XCTest
@testable import SRECApp

final class ProjectVideoImportTests: XCTestCase {
    func testConcurrentImportsAreIndependentAndPreserveOriginal() async throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        let video = directory.appendingPathComponent("讲解.mp4")
        try AudioToneFixture.runFFmpeg([
            "-f", "lavfi", "-i", "color=c=blue:s=160x90:r=30:d=1",
            "-f", "lavfi", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000",
            "-t", "1", "-c:v", "libx264", "-c:a", "aac", video.path
        ])
        let original = try Data(contentsOf: video)
        let projects = directory.appendingPathComponent("Projects")
        async let first = ProjectVideoImport.create(from: video, in: projects)
        async let second = ProjectVideoImport.create(from: video, in: projects)
        let results = try await [first, second]
        XCTAssertEqual(Set(results.map(\.lastPathComponent)), ["讲解.dogscproject", "讲解-2.dogscproject"])
        for package in results {
            let loaded = try ProjectOpenSnapshot.load(at: package)
            let copy = try XCTUnwrap(loaded.recordingURL)
            XCTAssertTrue(copy.path.hasPrefix(package.path + "/"))
            XCTAssertTrue(loaded.project.capture.recordsSystemAudio)
            XCTAssertEqual(try Data(contentsOf: copy), original)
        }
        XCTAssertEqual(try Data(contentsOf: video), original)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: projects.path).count, 2)
    }
}
