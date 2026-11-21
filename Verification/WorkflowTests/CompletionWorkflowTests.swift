import AVFoundation
import CoreImage
import Foundation
import RecorderCore
import XCTest
@testable import SRECApp

final class CompletionWorkflowTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testCompletedAndRecoveredDraftsStayVisibleUntilArchived() {
        for state in ["complete", "recovered"] {
            let manifest = RecoveryManifestInfo(state: state, fileSize: 4096)
            XCTAssertTrue(ProjectStore.shouldOfferRecovery(manifest, inWorkingFolder: true))
            XCTAssertFalse(ProjectStore.shouldOfferRecovery(manifest, inWorkingFolder: false))
        }
        XCTAssertTrue(ProjectStore.shouldOfferRecovery(.init(state: "failed", fileSize: 4096), inWorkingFolder: true))
        XCTAssertFalse(ProjectStore.shouldOfferRecovery(.init(state: "discarded", fileSize: 4096), inWorkingFolder: true))
    }

    func testFailedArchivePreservesDraftAndOriginalDestinationThenRetries() throws {
        let dir = try folder()
        let draft = dir.appendingPathComponent("Draft.dogscproject", isDirectory: true)
        let session = RecordingSession(packageURL: draft)
        let fm = FileManager.default
        try fm.createDirectory(at: draft.appendingPathComponent("media"), withIntermediateDirectories: true)
        try fm.createDirectory(at: draft.appendingPathComponent("recovery"), withIntermediateDirectories: true)
        let bytes = Data(repeating: 0x46, count: 8192)
        let relative = "media/screen-0001.mp4"
        try bytes.write(to: draft.appendingPathComponent(relative))
        let document = RecorderProject(title: "归档恢复样本",
            media: ProjectMediaManifest(screen: ProjectMediaReference(relativePath: relative)))
        let staged = try ProjectStore.stageProject(document, session: session)
        try ProjectStore.commitStagedProject(at: staged, session: session)
        try ProjectStore.writeRecoveryManifest(state: "complete", session: session, frameRate: .fps30)
        let blocked = dir.appendingPathComponent("Archive.dogscproject", isDirectory: true)
        try fm.createDirectory(at: blocked, withIntermediateDirectories: true)
        let marker = blocked.appendingPathComponent("original")
        try Data([42]).write(to: marker)
        XCTAssertThrowsError(try ProjectStore.moveSession(session, to: blocked, allowsReplacement: false))
        XCTAssertEqual(try Data(contentsOf: marker), Data([42]))
        let found = try XCTUnwrap(ProjectStore.recoveryManifest(at: draft))
        XCTAssertTrue(ProjectStore.shouldOfferRecovery(found, inWorkingFolder: true))
        let reopened = try ProjectOpenSnapshot.load(at: draft)
        XCTAssertEqual(reopened.project.title, document.title)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(reopened.recordingURL)), bytes)
        let retry = dir.appendingPathComponent("Archive-2.dogscproject", isDirectory: true)
        let moved = try ProjectStore.moveSession(session, to: retry, allowsReplacement: false)
        XCTAssertEqual(try Data(contentsOf: moved.packageURL.appendingPathComponent(relative)), bytes)
        XCTAssertFalse(ProjectStore.shouldOfferRecovery(try XCTUnwrap(ProjectStore.recoveryManifest(at: moved.packageURL)),
                                                       inWorkingFolder: false))
        XCTAssertFalse(fm.fileExists(atPath: draft.path))
    }

    func testQuickPresetKeepsSmallAndPortraitSources() {
        let project = RecorderProject()
        for (size, resolution) in [(CGSize(width: 720, height: 1280), CanvasResolution.source),
                                   (CGSize(width: 3840, height: 2160), .fullHD)] {
            let output = EditorExportRequestBuilder.quickExportProject(project, sourceSize: size)
            XCTAssertEqual(output.exportSettings.resolution, resolution)
            XCTAssertEqual(output.canvas, project.canvas)
            XCTAssertEqual(output.exportSettings.videoCodec, .h264)
            XCTAssertEqual(output.exportSettings.frameRate, .fps30)
        }
    }

    func testRequiredMusicIsScopedToProjectAndExportRange() throws {
        let package = try folder()
        let other = try folder()
        let path = "sound.m4a"
        try Data([7]).write(to: other.appendingPathComponent(path))
        let previous = ProjectFiles.package
        defer { ProjectFiles.setPackage(previous) }
        ProjectFiles.setPackage(other)
        var project = RecorderProject()
        project.timeline.audioClips = [AudioClip(timing: .init(startTime: 2, duration: 1), sourcePath: path)]
        let plan = try ProjectTimelineMediaPlan(sourceSequence: .fullRecording, sources: [
            RecordingSource.primaryID: .init(manifest: nil, videoRange: try XCTUnwrap(MediaTimeRange(start: 0, duration: 5)))
        ])
        func verify(_ range: MediaTimeRange? = nil) throws -> [ExportAssetRole: [EditorExportAsset]] {
            try EditorExportRequestBuilder.timelineFiles(project: project, plan: plan, packageURL: package,
                                                         outputKind: .video, range: range)
        }
        XCTAssertThrowsError(try verify())
        XCTAssertNoThrow(try verify(MediaTimeRange(start: 0, duration: 1)))
        project.timeline.audioClips[0].isMuted = true
        XCTAssertNoThrow(try verify())
        project.timeline.audioClips[0].isMuted = false
        let url = package.appendingPathComponent(path)
        try Data([1, 2]).write(to: url)
        let frozen = try XCTUnwrap(verify()[.timelineAudio]?.first)
        XCTAssertEqual(frozen.url, url)
        try Data([1, 2, 3, 4]).write(to: url)
        XCTAssertThrowsError(try frozen.validateCurrentVersion(role: .timelineAudio))
    }

    func testQuickOutputNeverReplacesAFileCreatedDuringEncoding() throws {
        let dir = try folder(), final = dir.appendingPathComponent("result.mp4")
        let staging = ExportFileTransaction.makeTemporaryURL(for: final)
        try Data([1]).write(to: staging)
        try Data([2]).write(to: final)
        XCTAssertThrowsError(try ExportFileTransaction.promote(temporaryURL: staging, to: final, allowsReplacement: false))
        XCTAssertEqual(try Data(contentsOf: final), Data([2]))
    }

    @MainActor
    func testOpeningBrokenProjectPreservesActiveDocumentAndSession() async throws {
        let dir = try folder()
        let a = dir.appendingPathComponent("A.dogscproject", isDirectory: true)
        try FileManager.default.createDirectory(at: a, withIntermediateDirectories: true)
        let model = AppModel(workspace: ProjectWorkspace(), purpose: .editing)
        model.workspace.activate(session: RecordingSession(packageURL: a), isSaved: true)
        model.project.title = "尚未落盘的剪辑"
        model.phase = .editor
        let id = model.editorSessionID
        model.requestOpenProject(at: dir.appendingPathComponent("broken.dogscproject"))
        XCTAssertEqual(model.phase, .editor)
        await model.projectOpenTask?.value
        XCTAssertEqual(model.phase, .editor)
        XCTAssertEqual(model.currentSession?.packageURL, a)
        XCTAssertEqual(model.editorSessionID, id)
        XCTAssertEqual(model.project.title, "尚未落盘的剪辑")
        XCTAssertNotNil(model.errorMessage)
    }

    @MainActor
    func testQuickRequestWritesPlayableMP4() async throws {
        let dir = try folder()
        let source = dir.appendingPathComponent("screen.mp4")
        let destination = dir.appendingPathComponent("result.mp4")
        try writeMovie(at: source, color: "gray")
        let other = try folder()
        let overlay = "overlay.mp4"
        try writeMovie(at: dir.appendingPathComponent(overlay), color: "red")
        try writeMovie(at: other.appendingPathComponent(overlay), color: "blue")
        let previous = ProjectFiles.package
        defer { ProjectFiles.setPackage(previous) }
        ProjectFiles.setPackage(other)
        let id = EditorSessionID()
        let manifest = ProjectMediaManifest(screen: ProjectMediaReference(relativePath: "screen.mp4"))
        var project = RecorderProject(title: "Smoke", media: manifest)
        project.audio.isSystemMuted = true
        project.timeline.videoClips = [.init(timing: .init(startTime: 0, duration: 0.4),
                                             sourcePath: overlay, width: 1, volume: 0)]
        let media = EditorMediaSession()
        var mediaRequest = EditorMediaRequest(editorSessionID: id, source: EditorMediaInput(source),
            camera: nil, microphone: nil, sourceSequence: .fullRecording, mediaManifest: manifest, pointerEvents: [])
        mediaRequest.packageURL = dir
        await media.prepare(mediaRequest)
        let prepared = try XCTUnwrap(media.prepared, media.errorMessage ?? "")
        project = EditorExportRequestBuilder.quickExportProject(project, sourceSize: prepared.primarySourceDisplaySize)
        let request = try EditorExportRequestBuilder.make(editorSessionID: id, project: project, prepared: prepared,
            wallpaper: { _ in nil }, projectAsset: { _ in nil }, outputURL: destination, outputKind: .video,
            range: nil, allowsReplacingOutput: false)
        let exporter = VideoExporter()
        // Two clicks cannot start two simultaneous jobs. Cancellation keeps
        // both the source and final URL clean; the same job can be retried.
        let cancelled = try XCTUnwrap(exporter.export(request: request))
        XCTAssertNil(exporter.export(request: request))
        exporter.cancelExport()
        await cancelled.value
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        let job = try XCTUnwrap(exporter.export(request: request))
        await job.value
        XCTAssertNil(exporter.errorMessage)
        XCTAssertEqual(exporter.lastExportURL, destination)
        let asset = AVURLAsset(url: destination)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(videoTracks.first)
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 320, height: 180))
        let duration = try await asset.load(.duration)
        XCTAssertGreaterThan(duration.seconds, 0.2)
        let formatDescriptions = try await track.load(.formatDescriptions)
        XCTAssertEqual(formatDescriptions.first.map(CMFormatDescriptionGetMediaSubType), kCMVideoCodecType_H264)
        let generator = AVAssetImageGenerator(asset: asset)
        let snapshot = try await generator.image(at: CMTime(value: 6, timescale: 30)).image
        let image = CIImage(cgImage: snapshot)
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(image, toBitmap: &pixel, rowBytes: 4,
                           bounds: CGRect(x: 160, y: 90, width: 1, height: 1), format: .RGBA8,
                           colorSpace: CGColorSpaceCreateDeviceRGB())
        XCTAssertGreaterThan(Int(pixel[0]) - Int(pixel[2]), 100, "Expected the red overlay from A while B is active")
    }

    @MainActor
    func testEditorAndQuickExportMixEmbeddedSystemAudioWithMicrophone() async throws {
        let dir = try folder()
        let screen = dir.appendingPathComponent("screen.mp4")
        let microphone = dir.appendingPathComponent("microphone.m4a")
        let id = EditorSessionID()
        let manifest = ProjectMediaManifest(screen: .init(relativePath: screen.lastPathComponent),
                                            microphone: .init(relativePath: microphone.lastPathComponent))
        let project = RecorderProject(title: "Mixed tones", media: manifest)
        let systemTone = "sine=frequency=440:sample_rate=48000:duration=1"
        let micTone = "sine=frequency=1600:sample_rate=48000:duration=1"
        try AudioToneFixture.runFFmpeg([
            "-f", "lavfi", "-i", "color=c=gray:s=320x180:r=30:d=1", "-f", "lavfi", "-i", systemTone,
            "-map", "0:v", "-map", "1:a", "-c:v", "libx264", "-c:a", "aac", "-ac", "2", screen.path,
        ])
        try AudioToneFixture.runFFmpeg(["-f", "lavfi", "-i", micTone, "-c:a", "aac", microphone.path])
        var input = EditorMediaRequest(editorSessionID: id, source: EditorMediaInput(screen),
                                       camera: nil, microphone: EditorMediaInput(microphone),
                                       sourceSequence: .fullRecording, mediaManifest: manifest, pointerEvents: [])
        input.packageURL = dir
        let session = EditorMediaSession()
        await session.prepare(input)
        let prepared = try XCTUnwrap(session.prepared, session.errorMessage ?? "")
        let quick = EditorExportRequestBuilder.quickExportProject(project, sourceSize: prepared.primarySourceDisplaySize)
        for (name, settings) in [("editor", project), ("quick", quick)] {
            let output = dir.appendingPathComponent(name + ".mp4")
            let request = try EditorExportRequestBuilder.make(editorSessionID: id, project: settings, prepared: prepared,
                wallpaper: { _ in nil }, projectAsset: { _ in nil }, outputURL: output, outputKind: .video,
                range: nil, allowsReplacingOutput: false)
            let exporter = VideoExporter()
            let job = try XCTUnwrap(exporter.export(request: request))
            await job.value
            XCTAssertNil(exporter.errorMessage)
            XCTAssertEqual(exporter.lastExportURL, output)

            let samples = try AudioToneFixture.samples(in: output)
            let floor = max(0.001, AudioToneFixture.amplitude(at: 2_400, in: samples))
            for frequency in [440, 1_600] {
                let peak = AudioToneFixture.amplitude(at: frequency, in: samples)
                print("\(name) export, \(frequency) Hz: \(20 * log10(peak)) dBFS")
                XCTAssertGreaterThan(peak, 10 * floor, "\(name) export lost \(frequency) Hz (amplitude \(peak))")
            }
        }
    }

    private func writeMovie(at url: URL, color: String) throws {
        try AudioToneFixture.runFFmpeg([
            "-f", "lavfi", "-i", "color=c=\(color):s=320x180:r=30:d=0.4",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", url.path,
        ])
    }
}
