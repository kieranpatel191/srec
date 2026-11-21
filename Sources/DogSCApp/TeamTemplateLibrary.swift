import AppKit
import AVFoundation
import RecorderCore

struct TeamTemplateField: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case text, color }
    let key: String
    let label: String
    let type: Kind
    let defaultValue: String
    var id: String { key }
    enum CodingKeys: String, CodingKey { case key, label, type, defaultValue = "default" }
}

struct TeamTemplate: Identifiable, Sendable {
    struct Manifest: Codable, Equatable, Sendable {
        let version: Int
        let name: String
        let compositionId: String
        let fields: [TeamTemplateField]
    }

    let id: UUID
    let directory: URL
    let manifest: Manifest
    var name: String { manifest.name }
    var fields: [TeamTemplateField] { manifest.fields }
    var defaults: [String: String] { Dictionary(uniqueKeysWithValues: fields.map { ($0.key, $0.defaultValue) }) }

    func resolved(_ props: [String: String]) throws -> [String: String] {
        var values = defaults
        for field in fields {
            guard let value = props[field.key] else { continue }
            if field.type == .color {
                guard let color = HexColor(value) else { throw SOPCComparisonError(appLocalized("请使用六位十六进制颜色。")) }
                values[field.key] = color.hexString
            } else { values[field.key] = value }
        }
        return values
    }
}

enum TeamTemplateMode: Hashable { case create(anchor: Double), edit(UUID) }

enum TeamTemplateLibrary {
    private static let folder = "assets/srec-team"
    private static let manifestFile = "srec-template.json"
    private static var fm: FileManager { .default }
    static var libraryURL: URL { fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("SREC/Packaging/TeamTemplates", isDirectory: true) }

