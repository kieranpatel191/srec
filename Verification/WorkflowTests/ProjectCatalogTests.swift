import Foundation
import XCTest
@testable import SRECApp

final class ProjectCatalogTests: XCTestCase {
    func testLibraryIncludesOlderAndLegacyProjectsAndOnlyDirectChildren() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        var expected = Set<String>()
        for index in 0..<24 {
            let name = "Sample \(index)." + (index == 0 ? "silkyproject" : "dogscproject")
            let url = folder.appendingPathComponent(name)
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            try Data("{}".utf8).write(to: url.appendingPathComponent("project.json"))
            expected.insert(name)
        }
        let nested = folder.appendingPathComponent("Exports/nested.dogscproject")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let recoveryOnly = folder.appendingPathComponent("Interrupted.dogscproject")
        try fm.createDirectory(at: recoveryOnly, withIntermediateDirectories: false)

        let candidates = try ProjectStore.savedPackageURLs(in: folder)
        XCTAssertTrue(candidates.contains { $0.lastPathComponent == recoveryOnly.lastPathComponent })
        XCTAssertEqual(Set(candidates.filter(ProjectStore.isProjectPackage).map(\.lastPathComponent)), expected)
        let ordered = ["Sample 4.dogscproject", "Sample 4.dogscproject", "absent.dogscproject", "Sample 0.silkyproject"]
            .map { folder.appendingPathComponent($0).path }
        XCTAssertEqual(ProjectStore.recentProjectURLs(paths: ordered, limit: 20).map(\.lastPathComponent),
                       ["Sample 4.dogscproject", "Sample 0.silkyproject"])
        XCTAssertEqual(ProjectStore.recentProjectURLs(paths: ordered, limit: 1).count, 1)
        XCTAssertTrue(ProjectStore.recentProjectURLs(paths: [], limit: 20).isEmpty)
        XCTAssertTrue(try ProjectStore.savedPackageURLs(in: folder.appendingPathComponent("absent")).isEmpty)
    }
}
