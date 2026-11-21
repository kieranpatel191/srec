import AVFoundation
import Darwin
import Foundation
import ImageIO
import RecorderCore
import UniformTypeIdentifiers

struct SOPCComparisonError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct SOPCComparisonRecipe: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var prompt: String
    var leftTitle: String
    var rightTitle: String

    static let standard = Self(id: UUID(uuidString: "F5D7B3CB-B6D5-4C64-8A82-F383919E531D")!,
                               name: "SOPC 教程对照卡",
                               prompt: "用同一段教程里的两张真实画面并排说明变化，保留原声。",
                               leftTitle: "操作前", rightTitle: "操作后")
}

struct SOPCStudioSession: Codable, Equatable, Sendable {
    let clipID: UUID
    let sourcePath: String
    let url: URL
}

struct SOPCComparisonDetails: Sendable {
    let recipe: SOPCComparisonRecipe
    let leftImage: URL
    let rightImage: URL
    let leftSourceTime: Double
    let rightSourceTime: Double
}

private struct ComparisonAnchor: Codable {
    let sourceID: UUID
    let segmentID: UUID
    let sourceTime: Double

    init(_ position: RecordingSourcePosition) {
        sourceID = position.sourceID
        segmentID = position.segmentID
        sourceTime = position.time
    }
}

private struct ComparisonCardRecord: Codable {
    var recipe: SOPCComparisonRecipe
    let anchor: ComparisonAnchor
    var left: ComparisonAnchor
    var right: ComparisonAnchor
}

