import Foundation
import ImageIO
import RecorderCore
import UniformTypeIdentifiers

enum MotionSceneKind: String, CaseIterable, Codable, Hashable {
    case chapter, brandSummary

    var title: String { appLocalized(self == .chapter ? "章节过场" : "品牌总结") }
    var duration: Double { self == .chapter ? 3 : 4 }
    var template: Data {
        self == .chapter ? Data(PackageResources.ChapterScene_html) : Data(PackageResources.BrandSummaryScene_html)
    }
    var initial: MotionSceneText {
        .init(title: appLocalized(self == .chapter ? "章节标题" : "本期要点"),
              detail: appLocalized(self == .chapter ? "本节要讲的内容" : "写下希望观众记住的结论"), brand: "SOPC")
    }
}

struct MotionSceneText: Codable, Equatable {
    var title: String
    var detail: String
    var brand: String
}

struct MotionSceneRevision: Codable, Identifiable {
    let id: UUID
    let previous: UUID?
    let number: Int
    let kind: MotionSceneKind
    let text: MotionSceneText
    let duration: Double
    let aspect: Double
}

enum MotionSceneEngine {
    private static let folder = "media/motion-scenes"

    static func kind(of clip: VideoClip) -> MotionSceneKind? { kind(of: clip.sourcePath) }

    private static func kind(of path: String) -> MotionSceneKind? {
        let parts = path.components(separatedBy: "/")
        guard parts.count == 5, parts[0] == "media", parts[1] == "motion-scenes",
              UUID(uuidString: parts[3]) != nil, parts[4] == "render.mp4" else { return nil }
        return MotionSceneKind(rawValue: parts[2])
    }

    static func root(for path: String, package: URL) -> URL? {
        guard kind(of: path) != nil else { return nil }
        let url = package.appendingPathComponent(path).deletingLastPathComponent()
        let canonical = package.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        guard url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(canonical) else { return nil }
        return url
    }

    static func path(kind: MotionSceneKind, id: UUID) -> String {
        folder + "/" + kind.rawValue + "/" + id.uuidString + "/render.mp4"
    }

    static func load(_ path: String, in package: URL) throws -> MotionSceneRevision {
        guard let root = root(for: path, package: package) else { throw SOPCComparisonError(appLocalized("无法读取此动效版本。")) }
        let record = try JSONDecoder().decode(MotionSceneRevision.self, from: Data(contentsOf: root.appendingPathComponent("scene.json")))
        guard self.path(kind: record.kind, id: record.id) == path else { throw SOPCComparisonError(appLocalized("无法读取此动效版本。")) }
        return record
    }

    static func history(clip: VideoClip, package: URL) -> [MotionSceneRevision] {
        var path = clip.sourcePath
        var result: [MotionSceneRevision] = [], seen = Set<UUID>()
        while let revision = try? load(path, in: package), seen.insert(revision.id).inserted {
            result.append(revision)
            guard let previous = revision.previous else { break }
            path = self.path(kind: revision.kind, id: previous)
        }
        return result
    }

    static func insertionTime(kind: MotionSceneKind, requested: Double, duration: Double) -> Double {
        min(max(0, requested), max(0, duration - kind.duration))
    }

    private static func textRange(id: String, html: String) -> Range<String.Index>? {
        let pattern = #"<(?:h1|p|span)\b[^>]*\bid=["']"# + id + #"["'][^>]*>([^<]*)</(?:h1|p|span)>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)) else { return nil }
        return Range(match.range(at: 1), in: html)
    }

    private static var fields: [(String, WritableKeyPath<MotionSceneText,String>)] { [
        ("scene-title", \.title), ("scene-detail", \.detail), ("brand", \.brand)
    ] }