    static func templates(library: URL = libraryURL) throws -> [TeamTemplate] {
        guard fm.fileExists(atPath: library.path) else { return [] }
        return try fm.contentsOfDirectory(at: library, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .compactMap { url -> TeamTemplate? in
                guard let id = UUID(uuidString: url.lastPathComponent) else { return nil }
                return try? template(at: url, id: id)
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @MainActor static func importFromFinder(completion: @escaping @MainActor (Result<TeamTemplate, Error>) -> Void) {
        AppFilePanel.open(configure: { panel in
            panel.title = appLocalized("导入团队模板")
            panel.message = appLocalized("选择包含 srec-template.json 和 bundle 的模板文件夹。")
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
        }) { urls in
            guard let source = urls?.first else { return }
            Task { @MainActor in
                do { completion(.success(try await Task.detached(priority: .userInitiated) { try importPackage(at: source) }.value)) }
                catch { completion(.failure(error)) }
            }
        }
    }

    /// Only the compiled static bundle and its declarative manifest are imported.
    static func importPackage(at source: URL, library: URL = libraryURL) throws -> TeamTemplate {
        let id = UUID()
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        guard !library.standardizedFileURL.path.hasPrefix(source.standardizedFileURL.path + "/") else {
            throw SOPCComparisonError(appLocalized("请选择一个已构建的团队模板文件夹。"))
        }
        let staging = library.appendingPathComponent(".import-" + id.uuidString)
        defer { try? fm.removeItem(at: staging) }
        try copyTemplate(source, to: staging, id: id)
        let pending = try template(at: staging, id: id)
        for installed in try templates(library: library) where installed.manifest == pending.manifest {
            if fm.contentsEqual(atPath: installed.directory.appendingPathComponent("bundle").path,
                                andPath: staging.appendingPathComponent("bundle").path) { return installed }
        }
        let destination = library.appendingPathComponent(id.uuidString)
        try fm.moveItem(at: staging, to: destination)
        return TeamTemplate(id: id, directory: destination, manifest: pending.manifest)
    }

    private static func require(_ url: URL, type: FileAttributeType) throws {
        guard (try? fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == type else {
            throw SOPCComparisonError(appLocalized("模板缺少必要文件，或包含不支持的链接。") + " " + url.lastPathComponent)
        }
    }

    private static func template(at directory: URL, id: UUID) throws -> TeamTemplate {
        try require(directory, type: .typeDirectory)
        let file = directory.appendingPathComponent(manifestFile), bundle = directory.appendingPathComponent("bundle")
        try require(file, type: .typeRegular)
        try require(bundle, type: .typeDirectory)
        try require(bundle.appendingPathComponent("index.html"), type: .typeRegular)
        let spec: TeamTemplate.Manifest
        do { spec = try JSONDecoder().decode(TeamTemplate.Manifest.self, from: Data(contentsOf: file)) }
        catch { throw SOPCComparisonError(appLocalized("无法读取团队模板清单。") + " " + error.localizedDescription) }
        let keys = spec.fields.map(\.key)
        guard spec.version == 1, !spec.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              spec.compositionId.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil,
              Set(keys).count == keys.count, spec.fields.allSatisfy({ field in
                  !field.key.isEmpty && !["__proto__", "constructor", "prototype"].contains(field.key)
                      && !field.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && (field.type != .color || HexColor(field.defaultValue) != nil)
              }) else { throw SOPCComparisonError(appLocalized("团队模板的版本、合成名称或参数格式无效。")) }
        return TeamTemplate(id: id, directory: directory, manifest: spec)
    }

    /// Enumerate each directory without following links and copy only regular files.
    /// This also rejects links and devices in bundles reopened from a moved project.
    private static func copyTemplate(_ source: URL, to destination: URL, id: UUID) throws {
        _ = try template(at: source, id: id)
        try fm.createDirectory(at: destination, withIntermediateDirectories: false)
        try fm.copyItem(at: source.appendingPathComponent(manifestFile), to: destination.appendingPathComponent(manifestFile))
        func copyDirectory(_ from: URL, _ to: URL) throws {
            try fm.createDirectory(at: to, withIntermediateDirectories: false)
            for item in try fm.contentsOfDirectory(at: from, includingPropertiesForKeys: nil) {
                let target = to.appendingPathComponent(item.lastPathComponent)
                if try fm.attributesOfItem(atPath: item.path)[.type] as? FileAttributeType == .typeDirectory {
                    try copyDirectory(item, target)
                } else {
                    try require(item, type: .typeRegular)
                    let filename = item.lastPathComponent.lowercased()
                    if filename.hasSuffix(".js.map") || filename.hasSuffix(".css.map") { continue }
                    try fm.copyItem(at: item, to: target)
                    try require(target, type: .typeRegular)
                }
            }
        }
        let bundle = destination.appendingPathComponent("bundle")
        try copyDirectory(source.appendingPathComponent("bundle"), bundle)
        try redactBuildDirectory(in: bundle.appendingPathComponent("index.html"))
        try validateEntryAssets(at: bundle)
    }

    /// Remotion embeds the author's local build directory as an isolated metadata
    /// assignment. Replace only its JSON string, keeping all runtime assets and JS.
    private static func redactBuildDirectory(in entry: URL) throws {
        var html = try String(contentsOf: entry, encoding: .utf8)
        let assignment = try NSRegularExpression(
            pattern: #"<script(?:\s[^>]*)?>\s*window\.remotion_cwd\s*=\s*("(?:\\.|[^"\\])*")\s*;?\s*</script\s*>"#,
            options: [.caseInsensitive])
        var changed = false
        for match in assignment.matches(in: html, range: NSRange(html.startIndex..., in: html)).reversed() {
            guard let range = Range(match.range(at: 1), in: html),
                  let path = try? JSONDecoder().decode(String.self, from: Data(html[range].utf8)) else { continue }
            guard path.hasPrefix("/") || path.hasPrefix("\\\\") || path.lowercased().hasPrefix("file://")
                    || path.range(of: #"^[A-Za-z]:[/\\]"#, options: .regularExpression) != nil else { continue }
            html.replaceSubrange(range, with: "null")
            changed = true
        }
        if changed { try html.write(to: entry, atomically: true, encoding: .utf8) }
    }

    // The renderer serves this directory on loopback. Reject explicit external
    // or escaping entry resources before publishing the import to the library.
    private static func validateEntryAssets(at bundle: URL) throws {
        let entry = bundle.appendingPathComponent("index.html")
        let document = try String(contentsOf: entry, encoding: .utf8)
        let assets = try NSRegularExpression(pattern: #"(?is)<(?:script|link|img|audio|video|source|iframe)\b[^<>]*?\b(?:src|href|poster)\s*=\s*["']([^"']+)["']"#)
        let range = NSRange(document.startIndex..., in: document)
        for match in assets.matches(in: document, range: range) {
            guard let capture = Range(match.range(at: 1), in: document) else { continue }
            let ref = String(document[capture]).trimmingCharacters(in: .whitespacesAndNewlines)
            if ref.hasPrefix("data:") || ref.hasPrefix("blob:") || ref.hasPrefix("#") { continue }
            guard let parts = URLComponents(string: ref), parts.scheme == nil, parts.host == nil,
                  !ref.hasPrefix("//"), !ref.contains("\\") else {
                throw SOPCComparisonError(appLocalized("模板入口引用了包外资源。") + " " + ref)
            }
            let path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if path.isEmpty { continue }
            let asset = bundle.appendingPathComponent(path).standardizedFileURL
            guard asset.path.hasPrefix(bundle.standardizedFileURL.path + "/") else {
                throw SOPCComparisonError(appLocalized("模板入口引用了包外资源。") + " " + ref)
            }
            try require(asset, type: .typeRegular)
        }
    }

    private static func pathIDs(_ path: String) -> (instance: UUID, version: UUID)? {
        let p = path.components(separatedBy: "/")
        guard p.count == 6, p[0] + "/" + p[1] == folder, p[3] == "versions", p[5] == "render.mp4",
              let instance = UUID(uuidString: p[2]), let version = UUID(uuidString: p[4]) else { return nil }
        return (instance, version)
    }
    static func isClip(_ clip: VideoClip) -> Bool { pathIDs(clip.sourcePath) != nil }

    private static func contained(_ relative: String, in package: URL) throws -> URL {
        let root = package.standardizedFileURL.resolvingSymlinksInPath()
        let url = root.appendingPathComponent(relative).standardizedFileURL
        var check = root
        for part in relative.components(separatedBy: "/") {
            check.appendPathComponent(part)
            if (try? fm.attributesOfItem(atPath: check.path)[.type] as? FileAttributeType) == .typeSymbolicLink {
                throw SOPCComparisonError(appLocalized("团队素材目录包含无效链接。"))
            }
        }
        guard url.path.hasPrefix(root.path + "/"), url.resolvingSymlinksInPath().path == url.path else {
            throw SOPCComparisonError(appLocalized("团队素材目录包含无效链接。"))
        }
        return url
    }

    static func details(clip: VideoClip, package: URL) throws -> (template: TeamTemplate, props: [String: String]) {
        guard let ids = pathIDs(clip.sourcePath) else { throw SOPCComparisonError(appLocalized("无法读取团队模板片段。")) }
        let base = folder + "/" + ids.instance.uuidString
        let source = try template(at: contained(base + "/template", in: package), id: ids.instance)
        let propsFile = try contained(base + "/versions/" + ids.version.uuidString + "/props.json", in: package)
        try require(propsFile, type: .typeRegular)
        return (source, try source.resolved(JSONDecoder().decode([String:String].self, from: Data(contentsOf: propsFile))))
    }

    @MainActor static func apply(_ mode: TeamTemplateMode, template: TeamTemplate, props: [String:String],
                                 store: EditorStore, package: URL, outputDuration: Double,
                                 runtime: SOPCComparisonRuntime = .bundled,
                                 validate: @MainActor () throws -> Void = {}) async throws -> UUID {
        try Task.checkCancellation()
        try validate()
        let project = store.project
        let savedClip: VideoClip?
        let instance: UUID
        let actual: TeamTemplate
        switch mode {
        case .create(let anchor):
            guard anchor.isFinite, anchor >= 0, outputDuration.isFinite, outputDuration - anchor >= 0.25 else {
                throw SOPCComparisonError(appLocalized("请在片尾前至少留出 0.25 秒。"))
            }
            savedClip = nil
            instance = UUID()
            actual = template
        case .edit(let id):
            guard let clip = project.timeline.videoClips.first(where: { $0.id == id }), let ids = pathIDs(clip.sourcePath) else {
                throw SOPCComparisonError(appLocalized("无法读取团队模板片段。"))
            }
            savedClip = clip
            instance = ids.instance
            actual = try details(clip: clip, package: package).template
        }
        let values = try actual.resolved(props)
        let stage = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: package, create: true)
        defer { try? fm.removeItem(at: stage) }
        let instanceFolder = stage.appendingPathComponent("instance")
        let copied = instanceFolder.appendingPathComponent("template")
        let version = UUID().uuidString
        let revision = instanceFolder.appendingPathComponent("versions/" + version)
        try fm.createDirectory(at: revision, withIntermediateDirectories: true)
        try await Task.detached(priority: .userInitiated) { try copyTemplate(actual.directory, to: copied, id: actual.id) }.value
        try Task.checkCancellation()
        let propsFile = revision.appendingPathComponent("props.json")
        try JSONEncoder().encode(values).write(to: propsFile, options: .atomic)
        let movie = revision.appendingPathComponent("render.mp4")
        _ = try await runtime.run(["team-render", copied.appendingPathComponent("bundle").path, actual.manifest.compositionId, propsFile.path, movie.path])
        let asset = AVURLAsset(url: movie)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw SOPCComparisonError(appLocalized("包装结果没有可用的视频轨道。"))
        }
        let size = try await track.load(.naturalSize), duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration >= 0.25, size.width > 0, size.height > 0 else {
            throw SOPCComparisonError(appLocalized("包装画面尺寸或时长无效。"))
        }
        try Task.checkCancellation()
        try validate()
        let base = folder + "/" + instance.uuidString
        let relative = base + "/versions/" + version + "/render.mp4"
        let target = try contained(savedClip == nil ? base : base + "/versions/" + version, in: package)
        var timeline = store.project.timeline
        let clipID: UUID
        if let before = savedClip {
            guard let index = timeline.videoClips.firstIndex(where: { $0.id == before.id && $0.sourcePath == before.sourcePath }) else {
                throw SOPCComparisonError(appLocalized("动效片段在渲染期间已被移除或替换。"))
            }
            let clip = timeline.videoClips[index]
            guard clip.sourceStart + clip.timing.duration * clip.playbackRate <= duration + 0.001 else {
                throw SOPCComparisonError(appLocalized("新包装的时长不足以覆盖当前剪辑。"))
            }
            timeline.videoClips[index].sourcePath = relative
            timeline.videoClips[index].aspect = size.height / size.width
            clipID = clip.id
        } else if case .create(let anchor) = mode {
            guard project.timeline.sourceSequence == timeline.sourceSequence, store.project.sources == project.sources,
                  store.project.media == project.media else { throw SOPCComparisonError(appLocalized("时间线已更新，请重新选择位置。")) }
            let timing = OverlayTiming(startTime: anchor, duration: min(duration, outputDuration - anchor))
            var clip = VideoClip(timing: timing, sourcePath: relative, width: 1, aspect: size.height / size.width, volume: 0)
            clip.layerIndex = timeline.visualLayer(for: timing)
            timeline.videoClips.append(clip)
            clipID = clip.id
        } else { throw CancellationError() }
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: savedClip == nil ? instanceFolder : revision, to: target)
        do { try store.replaceTimeline(with: timeline, actionName: appLocalized(savedClip == nil ? "插入团队模板" : "修改团队模板")) }
        catch { try? fm.removeItem(at: target); throw error }
        store.selection = .videoClip(clipID)
        return clipID
    }
}
