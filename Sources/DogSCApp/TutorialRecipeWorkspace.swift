import CryptoKit
import Foundation
import RecorderCore

extension Notification.Name {
    static let tutorialRecipeDraftDidChange = Notification.Name("SREC.tutorialRecipeDraftDidChange")
}

struct TutorialProductionDraft: Codable, Equatable {
    var recipe = TutorialRecipe.walkthrough
    var presetID: UUID?
    var prompt = ""
    var items: [TutorialRecipeItem] = []
    var focused: UUID?
    var timeInputs: [UUID: String] = [:]
    var basis: String?
    /// Written before the atomic timeline replacement. If SREC exits between
    /// project flush and sidecar removal, these IDs distinguish the two states.
    var committing: [UUID] = []

    var hasWork: Bool { !items.isEmpty || !prompt.isEmpty || presetID != nil || recipe != .walkthrough }
    func isCommitted(in timeline: ProjectTimeline) -> Bool {
        let clips = Set(timeline.animationClips.map(\.id) + timeline.videoClips.map(\.id))
        return !committing.isEmpty && committing.allSatisfy(clips.contains)
    }
}

enum TutorialRecipeWorkspace {
    struct Record: Codable {
        var version = 1
        var token = UUID()
        var draft: TutorialProductionDraft
    }

    static func url(in package: URL) -> URL { package.appendingPathComponent("tutorial-draft.json") }

    static func hasDraft(in package: URL) -> Bool {
        FileManager.default.fileExists(atPath: url(in: package).path)
    }

    static func read(in package: URL) throws -> Record? {
        let file = url(in: package)
        guard hasDraft(in: package) else { return nil }
        let properties = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard properties.isSymbolicLink != true, properties.isRegularFile == true else { throw CocoaError(.fileReadCorruptFile) }
        let record = try JSONDecoder().decode(Record.self, from: Data(contentsOf: file))
        guard record.version == 1, Set(record.draft.items.map(\.id)).count == record.draft.items.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return record
    }

    static func preserveUnreadableDraft(in package: URL) throws {
        let file = url(in: package)
        guard hasDraft(in: package) else { return }
        // If another running editor repaired it in the meantime, reload that
        // copy instead. An unreadable version is kept alongside the project.
        if (try? read(in: package)) != nil { return }
        let backup = package.appendingPathComponent("tutorial-draft-backup-" + UUID().uuidString + ".json")
        try FileManager.default.moveItem(at: file, to: backup)
        NotificationCenter.default.post(name: .tutorialRecipeDraftDidChange, object: package)
    }

