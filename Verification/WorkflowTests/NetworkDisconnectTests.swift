import AVFoundation
import Foundation
import RecorderCore
import XCTest
@testable import SRECApp

final class NetworkDisconnectTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SREC-Network-(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testMissingMountedVolumeIsUnavailableWithoutCreatingDirectories() throws {
        let missing = URL(fileURLWithPath: "/Volumes/SREC-disconnected-(UUID().uuidString)/项目",
                          isDirectory: true)
        XCTAssertEqual(ProjectStore.destinationAvailability(missing), .unavailable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
    }

    func testMissingLocalFolderIsReadyWhenWritableAncestorExists() throws {
        let root = try folder()
        let missing = root.appendingPathComponent("not-yet-created/项目", isDirectory: true)
        XCTAssertEqual(ProjectStore.destinationAvailability(missing), .ready(local: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
    }

    func testDisconnectedVolumeRoutesWholeProjectToLocalRecoveryAndKeepsMedia() async throws {
        let root = try folder()
        let working = root.appendingPathComponent("working", isDirectory: true)
        let recovery = root.appendingPathComponent("recovery", isDirectory: true)
        let session = RecordingSession(packageURL: working)
        try FileManager.default.createDirectory(at: session.packageURL.appendingPathComponent("media"),
                                                withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: session.packageURL.appendingPathComponent("recovery"),
                                                withIntermediateDirectories: true)
        let screen = session.recordingURL(relativePath: "media/screen-0001.mp4")
        let microphone = session.microphoneRecordingURL
        try AudioToneFixture.runFFmpeg([
            "-f", "lavfi", "-i", "color=c=gray:s=320x180:r=30:d=1",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=1",
            "-map", "0:v", "-map", "1:a", "-c:v", "libx264", "-c:a", "aac", "-shortest",
            screen.path
        ])
        try AudioToneFixture.runFFmpeg([
            "-f", "lavfi", "-i", "sine=frequency=1600:duration=1",
            "-c:a", "aac", microphone.path
        ])
        var project = RecorderProject(title: "网络盘断连样本")
        project.media = ProjectMediaManifest(
            screen: .init(relativePath: "media/screen-0001.mp4"),
            microphone: .init(relativePath: "media/microphone.m4a")
        )
        let staged = try ProjectStore.stageProject(project, session: session)
        try ProjectStore.commitStagedProject(at: staged, session: session)

        let disconnected = URL(fileURLWithPath: "/Volumes/SREC-disconnected-(UUID().uuidString)/项目",
                               isDirectory: true)
        let plan = try ProjectStore.recordingSaveDestination(
            for: project,
            session: session,
            configuredFolder: disconnected,
            recoveryFolder: recovery
        )
        XCTAssertTrue(plan.usesLocalRecovery)
        XCTAssertTrue(plan.url.path.hasPrefix(recovery.path + "/"))
        let moved = try ProjectStore.moveSession(session, to: plan.url, allowsReplacement: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: working.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.packageURL.path))

        let reopened = try ProjectOpenSnapshot.load(at: moved.packageURL)
        XCTAssertEqual(reopened.project.title, project.title)
        let screenAsset = AVURLAsset(url: try XCTUnwrap(reopened.recordingURL))
        let screenTracks = try await screenAsset.loadTracks(withMediaType: AVMediaType.video)
        let systemAudioTracks = try await screenAsset.loadTracks(withMediaType: AVMediaType.audio)
        XCTAssertFalse(screenTracks.isEmpty)
        XCTAssertFalse(systemAudioTracks.isEmpty)
        let microphoneURL = try XCTUnwrap(reopened.microphoneRecordingURL)
        let microphoneTracks = try await AVURLAsset(url: microphoneURL).loadTracks(withMediaType: AVMediaType.audio)
        XCTAssertFalse(microphoneTracks.isEmpty)
        let duration = try await screenAsset.load(.duration)
        XCTAssertGreaterThan(duration.seconds, 0.8)
    }
}
