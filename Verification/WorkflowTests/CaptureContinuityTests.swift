import Foundation
import AVFoundation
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

    func testRecoveryAssemblesOrderedNativePauseSegmentsAfterKill() async throws {
        let root = try folder()
        let session = RecordingSession(
            packageURL: root.appendingPathComponent("多次暂停.dogscproject", isDirectory: true)
        )
        try FileManager.default.createDirectory(
            at: session.packageURL.appendingPathComponent("media"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: session.packageURL.appendingPathComponent("recovery"),
            withIntermediateDirectories: true
        )
        let first = session.recordingURL(relativePath: "media/screen-0001.mp4")
        let second = session.recordingURL(relativePath: "media/.native-segment-02.mp4")
        for (url, frequency) in [(first, 440), (second, 660)] {
            try AudioToneFixture.runFFmpeg([
                "-f", "lavfi", "-i", "testsrc=size=96x64:rate=12:duration=1",
                "-f", "lavfi", "-i", "sine=frequency=\(frequency):duration=1",
                "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac",
                "-movflags", "empty_moov+default_base_moof+frag_keyframe",
                "-shortest", url.path,
            ])
        }
        let sidecar: [String: Any] = [
            "version": 1,
            "segments": [first.lastPathComponent, second.lastPathComponent],
        ]
        let sidecarData = try JSONSerialization.data(withJSONObject: sidecar)
        try sidecarData.write(
            to: first.deletingLastPathComponent().appendingPathComponent(".native-segments.json"),
            options: .atomic
        )
        try ProjectStore.writeRecoveryManifest(
            state: "recording", session: session, frameRate: .fps30
        )
        XCTAssertEqual(
            ProjectStore.recoveryManifest(at: session.packageURL)?.screenSegmentRelativePaths.count,
            2
        )

        let snapshot = try await RecordingRecovery.recover(
            at: session.packageURL,
            archiveFolder: nil
        )
        let recovered = try XCTUnwrap(snapshot.recordingURL)
        let recoveredAsset = AVURLAsset(url: recovered)
        let duration = try await recoveredAsset.load(.duration)
        let videoTracks = try await recoveredAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await recoveredAsset.loadTracks(withMediaType: .audio)
        XCTAssertGreaterThanOrEqual(duration.seconds, 1.8)
        XCTAssertFalse(videoTracks.isEmpty)
        XCTAssertFalse(audioTracks.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.packageURL.path))
    }

    func testRecoveryMuxesIndependentSystemAudioSidecarIntoVideo() async throws {
        guard #available(macOS 15.0, *) else { return }
        let root = try folder()
        let video = root.appendingPathComponent("screen.mp4")
        let sidecar = root.appendingPathComponent(".independent-system-audio-test.m4a")
        try AudioToneFixture.runFFmpeg([
            "-f", "lavfi", "-i", "color=c=black:s=320x180:r=30:d=1",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-an", video.path,
        ])
        try AudioToneFixture.runFFmpeg([
            "-f", "lavfi", "-i", "sine=frequency=880:duration=1",
            "-c:a", "aac", sidecar.path,
        ])

        try await RecordingAudioMuxer.muxRecoveredSystemAudio(
            from: sidecar,
            into: video
        )

        let asset = AVURLAsset(url: video)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let duration = try await asset.load(.duration)
        XCTAssertFalse(videoTracks.isEmpty)
        XCTAssertFalse(audioTracks.isEmpty)
        XCTAssertGreaterThanOrEqual(duration.seconds, 0.9)
    }
}