    /// Coordinate across independent app instances. A closing old editor may
    /// never overwrite changes saved by a newer editor of the same package.
    @discardableResult
    static func save(_ draft: TutorialProductionDraft?, in package: URL, replacing token: UUID?) throws -> UUID? {
        var result: Result<UUID?, Error> = .failure(CocoaError(.fileWriteUnknown))
        var coordinationError: NSError?
        let file = url(in: package)
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordinationError) { target in
            result = Result {
                let previous = try read(in: package)
                guard previous?.token == token else {
                    throw SOPCComparisonError(appLocalized("另一个窗口已修改这份草稿，请重新打开教程制作。"))
                }
                if let draft, draft.hasWork {
                    let record = Record(draft: draft)
                    try JSONEncoder().encode(record).write(to: target, options: .atomic)
                    return record.token
                }
                if previous != nil { try FileManager.default.removeItem(at: target) }
                return nil
            }
        }
        if let coordinationError { throw coordinationError }
        let newToken = try result.get()
        if (token == nil) != (newToken == nil) {
            NotificationCenter.default.post(name: .tutorialRecipeDraftDidChange, object: package)
        }
        return newToken
    }

    /// Package-relative paths and source times survive moving or duplicating a
    /// project. Interface revisions, playhead, export size and canvas style are
    /// deliberately absent. Dictionary keys are sorted before hashing.
    static func basis(project: RecorderProject, package: URL, duration: Double, includeOccupied: Bool = true) throws -> String {
        struct Source: Encodable {
            let id: UUID
            let screen: ProjectMediaReference
            let microphone: ProjectMediaReference?
        }
        struct FileStamp: Encodable {
            let path: String
            let size: Int?
            let modified: Double?
        }
        struct Inputs: Encodable {
            let durationMilliseconds: Int64
            let sequence: SourceSequence
            let sources: [Source]
            let files: [FileStamp]
            let audio: AudioStyle
            let overrides: [String: PrimarySegmentAudioOverrides]
            let captions: [SubtitleCue]
            let occupied: [OverlayTiming]
        }
        let manifest: ProjectMediaManifest = project.media ?? ProjectMediaManifest(screen: .init(relativePath: "media/device-0001.mov"),
                                               microphone: .init(relativePath: "media/microphone.m4a"))
        let sources = [Source(id: RecordingSource.primaryID, screen: manifest.screen, microphone: manifest.microphone)] +
            project.additionalSources.map { Source(id: $0.id, screen: $0.media.screen, microphone: $0.media.microphone) }
        let sequence: SourceSequence
        var paths = Set(sources.flatMap { [$0.screen.relativePath, $0.microphone?.relativePath].compactMap { $0 } })
        switch project.timeline.sourceSequence {
        case .fullRecording: sequence = .fullRecording
        case let .edited(segments):
            sequence = .edited(segments.map { original in
                var segment = original
                segment.crop = nil
                segment.sceneStyle = nil
                if var media = segment.media {
                    paths.insert(media.path)
                    if let sound = media.soundPath { paths.insert(sound) }
                    media.name = ""
                    media.screenAppearance = nil
                    media.usesFrameStyle = false
                    media.sourceAspectRatio = nil
                    media.elementEdits = [:]
                    media.properties = [:]
                    segment.media = media
                }
                return segment
            })
        }
        let files = paths
            .sorted().map { path in
                let url = ProjectStore.resolveMediaPath(path, session: RecordingSession(packageURL: package))
                let values = try? url?.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                return FileStamp(path: path, size: values?.fileSize,
                                 modified: values?.contentModificationDate?.timeIntervalSince1970)
            }
        guard duration.isFinite, duration >= 0, duration < Double(Int64.max) / 1000 else { throw CocoaError(.fileReadCorruptFile) }
        let inputs = Inputs(durationMilliseconds: Int64((duration * 1000).rounded()), sequence: sequence,
                            sources: sources, files: files, audio: project.audio,
                            overrides: Dictionary(uniqueKeysWithValues: project.timeline.primarySegmentAudioOverrides.map { ($0.key.uuidString, $0.value) }),
                            captions: project.timeline.subtitleCues, occupied: includeOccupied ? TutorialRecipePlanner.occupied(in: project.timeline) : [])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return SHA256.hash(data: try encoder.encode(inputs)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Cross-project presets intentionally have no field for media, narration,
/// selection, output timestamps, or generated scene titles.
struct SavedTutorialRecipe: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var recipe: TutorialRecipe
    var prompt: String

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SREC/Tutorial Recipes", isDirectory: true)
    }

    static func all(in directory: URL = directory) throws -> [Self] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return [] }
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let preset = try? JSONDecoder().decode(Self.self, from: Data(contentsOf: file)),
                  preset.id.uuidString == file.deletingPathExtension().lastPathComponent else { return nil }
            return preset
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func save(name: String, recipe: TutorialRecipe, prompt: String, updating id: UUID? = nil,
                     in directory: URL = directory) throws -> Self {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw SOPCComparisonError(appLocalized("请输入配方名称。")) }
        let existing = try all(in: directory)
        if existing.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            throw SOPCComparisonError(appLocalized("已有同名教程配方，请换个名称。"))
        }
        let preset = Self(id: id ?? UUID(), name: name, recipe: recipe, prompt: prompt)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(preset).write(to: directory.appendingPathComponent(preset.id.uuidString + ".json"), options: .atomic)
        return preset
    }
}
