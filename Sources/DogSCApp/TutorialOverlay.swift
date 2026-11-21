import Foundation
import RecorderCore

/// Portable built-ins in the same editable motion format as an imported overlay.
/// The project owns its template source, including when moved to another Mac.
enum TutorialOverlayPreset: String, CaseIterable {
    case keycap = "快捷键提示"
    case step = "步骤标签"
    case speaker = "讲者名牌"

    private static let folder = "assets/srec-tutorial"
    private var source: Data {
        switch self {
        case .keycap: Data(PackageResources.Keycap_html)
        case .step: Data(PackageResources.StepLabel_html)
        case .speaker: Data(PackageResources.SpeakerName_html)
        }
    }

    static func preset(for path: String) -> Self? {
        guard path.hasPrefix(folder + "/") else { return nil }
        return Self(rawValue: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
    }

    @MainActor
    func insert(in store: EditorStore, package: URL, at time: Double, outputDuration: Double) throws -> UUID {
        guard outputDuration.isFinite, outputDuration > 0, time.isFinite else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        let root = package.standardizedFileURL.resolvingSymlinksInPath()
        let relative = Self.folder + "/" + UUID().uuidString
        let directory = root.appendingPathComponent(relative, isDirectory: true)
        guard directory.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let path = relative + "/" + rawValue + ".dmhtml"
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try source.write(to: file, options: .atomic)
            let duration = HTMLMotion.declaredDuration(path: file.path) ?? 3
            return try store.addAnimation(sourcePath: path, at: time, outputDuration: outputDuration,
                                          sourceRange: 0...duration, width: 1, actionName: appLocalized(rawValue))
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    @MainActor
    static func setDuration(_ seconds: Double, of id: UUID, in store: EditorStore,
                            outputDuration: Double) throws {
        var timeline = store.project.timeline
        guard seconds.isFinite, seconds > 0,
              let i = timeline.animationClips.firstIndex(where: { $0.id == id }) else { return }
        let clip = timeline.animationClips[i]
        let layer = clip.layerIndex
        let neighbors = timeline.stickerClips.filter { $0.layerIndex == layer }.map(\.timing)
            + timeline.videoClips.filter { $0.layerIndex == layer }.map(\.timing)
            + timeline.animationClips.filter { $0.layerIndex == layer && $0.id != id }.map(\.timing)
        let ceiling = neighbors.map(\.startTime).filter { $0 >= clip.timing.endTime - 0.000_001 }.min() ?? outputDuration
        let timing = EditorOverlayTimingEditing.adjustedTiming(original: clip.timing, mode: .trailing,
            delta: seconds - clip.timing.duration, timelineDuration: min(ceiling, outputDuration))
        guard timing != clip.timing else { return }
        timeline.animationClips[i].timing = timing
        try store.replaceTimeline(with: timeline, actionName: appLocalized("调整动效时长"))
    }
}
