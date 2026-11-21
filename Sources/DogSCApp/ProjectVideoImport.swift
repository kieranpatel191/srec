import AVFoundation
import Darwin
import Foundation
import RecorderCore

/// Materialize a standalone editing project for an exported movie. Work takes
/// place in an unpublished sibling directory on the destination volume.
enum ProjectVideoImport {
    static let extensions = ["mp4", "mov", "m4v"]

    static func create(from movie: URL, in folder: URL) async throws -> URL {
        let asset = AVURLAsset(url: movie)
        guard let track = try await asset.loadTracks(withMediaType: .video).first,
              try await asset.load(.isPlayable) else { throw CocoaError(.fileReadCorruptFile) }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let frameRate = try await track.load(.nominalFrameRate)
        let containsAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        let title = movie.deletingPathExtension().lastPathComponent
        let name = title.isEmpty ? "SREC" : title
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let stage = folder.appendingPathComponent(".srec-import-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { if fm.fileExists(atPath: stage.path) { try? fm.removeItem(at: stage) } }
        let session = RecordingSession(packageURL: stage)
        let relative = "media/source." + movie.pathExtension.lowercased()
        try fm.createDirectory(at: stage.appendingPathComponent("media"), withIntermediateDirectories: true)
        try fm.copyItem(at: movie, to: stage.appendingPathComponent(relative))
        var project = RecorderProject(title: title,
            canvas: CanvasStyle(padding: 0, cornerRadius: 0, shadowStrength: 0, insetOpacity: 0),
            audio: AudioStyle(systemVolume: 1),
            exportSettings: ExportSettings(frameRate: frameRate > 45 ? .fps60 : .fps30),
            media: ProjectMediaManifest(screen: ProjectMediaReference(relativePath: relative)))
        project.capture.recordsSystemAudio = containsAudio
        project.capture.recordsCamera = false
        project.capture.recordsMicrophone = false
        let staged = try ProjectStore.stageProject(project, session: session)
        try ProjectStore.commitStagedProject(at: staged, session: session)
        try Task.checkCancellation()
        var number = 1
        while true {
            let base = number == 1 ? name : "\(name)-\(number)"
            let target = folder.appendingPathComponent(base + ".dogscproject", isDirectory: true)
            // Both directories are on the same volume. Publish the complete
            // package in one step, including when another import wins the name.
            if renamex_np(stage.path, target.path, UInt32(RENAME_EXCL)) == 0 { return target }
            let error = errno
            guard error == EEXIST else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(error)) }
            number += 1
        }
    }
}
