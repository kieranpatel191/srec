import Foundation
import RecorderCore

/// A read-only projection of authored objects. Selections refer back to their
/// original IDs so trimming, undo and deep editing never require syncing a second timeline.
struct ProductionOutlineItem: Identifiable, Equatable, Sendable {
    let id: String
    let time: Double
    let kind: String
    let title: String
    var detail = ""
    var selection: EditorSelection?
    var spoken = false

    var timestamp: String {
        let seconds = Int(min(max(time, 0), 359_999))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    func matches(_ query: String) -> Bool {
        [title, detail, kind, timestamp].contains { $0.localizedStandardContains(query) }
    }

    static func build(project: RecorderProject, package: URL, map: TimelineMap?,
                      narration: [SOPCCardNarration]) -> [Self] {
        let timeline = project.timeline
        var items: [Self] = []
        for clip in timeline.videoClips {
            let kind: String
            var title: String?
            var detail = ""
            if let scene = MotionSceneEngine.kind(of: clip) {
                kind = scene.title
                let record = try? MotionSceneEngine.load(clip.sourcePath, in: package)
                title = record?.text.title
                detail = record?.text.detail ?? ""
            } else if SOPCComparisonEngine.isCard(clip) {
                kind = appLocalized("对照卡")
                if let recipe = SOPCComparisonEngine.details(clip: clip, package: package)?.recipe {
                    title = [recipe.leftTitle, recipe.rightTitle].joined(separator: " / ")
                }
            } else if TeamTemplateLibrary.isClip(clip) {
                kind = appLocalized("团队模板")
                if let record = try? TeamTemplateLibrary.details(clip: clip, package: package) {
                    title = record.template.name
                    detail = record.template.fields.filter { $0.type == .text }.compactMap { record.props[$0.key] }.joined(separator: " · ")
                }
            } else { continue }
            items.append(.init(id: clip.id.uuidString, time: clip.timing.startTime, kind: kind,
                               title: title ?? kind, detail: detail, selection: .videoClip(clip.id)))
        }
        for clip in timeline.animationClips {
            guard let preset = TutorialOverlayPreset.preset(for: clip.sourcePath) else { continue }
            let root = package.standardizedFileURL.resolvingSymlinksInPath()
            let url = root.appendingPathComponent(clip.sourcePath).standardizedFileURL.resolvingSymlinksInPath()
            let fields: [String]
            switch preset {
            case .step: fields = ["标题", "步骤"]
            case .keycap: fields = ["快捷键", "操作"]
            case .speaker: fields = ["姓名", "身份"]
            }
            let defaults = url.path.hasPrefix(root.path + "/") ? HTMLMotion.declaredParams(path: url.path) : []
            let values = fields.compactMap { key -> String? in
                if case let .string(value) = clip.properties[key] { return value }
                if case let .string(value) = defaults.first(where: { $0.name == key })?.value { return value }
                return nil
            }
            let kind = appLocalized(preset.rawValue)
            items.append(.init(id: clip.id.uuidString, time: clip.timing.startTime, kind: kind,
                               title: values.first ?? kind, detail: values.dropFirst().joined(separator: " · "),
                               selection: .animation(clip.id)))
        }
        for cue in timeline.subtitleCues {
            items.append(.init(id: cue.id.uuidString, time: cue.timing.startTime, kind: appLocalized("字幕"),
                               title: cue.text, detail: cue.secondaryText ?? "", selection: .subtitle(cue.id), spoken: true))
        }
        // Recognized evidence includes existing captions. Index authored text only once.
        let authored = Set(timeline.subtitleCues.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) + "|" + String(max(0, $0.timing.startTime)) })
        for (i, cue) in narration.enumerated() where !authored.contains(cue.text + "|" + String(cue.start)) {
            items.append(.init(id: "voice-\(i)", time: cue.start, kind: appLocalized("讲解"),
                               title: cue.text, selection: nil, spoken: true))
        }
        if let map {
            for marker in project.recordingMarkers {
                for position in map.outputPositions(forSourceTime: marker.sourceTime, sourceID: marker.resolvedSourceID) {
                    items.append(.init(id: marker.id.uuidString + position.segmentID.uuidString, time: position.time,
                                       kind: appLocalized("录制标记"), title: String(format: appLocalized("标记 %d"), marker.number)))
                }
            }
        }
        return items.filter { $0.time.isFinite && $0.time >= 0 }.sorted {
            $0.time == $1.time ? $0.id < $1.id : $0.time < $1.time
        }
    }
}
