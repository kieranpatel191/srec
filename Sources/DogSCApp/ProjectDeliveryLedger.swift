import AVFoundation
import Darwin
import Foundation

/// Read the encoded container before it replaces a user's destination. Recording
/// and timeline audio share the same check, including exports of just a selection.
struct ExportedMediaInfo: Codable, Equatable, Sendable {
    let duration: Double
    let hasVideo: Bool
    let hasAudio: Bool
    let byteCount: Int64

    static func inspect(_ url: URL, kind: ExportOutputKind, expectedDuration: Double,
                        requiresAudio: Bool, frameRate: Int) async throws -> Self {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let tolerance = max(2 / Double(max(1, frameRate)), 0.1)
        guard size > 0, duration.isFinite, duration > 0,
              abs(duration - expectedDuration) <= tolerance else {
            throw VideoExporterError.exportFailed(appLocalized("成片时长与所选时间线不符，请重新导出。"))
        }
        guard (kind == .video) == !video.isEmpty else {
            throw VideoExporterError.exportFailed(appLocalized("成片的视频轨道校验失败，请重新导出。"))
        }
        guard !(kind == .audio || requiresAudio) || !audio.isEmpty else {
            throw VideoExporterError.exportFailed(appLocalized("成片缺少预期的声音轨道，请重新导出。"))
        }
        for track in [video.first, audio.first].compactMap({ $0 }) {
            let interval = try await track.load(.timeRange)
            guard interval.duration.seconds > 0, interval.start.seconds <= tolerance,
                  abs(interval.end.seconds - expectedDuration) <= tolerance else {
                throw VideoExporterError.exportFailed(appLocalized("成片轨道未覆盖所选时间范围，请重新导出。"))
            }
        }
        return .init(duration: duration, hasVideo: !video.isEmpty, hasAudio: !audio.isEmpty,
                     byteCount: Int64(size))
    }
}

/// Birth time prevents a subsequently reused file number inheriting another
/// project's results. The volume UUID survives a reboot or a mount-point rename.
private struct DeliveryFileIdentity: Codable, Equatable, Sendable {
    let volume: String
    let inode: UInt64
    let creationSeconds: Int
    let creationNanoseconds: Int

    init?(_ url: URL) {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        volume = (try? url.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString ?? String(info.st_dev)
        inode = info.st_ino
        creationSeconds = info.st_birthtimespec.tv_sec
        creationNanoseconds = info.st_birthtimespec.tv_nsec
    }

    var key: String { "\(volume)-\(inode)-\(creationSeconds)-\(creationNanoseconds)" }
}

struct ProjectDeliveryReceipt: Codable, Identifiable, Sendable {
    let id: UUID
    let completedAt: Date
    let outputURL: URL
    let media: ExportedMediaInfo
    let isSelection: Bool
    private let bookmark: Data?
    private let file: DeliveryFileIdentity
    private let modified: Date?

    init(outputURL: URL, media: ExportedMediaInfo, isSelection: Bool) throws {
        guard let identity = DeliveryFileIdentity(outputURL) else { throw CocoaError(.fileReadNoSuchFile) }
        id = UUID()
        completedAt = Date()
        self.outputURL = outputURL.standardizedFileURL
        self.media = media
        self.isSelection = isSelection
        file = identity
        modified = try outputURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        bookmark = try? outputURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// A same-named replacement is a different delivery even when it plays.
    func resolvedURL() -> URL? {
        func matches(_ url: URL) -> Bool {
            guard file == DeliveryFileIdentity(url),
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize else { return false }
            return Int64(size) == media.byteCount && values.contentModificationDate == modified
        }
        if matches(outputURL) { return outputURL }
        var stale = false
        if let bookmark, let candidate = try? URL(resolvingBookmarkData: bookmark,
            options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale),
           matches(candidate) { return candidate }
        return nil
    }
}

/// Delivery paths and bookmarks are local to the Mac. Moving the package on
/// its volume preserves its ledger; making a copy starts a separate ledger.
struct ProjectDeliveryLedger: Sendable {
    static let shared = ProjectDeliveryLedger(directory: FileManager.default.urls(for: .applicationSupportDirectory,
        in: .userDomainMask)[0].appendingPathComponent("SREC/Deliveries", isDirectory: true))
    let directory: URL

    private func url(for package: URL) -> URL? {
        DeliveryFileIdentity(package).map { directory.appendingPathComponent($0.key + ".json") }
    }

    func history(for package: URL) -> [ProjectDeliveryReceipt] {
        guard let url = url(for: package), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ProjectDeliveryReceipt].self, from: data)) ?? []
    }

    func latest(for package: URL) -> ProjectDeliveryReceipt? { history(for: package).first }

    func record(_ receipt: ProjectDeliveryReceipt, for package: URL) throws {
        guard let url = url(for: package) else { throw CocoaError(.fileReadNoSuchFile) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { target in
            do {
                let existing = FileManager.default.fileExists(atPath: target.path)
                    ? try JSONDecoder().decode([ProjectDeliveryReceipt].self, from: Data(contentsOf: target)) : []
                let records = [receipt] + Array(existing.prefix(9))
                try JSONEncoder().encode(records).write(to: target, options: .atomic)
            } catch { writeError = error }
        }
        if let error = writeError ?? coordinationError { throw error }
    }
}

extension Notification.Name {
    static let projectDeliveryDidChange = Notification.Name("srec.projectDeliveryDidChange")
}
