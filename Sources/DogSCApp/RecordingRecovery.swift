import AVFoundation
import Darwin
import Foundation
import RecorderCore

/// A directory lock follows a package rename and the kernel releases it on
/// process exit. The recording and the recovery operation take the same lock.
final class RecordingPackageLease: Sendable {
    private let descriptor: Int32

    init(at package: URL) throws {
        let fd = open(package.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(fd)
            if code == EWOULDBLOCK { throw RecordingRecovery.Failure.inUse }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        descriptor = fd
    }

    deinit { close(descriptor) }
}

enum RecordingRecovery {
    enum Failure: LocalizedError {
        case inUse, invalidMedia, incompleteFirstFragment
        var errorDescription: String? {
            switch self {
            case .inUse: return appLocalized("这份录制仍在使用，结束后可再恢复。")
            case .incompleteFirstFragment: return appLocalized("首个视频分片尚未写完。原始录制已保留，可在 Finder 中查看。")
            case .invalidMedia: return appLocalized("这份录制尚无可播放的视频。可在 Finder 查看已保留的文件。")
            }
        }
    }

    static func openOrRecover(at package: URL) async throws -> ProjectOpenSnapshot {
        guard ProjectStore.isRecoverableProject(at: package) else { return try ProjectOpenSnapshot.load(at: package) }
        return try await recover(
            at: package,
            archiveFolder: ProjectStore.isWorkingProject(package)
                ? ProjectStore.recoveryArchiveFolder()
                : nil
        )
    }

