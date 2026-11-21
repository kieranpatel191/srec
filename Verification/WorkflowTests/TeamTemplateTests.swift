import Foundation
import XCTest
@testable import SRECApp

final class TeamTemplateTests: XCTestCase {
    private func fixture(at root: URL) throws -> URL {
        let folder = root.appendingPathComponent("Source")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("bundle"), withIntermediateDirectories: true)
        let manifest = ##"{"version":1,"name":"演示","compositionId":"Demo","fields":[{"key":"title","label":"标题","type":"text","default":"预览"},{"key":"accent","label":"颜色","type":"color","default":"#667788"}]}"##
        try manifest.write(to: folder.appendingPathComponent("srec-template.json"), atomically: true, encoding: .utf8)
        try Data("<script src='./app.js'></script>".utf8).write(to: folder.appendingPathComponent("bundle/index.html"))
        try Data("window.test=true".utf8).write(to: folder.appendingPathComponent("bundle/app.js"))
        return folder
    }

    func testLibraryImportsOnlyBuiltFilesAndReusesIdenticalImports() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let source = try fixture(at: root), library = root.appendingPathComponent("library")
        try Data("{}".utf8).write(to: source.appendingPathComponent("package.json"))
        let first = try TeamTemplateLibrary.importPackage(at: source, library: library)
        let same = try TeamTemplateLibrary.importPackage(at: source, library: library)
        XCTAssertEqual(first.id, same.id)
        XCTAssertFalse(fm.fileExists(atPath: first.directory.appendingPathComponent("package.json").path))
        XCTAssertEqual(try first.resolved(["accent":"00eeAA","ignored":"discard"]), ["title":"预览","accent":"#00EEAA"])
        XCTAssertThrowsError(try first.resolved(["accent":"invalid"]))
        try Data("window.test=false".utf8).write(to: source.appendingPathComponent("bundle/app.js"))
        let newer = try TeamTemplateLibrary.importPackage(at: source, library: library)
        XCTAssertNotEqual(first.id, newer.id)
        XCTAssertEqual(try TeamTemplateLibrary.templates(library: library).count, 2)
    }

    func testImportedBundleRemovesBuildPathsAndOnlyDebugSourceMaps() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let source = try fixture(at: root), library = root.appendingPathComponent("library")
        let bundle = source.appendingPathComponent("bundle"), entry = bundle.appendingPathComponent("index.html")
        let maps = ["app.js.map", "design.css.map"]
        let preserved = ["route.map", "brand.png", "font.woff2", "main.css", "app.js"]
        let bytes = Data([3, 28, 129])
        for name in maps + preserved { try bytes.write(to: bundle.appendingPathComponent(name)) }
        let original = #"""
        <script>window.remotion_cwd = "/Users/sample/Studio";</script>
        <script>window.remotion_cwd = "C:\\Users\\Example";</script>
        <script>window.remotion_cwd = "./relative";</script>
        <script>window.keep = "/sample/resource";</script>
        <script src="./app.js"></script>
        """#
        try original.write(to: entry, atomically: true, encoding: .utf8)
        let item = try TeamTemplateLibrary.importPackage(at: source, library: library)
        let cleaned = item.directory.appendingPathComponent("bundle")
        let html = try String(contentsOf: cleaned.appendingPathComponent("index.html"), encoding: .utf8)
        let expected = original.replacingOccurrences(of: #""/Users/sample/Studio""#, with: "null")
            .replacingOccurrences(of: #""C:\\Users\\Example""#, with: "null")
        XCTAssertEqual(html, expected)
        XCTAssertEqual(try String(contentsOf: entry, encoding: .utf8), original)
        for name in maps { XCTAssertFalse(fm.fileExists(atPath: cleaned.appendingPathComponent(name).path)) }
        for name in preserved { XCTAssertEqual(try Data(contentsOf: cleaned.appendingPathComponent(name)), bytes) }
        let again = try TeamTemplateLibrary.importPackage(at: source, library: library)
        XCTAssertEqual(item.id, again.id)
    }

    func testProjectAssetsResolveInsideRenamedPackageWithOrWithoutDirectoryHint() {
        let parent = FileManager.default.temporaryDirectory
        let folder = parent.appendingPathComponent(UUID().uuidString + ".dogscproject", isDirectory: false)
        let asset = "assets/srec-team/version/render.mp4"
        XCTAssertEqual(ProjectFiles.url(asset, in: folder).path, folder.path + "/" + asset)
        XCTAssertEqual(ProjectFiles.url(asset, in: URL(fileURLWithPath: folder.path, isDirectory: true)).path,
                       folder.path + "/" + asset)
        XCTAssertEqual(ProjectFiles.url("/external/sample.mp4", in: folder).path, "/external/sample.mp4")
    }

    func testInvalidAndEscapingImportsNeverAppearInLibrary() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let source = try fixture(at: root), library = root.appendingPathComponent("library")
        let bundle = source.appendingPathComponent("bundle")
        let entry = bundle.appendingPathComponent("index.html"), link = bundle.appendingPathComponent("escape")
        try fm.createSymbolicLink(at: link, withDestinationURL: source)
        XCTAssertThrowsError(try TeamTemplateLibrary.importPackage(at: source, library: library))
        try fm.removeItem(at: link)
        for ref in ["../outside.js", "%2E%2E/outside.js", "https://example.org/external.js", "file:///external.js", "//elsewhere.invalid/a.js", "missing.js"] {
            try Data("<script src='\(ref)'></script>".utf8).write(to: entry)
            XCTAssertThrowsError(try TeamTemplateLibrary.importPackage(at: source, library: library), ref)
        }
        try Data("{}".utf8).write(to: source.appendingPathComponent("srec-template.json"))
        XCTAssertThrowsError(try TeamTemplateLibrary.importPackage(at: source, library: library))
        XCTAssertTrue(try TeamTemplateLibrary.templates(library: library).isEmpty)
    }
}
