import AppKit
import AVFoundation
import RecorderCore
import Speech
import XCTest
@testable import SRECApp

final class LocalSpeechAndPointerTests: XCTestCase {
    func testOnlyRealContentClicksGenerateZoom() {
        let frame = CGRect(x: 100, y: 100, width: 400, height: 300)
        for excludeBeforeDelivery in [true, false] {
            let buffer = PointerEventBuffer()
            buffer.start(at: 100, captureFrame: frame, initialPointer: .zero,
                         mainDisplayHeight: 1000, initialCursorAssetID: .systemArrow, windowID: 17)
            func click(x: Double, time: Double) {
                buffer.receive(type: .leftMouseDown, timestamp: time,
                               quartzLocation: CGPoint(x: x, y: 750), flags: [])
            }
            click(x: 1500, time: 101) // another window, well outside the recording
            buffer.receive(type: .leftMouseDown, timestamp: 101.5,
                           quartzLocation: .init(x: 250, y: 750), flags: [], windowUnderPointer: 19)
            click(x: frame.minX, time: 102) // a real click precisely on the edge
            if excludeBeforeDelivery { buffer.excludeControlClick(at: 103) }
            click(x: 310, time: 103) // the recorder's stop control
            if !excludeBeforeDelivery { buffer.excludeControlClick(at: 103) }
            let content = buffer.stop()
            XCTAssertEqual(content.map(\.time), [2])
            XCTAssertEqual(AutoZoomPlanner.makeAnimations(for: content).count, 1)
        }
        let onlyContent = PointerEventRecord(time: 3, location: .init(x: 0.4, y: 0.5), kind: .leftClick)
        XCTAssertEqual(AutoZoomPlanner.makeAnimations(for: [onlyContent]).count, 1,
                       "Keyboard or system completion generates no mouse press.")
    }

    func testCancelledTranscriptionDoesNotRequestAssetsOrReadMedia() async {
        let operation = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await SystemTranscriber.transcribe(
                url: URL(fileURLWithPath: "/unavailable-synthetic-capture.aiff"), localeIdentifier: "en-US") { _ in
                XCTFail("Cancelled transcription must not begin a language download or start listening.")
            }
        }
        do {
            _ = try await operation.value
            XCTFail("Expected cancellation before accessing the media.")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    @MainActor
    func testStaleCaptionGuardAndSingleUndo() throws {
        let original = SubtitleCue(timing: .init(startTime: 0, duration: 1), text: "原稿")
        let updated = SubtitleCue(timing: .init(startTime: 0.1, duration: 1), text: "新稿")
        var project = RecorderProject()
        project.timeline.subtitleCues = [original]
        let history = UndoManager()
        let store = EditorStore(document: .init(project: project), undoManager: history)
        let request = EditorMediaRequest(editorSessionID: store.sessionID, source: nil, camera: nil, microphone: nil,
                                         sourceSequence: .fullRecording, mediaManifest: nil, pointerEvents: [])
        let snapshot = CaptionInput(store: store, request: request)
        XCTAssertTrue(snapshot.isCurrent(store, request))
        XCTAssertFalse(snapshot.isCurrent(EditorStore(document: .init(project: project)), request))
        XCTAssertFalse(snapshot.isCurrent(store, nil))
        history.beginUndoGrouping()
        try store.replaceSubtitles([updated], actionName: "从原声生成字幕")
        history.endUndoGrouping()
        XCTAssertFalse(snapshot.isCurrent(store, request))
        XCTAssertEqual(store.project.timeline.subtitleCues, [updated])
        history.undo()
        XCTAssertEqual(store.project.timeline.subtitleCues, [original])
    }

    func testLocalSpeechWithInstalledSystemVoice() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("macOS 26 system speech is required") }
        let installed = await SpeechTranscriber.installedLocales
        guard installed.contains(where: { $0.identifier.replacingOccurrences(of: "_", with: "-").lowercased() == "en-us" })
        else { throw XCTSkip("Install the en-US speech asset to run the offline speech test") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try makeVoice(in: directory)
        let file = try AVAudioFile(forReading: url)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        let region = SpeechEditAnalysis.Region(segmentID: UUID(), sourceID: UUID(), start: 0, end: duration, audible: true)
        let analysis = try await SpeechEditAnalysis.analyze(url: url, language: "en-US", duration: duration, regions: [region])
        let draft = LocalCaptionDraft(analysis)
        XCTAssertTrue(draft.cues.map(\.text).joined(separator: " ").localizedCaseInsensitiveContains("screen recording"))
        XCTAssertTrue(draft.cues.allSatisfy { $0.timing.startTime >= 0 && $0.timing.endTime <= duration + 0.0001 })
        XCTAssertTrue(draft.pauses.contains { $0.duration > 1 })
    }

    @MainActor
    func testEditedProgrammeFromSyntheticMovieAndMutedTracks() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("macOS 26 required") }
        let installed = await SpeechTranscriber.installedLocales
        guard installed.contains(where: { $0.identifier.replacingOccurrences(of: "_", with: "-").lowercased() == "en-us" })
        else { throw XCTSkip("The en-US speech asset is required") }
        let candidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
        guard let ffmpeg = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw XCTSkip("ffmpeg is used only to generate the audiovisual test fixture")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let voice = try makeVoice(in: directory)
        let movie = directory.appendingPathComponent("fixture.mp4")
        let generator = Process()
        generator.executableURL = URL(fileURLWithPath: ffmpeg)
        generator.arguments = ["-hide_banner", "-nostdin", "-loglevel", "error", "-f", "lavfi", "-i",
                               "color=c=blue:s=160x90:r=5:d=30", "-i", voice.path, "-af", "apad", "-t", "30",
                               "-c:v", "libx264", "-c:a", "aac", "-pix_fmt", "yuv420p", movie.path]
        try generator.run()
        generator.waitUntilExit()
        XCTAssertEqual(generator.terminationStatus, 0)
        var project = RecorderProject()
        let request = EditorMediaRequest(editorSessionID: .init(), source: EditorMediaInput(movie), camera: nil, microphone: nil,
                                         sourceSequence: .fullRecording, mediaManifest: nil, pointerEvents: [])
        let media = try await TimelinePreviewCompositionLoader.prepare(request: request).composition
        let analysis = try await SpeechEditAnalysis.analyze(media: media, project: project, language: "en-US")
        let draft = LocalCaptionDraft(analysis)
        XCTAssertTrue(draft.cues.map(\.text).joined(separator: " ").localizedCaseInsensitiveContains("screen recording"))
        XCTAssertTrue(draft.pauses.contains { $0.duration > 1 })
        XCTAssertEqual(media.plan.outputDuration, 30, accuracy: 0.2)
        project.audio.isSystemMuted = true
        do {
            _ = try await SpeechEditAnalysis.analyze(media: media, project: project, language: "en-US")
            XCTFail("A muted recording must be reported before running the recognizer")
        } catch let error as VideoExporterError {
            XCTAssertEqual(error, .noAudioToExport)
        }
    }

    private func makeVoice(in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("test.aiff")
        let synth = Process()
        synth.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        synth.arguments = ["-v", "Samantha", "-o", url.path, "The screen recording is ready. [[slnc 1600]] Thank you for listening."]
        try synth.run()
        synth.waitUntilExit()
        XCTAssertEqual(synth.terminationStatus, 0)
        return url
    }
}
