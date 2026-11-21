import Foundation
import RecorderCore
import XCTest
@testable import SRECApp

final class TutorialRecipeWorkspaceTests: XCTestCase {
    private func temporaryPackage() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testReviewedDraftSurvivesMovingPackageAndConflictingWriter() throws {
        let root = try temporaryPackage()
        let package = root.appendingPathComponent("原稿.dogscproject")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let item = TutorialRecipeItem(kind: .step, start: 23.4, title: "手改的标题", detail: "", evidence: "手改以前的原话", isSelected: false)
        let draft = TutorialProductionDraft(recipe: .concise, prompt: "留下交付步骤", items: [item], focused: item.id,
                                            timeInputs: [item.id: "23.40"], basis: "签名")
        let first = try XCTUnwrap(TutorialRecipeWorkspace.save(draft, in: package, replacing: nil))
        let moved = root.appendingPathComponent("副本.dogscproject")
        try FileManager.default.moveItem(at: package, to: moved)
        let restored = try XCTUnwrap(TutorialRecipeWorkspace.read(in: moved))
        XCTAssertEqual(restored.draft, draft)
        var latest = draft
        latest.items[0].isSelected = true
        let second = try TutorialRecipeWorkspace.save(latest, in: moved, replacing: first)
        XCTAssertThrowsError(try TutorialRecipeWorkspace.save(draft, in: moved, replacing: first))
        XCTAssertThrowsError(try TutorialRecipeWorkspace.save(nil, in: moved, replacing: first))
        XCTAssertEqual(try TutorialRecipeWorkspace.read(in: moved)?.draft, latest)
        XCTAssertTrue(TutorialRecipeWorkspace.hasDraft(in: moved))
        try TutorialRecipeWorkspace.save(nil, in: moved, replacing: second)
        XCTAssertFalse(TutorialRecipeWorkspace.hasDraft(in: moved))
    }

    func testDamagedSidecarCanBeBackedUpWithoutReplacingValidWork() throws {
        let package = try temporaryPackage()
        let broken = Data("future / damaged format".utf8)
        try broken.write(to: TutorialRecipeWorkspace.url(in: package))
        XCTAssertThrowsError(try TutorialRecipeWorkspace.save(.init(prompt: "草稿"), in: package, replacing: nil))
        try TutorialRecipeWorkspace.preserveUnreadableDraft(in: package)
        let files = try FileManager.default.contentsOfDirectory(at: package, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(files.first)), broken)
        let first = try TutorialRecipeWorkspace.save(.init(prompt: "新草稿"), in: package, replacing: nil)
        try TutorialRecipeWorkspace.preserveUnreadableDraft(in: package)
        XCTAssertEqual(try TutorialRecipeWorkspace.read(in: package)?.token, first)
    }

    func testStableBasisTracksSourceNarrationAndTimingAcrossCopies() throws {
        let package = try temporaryPackage()
        let movie = package.appendingPathComponent("source.mp4")
        try Data("source".utf8).write(to: movie)
        var project = RecorderProject(media: .init(screen: .init(relativePath: "source.mp4")))
        let first = try TutorialRecipeWorkspace.basis(project: project, package: package, duration: 61.4)
        func signature() throws -> String {
            try TutorialRecipeWorkspace.basis(project: project, package: package, duration: 61.4)
        }
        project.title = "改名"
        XCTAssertEqual(try signature(), first)
        let copy = try temporaryPackage()
        try FileManager.default.copyItem(at: movie, to: copy.appendingPathComponent("source.mp4"))
        XCTAssertEqual(try TutorialRecipeWorkspace.basis(project: project, package: copy, duration: 61.4), first)
        let relevant = try TutorialRecipeWorkspace.basis(project: project, package: package, duration: 61.4, includeOccupied: false)
        let clip = AnimationClip(timing: .init(startTime: 2, duration: 3), sourcePath: "assets/srec-tutorial/abc/步骤标签.dmhtml")
        project.timeline.animationClips.append(clip)
        XCTAssertEqual(try TutorialRecipeWorkspace.basis(project: project, package: package, duration: 61.4, includeOccupied: false), relevant)
        XCTAssertNotEqual(try signature(), first)
        project.timeline.animationClips.removeAll()
        project.audio.isMicrophoneMuted.toggle()
        XCTAssertNotEqual(try signature(), first)
        project.audio.isMicrophoneMuted.toggle()
        project.timeline.sourceSequence = .edited([.init(sourceStart: 3, sourceDuration: 58.4)])
        XCTAssertNotEqual(try signature(), first)
        project.timeline.sourceSequence = .fullRecording
        try Data("replacement audio and video".utf8).write(to: movie)
        XCTAssertNotEqual(try signature(), first)
    }

    func testSavedRecipeHasOnlyReusableInputsAndUpdatesByIdentity() throws {
        let library = try temporaryPackage()
        let preset = try SavedTutorialRecipe.save(name: " 演示 ", recipe: .concise, prompt: "突出交付", in: library)
        let bytes = try Data(contentsOf: library.appendingPathComponent(preset.id.uuidString + ".json"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["id", "name", "recipe", "prompt"])
        XCTAssertEqual(try SavedTutorialRecipe.all(in: library), [preset])
        XCTAssertThrowsError(try SavedTutorialRecipe.save(name: "演示", recipe: .concise, prompt: "别的要求", in: library))
        let updated = try SavedTutorialRecipe.save(name: "演示", recipe: .walkthrough, prompt: "更新要求", updating: preset.id, in: library)
        XCTAssertEqual(try SavedTutorialRecipe.all(in: library), [updated])
        XCTAssertEqual(updated.id, preset.id)
    }

    @MainActor func testApplyReceiptIsRecoverableOnEitherSideOfCommit() async throws {
        let package = try temporaryPackage()
        let store = EditorStore(document: .init(project: .init()))
        let item = TutorialRecipeItem(kind: .step, start: 1, title: "步骤", detail: "", evidence: "点击")
        var draft = TutorialProductionDraft(prompt: "步骤", items: [item])
        var token = try TutorialRecipeWorkspace.save(draft, in: package, replacing: nil)
        try await TutorialRecipeApplication.apply([item], in: store, package: package, expectedRevision: store.revision, duration: 10,
            beforeCommit: { ids in
                draft.committing = ids
                token = try TutorialRecipeWorkspace.save(draft, in: package, replacing: token)
                XCTAssertFalse(draft.isCommitted(in: store.project.timeline))
            })
        let recovered = try XCTUnwrap(TutorialRecipeWorkspace.read(in: package)?.draft)
        XCTAssertTrue(recovered.isCommitted(in: store.project.timeline))
        XCTAssertFalse(recovered.isCommitted(in: .init()))
        try TutorialRecipeWorkspace.save(nil, in: package, replacing: token)
        XCTAssertFalse(TutorialRecipeWorkspace.hasDraft(in: package))
    }
}