enum SOPCComparisonEngine {
    private static var fm: FileManager { .default }
    private static let cardFolder = "media/sopc-comparisons"
    static var libraryURL: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SREC/Packaging/Recipes", isDirectory: true)
    }

    static func recipes(library: URL = libraryURL) throws -> [SOPCComparisonRecipe] {
        guard fm.fileExists(atPath: library.path) else { return [] }
        return try fm.contentsOfDirectory(at: library, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .compactMap { directory in
                guard let id = UUID(uuidString: directory.lastPathComponent),
                      let recipe = try? read(SOPCComparisonRecipe.self, at: directory.appendingPathComponent("recipe.json")),
                      recipe.id == id else { return nil }
                return recipe
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func read<T: Decodable>(_ type: T.Type, at url: URL) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    private static func write<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    // The v0.3.0 package-relative layout is the durable card identifier; no
    // filesystem reads are needed while drawing or scrubbing the timeline.
    static func isCard(_ clip: VideoClip) -> Bool { isCardPath(clip.sourcePath) }

    private static func isCardPath(_ path: String) -> Bool {
        let parts = path.components(separatedBy: "/")
        return parts.count == 4 && parts[0] == "media" && parts[1] == "sopc-comparisons"
            && UUID(uuidString: parts[2]) != nil && parts[3] == "render.mp4"
    }

    private static func root(for sourcePath: String, package: URL) -> URL? {
        guard isCardPath(sourcePath) else { return nil }
        let directory = package.appendingPathComponent(sourcePath).deletingLastPathComponent()
        guard directory.resolvingSymlinksInPath().path.hasPrefix(package.resolvingSymlinksInPath().path + "/") else { return nil }
        return directory
    }

    static func metadata(clip: VideoClip, package: URL) -> SOPCComparisonRecipe? {
        details(clip: clip, package: package)?.recipe
    }

    static func details(clip: VideoClip, package: URL) -> SOPCComparisonDetails? {
        guard let directory = root(for: clip.sourcePath, package: package),
              let record = try? read(ComparisonCardRecord.self, at: directory.appendingPathComponent("card.json")) else { return nil }
        let assets = directory.appendingPathComponent("source/assets")
        return .init(recipe: record.recipe, leftImage: assets.appendingPathComponent("left.jpg"),
                     rightImage: assets.appendingPathComponent("right.jpg"),
                     leftSourceTime: record.left.sourceTime, rightSourceTime: record.right.sourceTime)
    }

    private static func revisionsDirectory(in package: URL) throws -> URL {
        let parent = package.appendingPathComponent(cardFolder, isDirectory: true)
        guard parent.resolvingSymlinksInPath().path.hasPrefix(package.resolvingSymlinksInPath().path + "/") else {
            throw SOPCComparisonError("包装素材目录位于工程之外。")
        }
        return parent
    }

    private static func newRevision(in package: URL) throws -> URL {
        let parent = try revisionsDirectory(in: package)
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let revision = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: revision, withIntermediateDirectories: false)
        return revision
    }

    private static func sourcePosition(_ time: Double, map: TimelineMap) throws -> RecordingSourcePosition {
        guard time.isFinite, time >= 0, time <= map.outputDuration else {
            throw SOPCComparisonError("请选择录制范围内的时间。")
        }
        // Selecting the right edge in a slider means its final visible frame.
        let sampled = min(time, max(0, map.outputDuration - 0.001))
        guard let position = map.sourcePosition(atOutputTime: sampled) else {
            throw SOPCComparisonError("请把取帧点和讲解位置放在录制片段上。")
        }
        return position
    }

    private static func capture(_ position: ComparisonAnchor, project: RecorderProject,
                                package: URL, to destination: URL) async throws {
        guard let path = project.source(position.sourceID)?.media.screen.relativePath,
              let url = ProjectStore.resolveMediaPath(path, session: RecordingSession(packageURL: package)) else {
            throw SOPCComparisonError("找不到所选片段的原始录屏。")
        }
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw SOPCComparisonError("这段录制没有画面。")
        }
        let range = try await track.load(.timeRange)
        let time = CMTimeAdd(range.start, CMTime(seconds: position.sourceTime, preferredTimescale: 60_000))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1920, height: 1080)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = .zero
        let (image, _) = try await generator.image(at: time)
        guard let encoder = CGImageDestinationCreateWithURL(destination as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw SOPCComparisonError("无法写入对照卡截图。")
        }
        CGImageDestinationAddImage(encoder, image, [kCGImageDestinationLossyCompressionQuality: 0.94] as CFDictionary)
        guard CGImageDestinationFinalize(encoder) else { throw SOPCComparisonError("对照卡截图未保存。") }
    }

    static func cardTiming(at anchor: Double, duration: Double) -> OverlayTiming {
        OverlayTiming(startTime: anchor, duration: max(0, min(4, duration - anchor)))
    }

    static func overlaps(_ first: OverlayTiming, _ second: OverlayTiming) -> Bool {
        min(first.endTime, second.endTime) - max(first.startTime, second.startTime) > 0.000_001
    }

    private struct Insertion {
        let recipe: SOPCComparisonRecipe
        let leftTime: Double
        let rightTime: Double
        let anchorTime: Double
    }

    @MainActor
    static func apply(recipe: SOPCComparisonRecipe, savedRecipe: UUID?, leftTime: Double, rightTime: Double,
                      anchorTime: Double, store: EditorStore, package: URL, durations: [UUID: Double],
                      runtime: SOPCComparisonRuntime = .bundled, library: URL = libraryURL,
                      validateSession: @MainActor () throws -> Void = {}) async throws -> UUID {
        let item = Insertion(recipe: recipe, leftTime: leftTime, rightTime: rightTime, anchorTime: anchorTime)
        let ids = try await insert([item], batch: false, savedRecipe: savedRecipe, store: store, package: package,
                                   durations: durations, runtime: runtime, library: library,
                                   onProgress: { _, _ in }, validateSession: validateSession)
        return ids[0]
    }

    @MainActor
    static func applyBatch(cards: [SOPCCardSuggestion], recipe: SOPCComparisonRecipe, savedRecipe: UUID?,
                           store: EditorStore, package: URL, durations: [UUID: Double],
                           runtime: SOPCComparisonRuntime = .bundled, library: URL = libraryURL,
                           onProgress: @MainActor (Int, Int) -> Void = { _, _ in },
                           validateSession: @MainActor () throws -> Void = {}) async throws -> [UUID] {
        guard !cards.isEmpty else { return [] }
        let items = cards.map { card in
            var design = recipe
            design.leftTitle = card.leftTitle
            design.rightTitle = card.rightTitle
            return Insertion(recipe: design, leftTime: card.leftTime, rightTime: card.rightTime,
                             anchorTime: card.anchorTime)
        }
        return try await insert(items, batch: true, savedRecipe: savedRecipe, store: store, package: package,
                                durations: durations, runtime: runtime, library: library,
                                onProgress: onProgress, validateSession: validateSession)
    }

    private static func validatePlacement(_ spans: [OverlayTiming], against timeline: ProjectTimeline) throws {
        var occupied = timeline.videoClips.filter(isCard).map(\.timing)
        for span in spans {
            guard !occupied.contains(where: { overlaps($0, span) }) else {
                throw SOPCComparisonError(appLocalized("所选对照卡的位置有重叠，请调整位置或取消勾选后再插入。"))
            }
            occupied.append(span)
        }
    }

    @MainActor
    private static func insert(_ items: [Insertion], batch: Bool, savedRecipe: UUID?, store: EditorStore,
                               package: URL, durations: [UUID: Double], runtime: SOPCComparisonRuntime,
                               library: URL, onProgress: @MainActor (Int, Int) -> Void,
                               validateSession: @MainActor () throws -> Void) async throws -> [UUID] {
        try Task.checkCancellation()
        try validateSession()
        let project = store.project
        let map = try TimelineMap(sourceSequence: project.timeline.sourceSequence, sourceDurations: durations)
        func checkCurrent() throws {
            try Task.checkCancellation()
            try validateSession()
            guard store.project.timeline.sourceSequence == project.timeline.sourceSequence,
                  store.project.sources == project.sources, store.project.media == project.media else {
                throw SOPCComparisonError("录制时间线已改变，请重新选择讲解位置。")
            }
        }
        let records = try items.map { item in
            if batch, [item.recipe.leftTitle, item.recipe.rightTitle].contains(where: {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) { throw SOPCComparisonError(appLocalized("请填写两侧标题。")) }
            let anchor = try sourcePosition(item.anchorTime, map: map)
            guard map.outputDuration - item.anchorTime >= 0.25 else {
                throw SOPCComparisonError("请为对照卡在片尾前留出至少 0.25 秒。")
            }
            return ComparisonCardRecord(recipe: item.recipe, anchor: .init(anchor),
                                        left: .init(try sourcePosition(item.leftTime, map: map)),
                                        right: .init(try sourcePosition(item.rightTime, map: map)))
        }
        if batch { try validatePlacement(items.map { cardTiming(at: $0.anchorTime, duration: map.outputDuration) },
                                         against: project.timeline) }
        // Render on the project's volume. Neither autosave nor another insert can
        // see an unfinished card, and publishing the finished files uses renames.
        let scratch = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: package, create: true)
        defer { try? fm.removeItem(at: scratch) }
        var clips: [VideoClip] = []
        for (index, item) in items.enumerated() {
            try checkCurrent()
            onProgress(index + 1, items.count)
            let record = records[index]
            let folder = UUID().uuidString
            let revision = scratch.appendingPathComponent(folder, isDirectory: true)
            try fm.createDirectory(at: revision, withIntermediateDirectories: false)
            let source = revision.appendingPathComponent("source")
            try await prepareSource(recipe: item.recipe, savedRecipe: savedRecipe, source: source,
                                    library: library, runtime: runtime)
            async let left: Void = capture(record.left, project: project, package: package,
                                           to: source.appendingPathComponent("assets/left.jpg"))
            async let right: Void = capture(record.right, project: project, package: package,
                                            to: source.appendingPathComponent("assets/right.jpg"))
            _ = try await (left, right)
            try Task.checkCancellation()
            let size = try await render(source: source, to: revision.appendingPathComponent("render.mp4"), runtime: runtime)
            try write(record, to: revision.appendingPathComponent("card.json"))
            let timing = OverlayTiming(startTime: item.anchorTime, duration: min(size.seconds, map.outputDuration - item.anchorTime))
            clips.append(VideoClip(timing: timing, sourcePath: cardFolder + "/" + folder + "/render.mp4",
                                   width: 1, aspect: size.aspect, volume: 0))
        }

        try checkCurrent()
        var timeline = store.project.timeline
        if batch { try validatePlacement(clips.map(\.timing), against: timeline) }
        let parent = try revisionsDirectory(in: package)
        let createdParent = !fm.fileExists(atPath: parent.path)
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        var installed: [URL] = []
        do {
            for var clip in clips {
                let destination = package.appendingPathComponent(clip.sourcePath).deletingLastPathComponent()
                try fm.moveItem(at: scratch.appendingPathComponent(destination.lastPathComponent), to: destination)
                installed.append(destination)
                clip.layerIndex = timeline.visualLayer(for: clip.timing)
                timeline.videoClips.append(clip)
            }
            try Task.checkCancellation()
            try store.replaceTimeline(with: timeline, actionName: batch ? appLocalized("批量插入对照卡") : "添加 SOPC 对照卡")
        } catch {
            for directory in installed { try? fm.removeItem(at: directory) }
            if createdParent { _ = rmdir(parent.path) } // Only removes an empty directory.
            throw error
        }
        let ids = clips.map(\.id)
        store.selection = .videoClip(ids[0])
        return ids
    }

    /// Build a new immutable revision and replace only this occurrence's source.
    /// Revision directories remain addressable by other split clips and by undo.
    @MainActor
    static func update(clip: VideoClip, leftTitle: String, rightTitle: String,
                       leftTime: Double? = nil, rightTime: Double? = nil,
                       store: EditorStore, package: URL, durations: [UUID: Double],
                       runtime: SOPCComparisonRuntime = .bundled,
                       validateSession: @MainActor () throws -> Void = {}) async throws {
        try validateSession()
        guard let card = root(for: clip.sourcePath, package: package),
              store.project.timeline.videoClips.contains(where: { $0.id == clip.id && $0.sourcePath == clip.sourcePath }) else {
            throw SOPCComparisonError("这张对照卡已更新，请重新选择。")
        }
        var record = try read(ComparisonCardRecord.self, at: card.appendingPathComponent("card.json"))
        let previous = record.recipe
        record.recipe.leftTitle = leftTitle
        record.recipe.rightTitle = rightTitle
        guard ![leftTitle, rightTitle].contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw SOPCComparisonError("请填写两侧标题。")
        }
        guard previous != record.recipe || leftTime != nil || rightTime != nil else { return }
        let project = store.project
        let map = try (leftTime != nil || rightTime != nil)
            ? TimelineMap(sourceSequence: project.timeline.sourceSequence, sourceDurations: durations) : nil
        var replacements: [(String, RecordingSourcePosition)] = []
        if let leftTime, let map {
            let left = try sourcePosition(leftTime, map: map)
            record.left = ComparisonAnchor(left)
            replacements.append(("assets/left.jpg", left))
        }
        if let rightTime, let map {
            let right = try sourcePosition(rightTime, map: map)
            record.right = ComparisonAnchor(right)
            replacements.append(("assets/right.jpg", right))
        }

        let revision = try newRevision(in: package)
        var attached = false
        defer { if !attached { try? fm.removeItem(at: revision) } }
        let source = revision.appendingPathComponent("source")
        let original = card.appendingPathComponent("source")
        let omitted = Set(replacements.map { $0.0 })
        try await Task.detached(priority: .userInitiated) {
            try copyDesign(from: original, to: source, excluding: omitted)
        }.value
        try Task.checkCancellation()
        for (path, position) in replacements {
            try await capture(.init(position), project: project, package: package, to: source.appendingPathComponent(path))
        }
        try writeTitles(in: source.appendingPathComponent("index.html"), previous: previous, updated: record.recipe)
        let size = try await render(source: source, to: revision.appendingPathComponent("render.mp4"), runtime: runtime)
        try Task.checkCancellation()
        try validateSession()
        if !replacements.isEmpty, store.project.timeline.sourceSequence != project.timeline.sourceSequence
            || store.project.sources != project.sources || store.project.media != project.media {
            throw SOPCComparisonError("录制时间线已改变，请重新取帧。")
        }
        try write(record, to: revision.appendingPathComponent("card.json"))
        try replaceSource(of: clip, with: revision, size: size, in: store, action: "修改对照卡")
        attached = true
    }

    @MainActor
    static func replaceSource(of clip: VideoClip, with revision: URL, size: (seconds: Double, aspect: Double),
                                      in store: EditorStore, action: String) throws {
        var timeline = store.project.timeline
        guard let index = timeline.videoClips.firstIndex(where: { $0.id == clip.id && $0.sourcePath == clip.sourcePath }) else {
            throw SOPCComparisonError(appLocalized("动效片段在渲染期间已被移除或替换。"))
        }
        // Read the current occurrence at commit time, preserving a concurrent
        // trim, move, visibility change, layer edit or changes to other clips.
        var revised = timeline.videoClips[index]
        guard size.seconds > revised.sourceStart else { throw SOPCComparisonError("新包装的时长不足以覆盖当前剪辑。") }
        let parent = clip.sourcePath.split(separator: "/").dropLast(2).joined(separator: "/")
        revised.sourcePath = parent + "/" + revision.lastPathComponent + "/render.mp4"
        revised.aspect = size.aspect
        revised.timing.duration = min(revised.timing.duration, (size.seconds - revised.sourceStart) / max(revised.playbackRate, 0.01))
        timeline.videoClips[index] = revised
        try store.replaceTimeline(with: timeline, actionName: action, discreteUndo: true)
    }

    static func render(source: URL, to output: URL, runtime: SOPCComparisonRuntime) async throws -> (seconds: Double, aspect: Double) {
        _ = try await runtime.run(["render", source.path, output.path, "30"])
        let asset = AVURLAsset(url: output)
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds >= 0.25, let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw SOPCComparisonError("包装结果没有可用的视频轨道。")
        }
        let size = try await track.load(.naturalSize)
        guard size.width > 0, size.height > 0 else { throw SOPCComparisonError("包装画面尺寸无效。") }
        return (seconds, size.height / size.width)
    }

    private static func prepareSource(recipe: SOPCComparisonRecipe, savedRecipe: UUID?, source: URL,
                                      library: URL, runtime: SOPCComparisonRuntime) async throws {
        let index = source.appendingPathComponent("index.html")
        let previous: SOPCComparisonRecipe
        if let savedRecipe {
            let directory = library.appendingPathComponent(savedRecipe.uuidString)
            previous = try read(SOPCComparisonRecipe.self, at: directory.appendingPathComponent("recipe.json"))
            guard previous.id == savedRecipe else { throw SOPCComparisonError("无法读取所选配方。") }
            try fm.copyItem(at: directory.appendingPathComponent("source"), to: source)
        } else {
            previous = .standard
            try fm.createDirectory(at: source.appendingPathComponent("assets"), withIntermediateDirectories: true)
            try Data(PackageResources.SOPCComparison_html).write(to: index)
            try fm.copyItem(at: runtime.directory.appendingPathComponent("gsap.min.js"),
                            to: source.appendingPathComponent("assets/gsap.min.js"))
        }
        try writeTitles(in: index, previous: previous, updated: recipe)
        try recipe.prompt.write(to: source.appendingPathComponent("Motion.md"), atomically: true, encoding: .utf8)
    }

    private static func writeTitles(in index: URL, previous: SOPCComparisonRecipe, updated recipe: SOPCComparisonRecipe) throws {
        guard previous.leftTitle != recipe.leftTitle || previous.rightTitle != recipe.rightTitle else { return }
        var html = try String(contentsOf: index, encoding: .utf8)
        for (id, old, new) in [("left-title", previous.leftTitle, recipe.leftTitle), ("right-title", previous.rightTitle, recipe.rightTitle)]
            where old != new {
            guard let range = captionRange(id, in: html) else {
                throw SOPCComparisonError("该标题已在 OpenMotion 自定义，请在深度编辑中修改。")
            }
            let text = new.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            html.replaceSubrange(range, with: text)
        }
        try html.write(to: index, atomically: true, encoding: .utf8)
    }

    private static func captionRange(_ id: String, in html: String) -> Range<String.Index>? {
        let pattern = #"<figcaption\b[^>]*\bid=["']"# + id + #"["'][^>]*>([^<]*)</figcaption>"#
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = expression.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)) else { return nil }
        return Range(match.range(at: 1), in: html)
    }

    private static func readCaption(_ id: String, in html: String) -> String? {
        guard let range = captionRange(id, in: html) else { return nil }
        return String(html[range]).replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    static func saveRecipe(clip: VideoClip, package: URL, name: String, prompt: String,
                           library: URL = libraryURL) throws -> SOPCComparisonRecipe {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let card = root(for: clip.sourcePath, package: package),
              var recipe = metadata(clip: clip, package: package) else { throw SOPCComparisonError("请先选择对照卡并填写配方名称。") }
        recipe.id = UUID()
        recipe.name = name
        recipe.prompt = prompt
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        let staging = library.appendingPathComponent("." + recipe.id.uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let source = card.appendingPathComponent("source")
        let target = staging.appendingPathComponent("source")
        try copyDesign(from: source, to: target, excluding: ["assets/left.jpg", "assets/right.jpg"])
        try recipe.prompt.write(to: target.appendingPathComponent("Motion.md"), atomically: true, encoding: .utf8)
        try write(recipe, to: staging.appendingPathComponent("recipe.json"))
        try fm.moveItem(at: staging, to: library.appendingPathComponent(recipe.id.uuidString))
        return recipe
    }

    /// Preserve the edited design (including native OpenMotion edit metadata),
    /// but never carry the two bound tutorial screenshots into another project.
    static func copyDesign(from source: URL, to destination: URL, excluding: Set<String>, prefix: String = "") throws {
        guard try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw SOPCComparisonError("配方中包含指向工程外部的链接，请先将资源复制进设计。")
        }
        try fm.createDirectory(at: destination, withIntermediateDirectories: false)
        for file in try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey]) {
            let path = prefix + file.lastPathComponent
            if excluding.contains(path) { continue }
            if prefix == ".hyperframes/" && !["studio-manual-edits.json", "studio-motion.json"].contains(file.lastPathComponent) {
                continue
            }
            let type = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey])
            guard type.isSymbolicLink != true else { throw SOPCComparisonError("配方中包含指向工程外部的链接，请先将资源复制进设计。") }
            let target = destination.appendingPathComponent(file.lastPathComponent)
            if type.isDirectory == true {
                try copyDesign(from: file, to: target, excluding: excluding, prefix: path + "/")
            } else if type.isRegularFile == true {
                try fm.copyItem(at: file, to: target)
            }
        }
    }

    // A split duplicates the clip's sourcePath. Each occurrence must own its
    // own draft, while the immutable rendered/source revision stays shared.
    // Honour a v0.3.0 draft only for the exact occurrence in its saved receipt.
    private static func studioLocation(card: URL, clipID: UUID, sourcePath: String) throws -> (draft: URL, receipt: URL) {
        let oldReceipt = card.appendingPathComponent("studio-session.json")
        let old = try? read(SOPCStudioSession.self, at: oldReceipt)
        let draft: URL
        let receipt: URL
        if old?.clipID == clipID, old?.sourcePath == sourcePath {
            draft = card.appendingPathComponent("studio")
            receipt = oldReceipt
        } else {
            draft = card.appendingPathComponent("studio-" + clipID.uuidString)
            receipt = draft.appendingPathComponent("studio-session.json")
        }
        let prefix = card.resolvingSymlinksInPath().path + "/"
        guard draft.resolvingSymlinksInPath().path.hasPrefix(prefix),
              receipt.resolvingSymlinksInPath().path.hasPrefix(prefix) else {
            throw SOPCComparisonError("动效草稿目录位于卡片之外。")
        }
        return (draft, receipt)
    }

    private static func studioRoot(for path: String, package: URL) -> URL? {
        root(for: path, package: package) ?? MotionSceneEngine.root(for: path, package: package)
    }

    static func studioSession(clip: VideoClip, package: URL) -> SOPCStudioSession? {
        guard let card = studioRoot(for: clip.sourcePath, package: package),
              let location = try? studioLocation(card: card, clipID: clip.id, sourcePath: clip.sourcePath),
              let session = try? read(SOPCStudioSession.self, at: location.receipt),
              session.sourcePath == clip.sourcePath, session.clipID == clip.id else { return nil }
        return session
    }

    static func openInStudio(clip: VideoClip, package: URL, runtime: SOPCComparisonRuntime = .bundled) async throws -> SOPCStudioSession {
        guard let card = studioRoot(for: clip.sourcePath, package: package) else { throw SOPCComparisonError(appLocalized("请选择动效片段。")) }
        let source = card.appendingPathComponent("source")
        guard try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw SOPCComparisonError("配方中包含指向工程外部的链接，请先将资源复制进设计。")
        }
        let location = try studioLocation(card: card, clipID: clip.id, sourcePath: clip.sourcePath)
        let name = MotionSceneEngine.kind(of: clip)?.title ?? appLocalized("SOPC 教程对照卡")
        let result = try await runtime.run(["edit", source.path, location.draft.path, name])
        struct Response: Decodable { let url: URL }
        let url = try JSONDecoder().decode(Response.self, from: result).url
        guard url.scheme == "http", ["127.0.0.1", "localhost", "::1"].contains(url.host) else {
            throw SOPCComparisonError("OpenMotion 编辑器未在本机启动。")
        }
        let session = SOPCStudioSession(clipID: clip.id, sourcePath: clip.sourcePath, url: url)
        try write(session, to: location.receipt)
        return session
    }

    static func closeStudio(_ session: SOPCStudioSession, package: URL, runtime: SOPCComparisonRuntime = .bundled) async {
        guard let card = studioRoot(for: session.sourcePath, package: package),
              let location = try? studioLocation(card: card, clipID: session.clipID, sourcePath: session.sourcePath),
              (try? read(SOPCStudioSession.self, at: location.receipt)) == session else { return }
        // A cancelled native sheet still owns its local Studio child.
        await Task.detached { _ = try? await runtime.run(["close", location.draft.path]) }.value
    }

    static func pullStudio(_ session: SOPCStudioSession, package: URL, to destination: URL,
                           runtime: SOPCComparisonRuntime) async throws {
        guard let directory = studioRoot(for: session.sourcePath, package: package) else {
            throw SOPCComparisonError(appLocalized("请选择动效片段。"))
        }
        let location = try studioLocation(card: directory, clipID: session.clipID, sourcePath: session.sourcePath)
        guard (try? read(SOPCStudioSession.self, at: location.receipt)) == session else {
            throw SOPCComparisonError(appLocalized("动效编辑会话已更新，请重新应用。"))
        }
        _ = try await runtime.run(["pull", location.draft.path, destination.path])
    }

    @MainActor
    static func acceptStudio(_ session: SOPCStudioSession, store: EditorStore, package: URL,
                             runtime: SOPCComparisonRuntime = .bundled,
                             validateSession: @MainActor () throws -> Void = {}) async throws {
        try validateSession()
        guard let current = store.project.timeline.videoClips.first(where: { $0.id == session.clipID && $0.sourcePath == session.sourcePath }),
              let card = root(for: current.sourcePath, package: package),
              studioSession(clip: current, package: package) == session else { throw SOPCComparisonError("这张对照卡已更新，请从最新版本重新打开。") }
        let revision = try newRevision(in: package)
        var attached = false
        defer { if !attached { try? fm.removeItem(at: revision) } }
        let source = revision.appendingPathComponent("source")
        try await pullStudio(session, package: package, to: source, runtime: runtime)
        let size = try await render(source: source, to: revision.appendingPathComponent("render.mp4"), runtime: runtime)
        try Task.checkCancellation()
        try validateSession()
        var record = try read(ComparisonCardRecord.self, at: card.appendingPathComponent("card.json"))
        let html = try String(contentsOf: source.appendingPathComponent("index.html"), encoding: .utf8)
        if let left = readCaption("left-title", in: html) { record.recipe.leftTitle = left }
        if let right = readCaption("right-title", in: html) { record.recipe.rightTitle = right }
        if let prompt = try? String(contentsOf: source.appendingPathComponent("Motion.md"), encoding: .utf8) {
            record.recipe.prompt = prompt
        }
        try write(record, to: revision.appendingPathComponent("card.json"))
        guard studioSession(clip: current, package: package) == session else {
            throw SOPCComparisonError("动效编辑会话已更新，请重新应用。")
        }
        try replaceSource(of: current, with: revision, size: size, in: store, action: "应用对照卡动效")
        attached = true
        await closeStudio(session, package: package, runtime: runtime)
    }
}