    static func filledHTML(_ source: String, text: MotionSceneText, previous: MotionSceneText? = nil) throws -> String {
        guard !text.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SOPCComparisonError(appLocalized("请填写片段标题。"))
        }
        var html = source
        for (id, key) in fields where text[keyPath: key] != previous?[keyPath: key] {
            guard let range = textRange(id: id, html: html) else {
                throw SOPCComparisonError(appLocalized("这段文字已在动效编辑器中自定义，请在深度编辑中修改。"))
            }
            var value = text[keyPath:key]
            for (a,b) in [("&","&amp;"),("<","&lt;"),(">","&gt;")] { value = value.replacingOccurrences(of: a, with: b) }
            html.replaceSubrange(range, with: value)
        }
        return html
    }

    private static func readText(in source: URL, fallback: MotionSceneText) throws -> MotionSceneText {
        let html = try String(contentsOf: source.appendingPathComponent("index.html"), encoding: .utf8)
        var text = fallback
        for (id, key) in fields {
            guard let range = textRange(id: id, html: html) else { continue }
            var value = String(html[range])
            for (a,b) in [("&lt;","<"),("&gt;",">"),("&quot;","\""),("&#39;","'"),("&amp;","&")] { value = value.replacingOccurrences(of:a,with:b) }
            text[keyPath:key] = value
        }
        return text
    }

    private static func writeLogo(_ logo: URL, to file: URL) throws {
        guard let src = CGImageSourceCreateWithURL(logo as CFURL, nil),
              let bitmap = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 480,
                kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary),
              let dst = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw SOPCComparisonError(appLocalized("无法读取品牌标志图片。"))
        }
        CGImageDestinationAddImage(dst, bitmap, nil)
        guard CGImageDestinationFinalize(dst) else { throw SOPCComparisonError(appLocalized("无法保存品牌标志。")) }
    }

    enum Change {
        case create(MotionSceneKind, time: Double, duration: Double)
        case text(VideoClip)
        case studio(VideoClip, SOPCStudioSession)
        case restore(VideoClip, MotionSceneRevision)

        var clip: VideoClip? {
            switch self {
            case .create: nil
            case .text(let clip), .studio(let clip, _), .restore(let clip, _): clip
            }
        }
    }

    /// Every edit creates an immutable revision. Only the selected occurrence
    /// switches sources; old versions remain valid after save, undo or split.
    @MainActor @discardableResult
    static func apply(_ change: Change, text: MotionSceneText, logo: URL? = nil,
                      store: EditorStore, package: URL, runtime: SOPCComparisonRuntime = .bundled,
                      validate: @MainActor () throws -> Void = {}) async throws -> UUID {
        try Task.checkCancellation()
        try validate()
        let project = store.project
        let fm = FileManager.default
        let clip = change.clip
        let previous = try clip.map { try load($0.sourcePath, in: package) }
        let kind: MotionSceneKind
        if case let .create(value, time, duration) = change {
            guard time.isFinite, duration.isFinite, duration >= 0.25 else { throw SOPCComparisonError(appLocalized("当前时间线太短。")) }
            kind = value
        } else if let previous { kind = previous.kind } else { throw SOPCComparisonError(appLocalized("无法读取此动效版本。")) }

        let id = UUID(), relative = path(kind: kind, id: id)
        guard let revision = root(for: relative, package: package) else { throw SOPCComparisonError(appLocalized("动效素材目录位于工程之外。")) }
        try fm.createDirectory(at: revision, withIntermediateDirectories: true)
        var committed = false
        defer { if !committed { try? fm.removeItem(at: revision) } }
        let source = revision.appendingPathComponent("source")
        let video = revision.appendingPathComponent("render.mp4")
        var values = text
        let size: (seconds: Double, aspect: Double)
        switch change {
        case .restore(let clip, let restore):
            guard history(clip: clip, package: package).dropFirst().contains(where: { $0.id == restore.id }),
                  let origin = root(for: path(kind: kind, id: restore.id), package: package) else {
                throw SOPCComparisonError(appLocalized("无法读取此动效版本。"))
            }
            try await Task.detached(priority: .userInitiated) {
                try SOPCComparisonEngine.copyDesign(from: origin.appendingPathComponent("source"), to: source, excluding: [])
                try FileManager.default.copyItem(at: origin.appendingPathComponent("render.mp4"), to: video)
            }.value
            values = restore.text
            size = (restore.duration, restore.aspect)
        case .studio(let clip, let session):
            guard session.clipID == clip.id, session.sourcePath == clip.sourcePath else { throw CancellationError() }
            try await SOPCComparisonEngine.pullStudio(session, package: package, to: source, runtime: runtime)
            values = try readText(in: source, fallback: previous?.text ?? text)
            size = try await SOPCComparisonEngine.render(source: source, to: video, runtime: runtime)
        case .create, .text:
            if let clip, let origin = root(for: clip.sourcePath, package: package) {
                try await Task.detached(priority: .userInitiated) {
                    try SOPCComparisonEngine.copyDesign(from: origin.appendingPathComponent("source"), to: source,
                                                       excluding: logo == nil ? [] : ["assets/brand.png"])
                }.value
            } else {
                let assets = source.appendingPathComponent("assets")
                try fm.createDirectory(at: assets, withIntermediateDirectories: true)
                try kind.template.write(to: source.appendingPathComponent("index.html"))
                try fm.copyItem(at: runtime.directory.appendingPathComponent("gsap.min.js"), to: assets.appendingPathComponent("gsap.min.js"))
                if logo == nil { try Data(PackageResources.SceneMark_png).write(to: assets.appendingPathComponent("brand.png")) }
            }
            if let logo { try writeLogo(logo, to: source.appendingPathComponent("assets/brand.png")) }
            let index = source.appendingPathComponent("index.html")
            let html = try filledHTML(String(contentsOf: index, encoding: .utf8), text: values, previous: previous?.text)
            try html.write(to: index, atomically: true, encoding: .utf8)
            size = try await SOPCComparisonEngine.render(source: source, to: video, runtime: runtime)
        }
        try Task.checkCancellation()
        try validate()
        if case let .studio(clip, session) = change, SOPCComparisonEngine.studioSession(clip: clip, package: package) != session { throw CancellationError() }
        let record = MotionSceneRevision(id: id, previous: previous?.id, number: (previous?.number ?? 0) + 1,
                                       kind: kind, text: values, duration: size.seconds, aspect: size.aspect)
        try JSONEncoder().encode(record).write(to: revision.appendingPathComponent("scene.json"), options: .atomic)
        if let clip {
            try SOPCComparisonEngine.replaceSource(of: clip, with: revision, size: size, in: store, action: appLocalized("修改动效片段"))
            committed = true
            return clip.id
        }
        guard case let .create(_, requested, duration) = change,
              store.project.timeline.sourceSequence == project.timeline.sourceSequence, store.project.media == project.media,
              store.project.sources == project.sources else { throw SOPCComparisonError(appLocalized("时间线已更新，请重新选择位置。")) }
        let start = insertionTime(kind: kind, requested: requested, duration: duration)
        var timeline = store.project.timeline
        let timing = OverlayTiming(startTime: start, duration: min(size.seconds, duration - start))
        var newClip = VideoClip(timing: timing, sourcePath: relative, width: 1, aspect: size.aspect, volume: 0)
        newClip.layerIndex = timeline.visualLayer(for: timing)
        timeline.videoClips.append(newClip)
        try store.replaceTimeline(with: timeline, actionName: appLocalized("添加动效片段"), discreteUndo: true)
        committed = true
        store.selection = .videoClip(newClip.id)
        return newClip.id
    }
}
