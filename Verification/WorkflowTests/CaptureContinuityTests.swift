import Foundation
import RecorderCore
import XCTest
@testable import SRECApp

final class CaptureContinuityTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func interrupted(in folder: URL, name: String, goodVideo: Bool = true) throws -> RecordingSession {
        let session = RecordingSession(packageURL: folder.appendingPathComponent(name + ".dogscproject", isDirectory: true))
        for directory in ["media", "recovery"] {
            try FileManager.default.createDirectory(at: session.packageURL.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        let screen = session.recordingURL(relativePath: "media/screen-0001.mp4")
        if goodVideo {
            try AudioToneFixture.runFFmpeg(["-f", "lavfi", "-i", "color=s=96x64:r=12:d=1",
                "-f", "lavfi", "-i", "sine=frequency=440:duration=1", "-c:v", "libx264", "-c:a", "aac", "-shortest", screen.path])
        } else {
            try Data(repeating: 42, count: 4096).write(to: screen)
        }
        try ProjectStore.writeRecoveryManifest(state: "recording", session: session, frameRate: .fps30)
        return session
    }

    func testArchiveOnlySelectedManifestOnlyProjectWithoutClobberingAnotherTake() async throws {
        let root = try folder()
        let first = try interrupted(in: root, name: "其他")
        let selected = try interrupted(in: root, name: "教程")
        let archive = root.appendingPathComponent("saved")
        let occupied = archive.appendingPathComponent(selected.packageURL.lastPathComponent)
        try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: true)
        let marker = occupied.appendingPathComponent("existing")
        try Data([7]).write(to: marker)
        let captured = try Data(contentsOf: selected.recordingURL(relativePath: "media/screen-0001.mp4"))
        let snapshot = try await RecordingRecovery.recover(at: selected.packageURL, archiveFolder: archive)
        XCTAssertEqual(snapshot.normalizedURL.deletingPathExtension().lastPathComponent, "教程-2")
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(snapshot.recordingURL)), captured)
        XCTAssertEqual(try Data(contentsOf: marker), Data([7]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: selected.packageURL.path))
        XCTAssertEqual(ProjectStore.recoveryManifest(at: first.packageURL)?.state, "recording")
        XCTAssertEqual(ProjectStore.recoveryManifest(at: snapshot.normalizedURL)?.state, "recovered")
        let signal = try await RecordedAudioSignal.inspect(snapshot.recordingURL)
        XCTAssertEqual(signal, .present)
    }

    func testInvalidAndActivePackagesRetainOriginalState() async throws {
        let root = try folder()
        let archive = root.appendingPathComponent("saved")
        let active = try interrupted(in: root, name: "录制中")
        let invalid = try interrupted(in: root, name: "不可播放", goodVideo: false)
        let lease = try RecordingPackageLease(at: active.packageURL)
        defer { withExtendedLifetime(lease) {} }
        for session in [active, invalid] {
            do {
                _ = try await RecordingRecovery.recover(at: session.packageURL, archiveFolder: archive)
                XCTFail("A locked or invalid recording must not be archived.")
            } catch is RecordingRecovery.Failure { }
            XCTAssertEqual(ProjectStore.recoveryManifest(at: session.packageURL)?.state, "recording")
            XCTAssertFalse(FileManager.default.fileExists(atPath: session.packageURL.appendingPathComponent("project.json").path))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))
    }

    func testDetectsIncompleteFragmentAndPreservesAllEarlierBoxes() throws {
        func box(_ name: String, _ body: [UInt8], declared: UInt32? = nil) -> Data {
            var size = (declared ?? UInt32(body.count + 8)).bigEndian
            var data = withUnsafeBytes(of: &size) { Data($0) }
            data.append(contentsOf: name.utf8)
            data.append(contentsOf: body)
            return data
        }
        let file = try folder().appendingPathComponent("interrupted.mp4")
        let header = box("ftyp", [1, 2]) + box("moov", [3])
        let fragment = box("moof", [4]) + box("mdat", [5, 6])
        let unfinished = box("moof", [7]) + box("mdat", [8], declared: 50)
        try (header + fragment).write(to: file)
        XCTAssertNil(try RecordingFragmentRecovery.completePrefix(of: file))
        try (header + unfinished).write(to: file)
        XCTAssertEqual(try RecordingFragmentRecovery.completePrefix(of: file), 0)
        try (header + fragment + unfinished).write(to: file)
        XCTAssertEqual(try RecordingFragmentRecovery.completePrefix(of: file), UInt64((header + fragment).count))
    }

    func testSoundReviewDistinguishesSilenceFromMissingTrackAndLateSpeech() async throws {
        let root = try folder()
        let quiet = root.appendingPathComponent("quiet.m4a"), audible = root.appendingPathComponent("late.m4a")
        try AudioToneFixture.runFFmpeg(["-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-t", "1", "-c:a", "aac", quiet.path])
        try AudioToneFixture.runFFmpeg(["-f", "lavfi", "-i", "sine=frequency=220:duration=0.5", "-af", "adelay=2000", "-c:a", "aac", audible.path])
        let states = try await (RecordedAudioSignal.inspect(quiet), RecordedAudioSignal.inspect(audible), RecordedAudioSignal.inspect(nil))
        XCTAssertEqual(states.0, .quiet)
        XCTAssertEqual(states.1, .present)
        XCTAssertEqual(states.2, .missing)
    }
}