    /// Old saved projects stay at their own paths. Only private working
    /// packages are moved, and never over an existing saved project.
    static func recover(at package: URL, archiveFolder: URL?) async throws -> ProjectOpenSnapshot {
        let lease = try RecordingPackageLease(at: package)
        defer { withExtendedLifetime(lease) {} }
        let original = RecordingSession(packageURL: package)
        guard let manifest = ProjectStore.recoveryManifest(at: package),
              ProjectStore.shouldOfferRecovery(manifest, inWorkingFolder: archiveFolder != nil),
              let originalVideo = ProjectStore.resolve(relativePath: manifest.screenRelativePath, session: original)
        else { throw Failure.invalidMedia }
        let fm = FileManager.default
        let existingRevision = ["project.json", "project.previous.json"].contains {
            fm.fileExists(atPath: package.appendingPathComponent($0).path)
        }
        // Read any authored revision first; future-format and corrupt documents
        // follow the normal loader's preservation rules.
        var project = existingRevision ? try ProjectStore.loadProject(at: package, readOnly: true).project
                                       : RecorderProject(title: package.deletingPathExtension().lastPathComponent)
        let previousVideo = project.media.flatMap { ProjectStore.resolve(relativePath: $0.screen.relativePath, session: original) }
        var video = previousVideo ?? originalVideo
        var repairedPath: String?
        var uncommittedCopy: URL?
        var temporaryRecoveryDirectory: URL?
        defer { if let uncommittedCopy { try? fm.removeItem(at: uncommittedCopy) } }
        defer { if let temporaryRecoveryDirectory { try? fm.removeItem(at: temporaryRecoveryDirectory) } }

        // A native pause closes the current SCRecordingOutput and starts a new
        // file on resume. The ordered sidecar is written before each boundary,
        // so a killed process can still assemble every completed prefix in the
        // same order as the user's timeline.
        let segmentURLs = manifest.screenSegmentRelativePaths.compactMap {
            ProjectStore.resolve(relativePath: $0, session: original)
        }
        if segmentURLs.count > 1 {
            guard #available(macOS 15.0, *) else { throw Failure.invalidMedia }
            let workDirectory = package.appendingPathComponent("recovery")
                .appendingPathComponent(".native-segments-\(UUID().uuidString)")
            try fm.createDirectory(at: workDirectory, withIntermediateDirectories: true)
            temporaryRecoveryDirectory = workDirectory
            var completeSegments: [URL] = []
            completeSegments.reserveCapacity(segmentURLs.count)
            for (index, source) in segmentURLs.enumerated() {
                let detectedPrefix = try RecordingFragmentRecovery.completePrefix(of: source)
                let attributes = try? fm.attributesOfItem(atPath: source.path)
                let sourceLength = (attributes?[.size] as? NSNumber)?.uint64Value
                let length: UInt64
                if let sourceLength,
                   sourceLength > 0,
                   await MediaAnalyzer.hasUsableVideo(source) {
                    // Some native writers finish with a regular moov/mdat
                    // file rather than a fragmented prefix. Prefer the full
                    // file whenever AVFoundation can decode it. A parser that
                    // sees only the first moof would otherwise drop later
                    // pause segments and their audio samples.
                    length = sourceLength
                } else if let detectedPrefix, detectedPrefix > 0 {
                    length = detectedPrefix
                } else {
                    continue
                }
                let copy = workDirectory.appendingPathComponent(
                    String(format: "segment-%04d.%@", index, source.pathExtension)
                )
                try fm.copyItem(at: source, to: copy)
                let handle = try FileHandle(forWritingTo: copy)
                do {
                    try handle.truncate(atOffset: length)
                    try handle.close()
                } catch {
                    try? handle.close()
                    throw error
                }
                completeSegments.append(copy)
            }
            guard !completeSegments.isEmpty else { throw Failure.incompleteFirstFragment }
            let merged = workDirectory.appendingPathComponent("merged.mp4")
            try await NativeScreenRecordingFinalizer.concatenate(completeSegments, to: merged)
            // The merged file lives in a temporary recovery directory. Move a
            // private copy into the package before the directory is removed so
            // the recovered project can reference the complete timeline.
            let recoveredName = "recovered-\(UUID().uuidString).mp4"
            let recoveredURL = package.appendingPathComponent("media", isDirectory: true)
                .appendingPathComponent(recoveredName)
            try fm.copyItem(at: merged, to: recoveredURL)
            uncommittedCopy = recoveredURL
            repairedPath = "media/\(recoveredName)"
            video = recoveredURL
        }
        if let length = try RecordingFragmentRecovery.completePrefix(of: video) {
            guard length > 0 else { throw Failure.incompleteFirstFragment }
            let name = "recovered-\(UUID().uuidString).\(video.pathExtension)"
            // Create beside the validated source, even when an old manifest
            // locates it outside the conventional media subdirectory.
            let copy = video.deletingLastPathComponent().appendingPathComponent(name)
            try fm.copyItem(at: video, to: copy)
            uncommittedCopy = copy
            let handle = try FileHandle(forWritingTo: copy)
            do { try handle.truncate(atOffset: length); try handle.close() }
            catch { try? handle.close(); throw error }
            let prefix = package.standardizedFileURL.resolvingSymlinksInPath().path + "/"
            guard copy.path.hasPrefix(prefix) else { throw Failure.invalidMedia }
            repairedPath = String(copy.path.dropFirst(prefix.count))
            video = copy
        }
        var recoveredSystemAudio = false
        if let systemAudio = interruptedSystemAudio(in: original) {
            do {
                try await RecordingAudioMuxer.muxRecoveredSystemAudio(
                    from: systemAudio,
                    into: video
                )
                recoveredSystemAudio = true
            } catch {
                // Keep the screen and microphone recoverable even when a kill
                // happened before the independent AAC writer closed its m4a.
            }
        }
        guard await MediaAnalyzer.hasUsableVideo(video) else { throw Failure.invalidMedia }
        do {
            _ = try await RecordingCompletionPreviewRequest(asset: AVURLAsset(url: video)).load()
        } catch {
            try Task.checkCancellation()
            throw Failure.invalidMedia
        }
        try Task.checkCancellation()
        // A manifest-only interrupted take can have valid media even if the
        // first project revision did not reach disk.
        if !existingRevision || project.media == nil {
            func reference(_ path: String) -> ProjectMediaReference? {
                ProjectStore.resolve(relativePath: path, session: original).map { _ in .init(relativePath: path) }
            }
            let media = ProjectMediaManifest(screen: .init(relativePath: manifest.screenRelativePath),
                camera: reference("media/camera-0001.mov"), microphone: reference("media/microphone.m4a"),
                pointerEvents: reference("events/pointer.jsonl"))
            project.media = media
            project.capture.captureFrameRate = OutputFrameRate(rawValue: manifest.frameRate) ?? .fps30
            project.capture.recordsMicrophone = media.microphone != nil
            project.capture.recordsCamera = media.camera != nil
            project.capture.recordsSystemAudio = try await !AVURLAsset(url: video).loadTracks(withMediaType: .audio).isEmpty
            if originalVideo == original.deviceRecordingURL { project.capture.source = .device }
        }
        let needsReference = previousVideo == nil
        if needsReference || repairedPath != nil {
            project.media?.screen.relativePath = repairedPath ?? manifest.screenRelativePath
            let staged = try ProjectStore.stageProject(project, session: original)
            defer { ProjectStore.discardStagedProject(at: staged) }
            try ProjectStore.commitStagedProject(at: staged, session: original)
            uncommittedCopy = nil
        }
        let checked = try ProjectOpenSnapshot.load(at: package, preservingRecoveryAssets: true)
        try Task.checkCancellation()
        var snapshot = checked
        if let archiveFolder {
            let target = try ProjectStore.automaticSaveDestination(for: checked.project, session: original, in: archiveFolder)
            let moved = try ProjectStore.moveSession(original, to: target, allowsReplacement: false)
            snapshot = try ProjectOpenSnapshot.load(at: moved.packageURL, preservingRecoveryAssets: true)
        }
        do {
            try ProjectStore.markRecoveryArchived(in: snapshot.session)
        } catch {
            snapshot.warnings.append(String(format: appLocalized("恢复标记未写入：%@"), appErrorDescription(error)))
        }
        if repairedPath != nil {
            snapshot.warnings.append(appLocalized("已恢复完整的视频分片。录制中断时未写完的尾段保存在原始素材中。"))
        }
        if recoveredSystemAudio {
            snapshot.warnings.append(appLocalized("已恢复中断录制中的系统声音，并与画面重新封装。"))
        }
        return snapshot
    }

    private static func interruptedSystemAudio(in session: RecordingSession) -> URL? {
        let media = session.packageURL.appendingPathComponent("media", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: media,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) else { return nil }
        return files
            .filter {
                $0.pathExtension.lowercased() == "m4a"
                    && $0.lastPathComponent.hasPrefix(".independent-system-audio-")
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .first
    }
}
