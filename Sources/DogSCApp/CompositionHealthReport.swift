import Foundation
import RecorderCore

/// A cheap, deterministic quality pass shared by the export sheet and tests.
/// It catches timeline mistakes that can make an otherwise valid export look
/// broken, especially when an automatic plan mixes full-screen cards and zooms.
struct CompositionHealthReport: Equatable, Sendable {
    enum Severity: Int, Codable, Sendable {
        case note = 1
        case warning = 2
        case blocking = 3
    }

    struct Issue: Equatable, Identifiable, Sendable {
        let id: String
        let severity: Severity
        let title: String
        let detail: String
        let startTime: Double?
    }

    let issues: [Issue]

    var blockingIssues: [Issue] { issues.filter { $0.severity == .blocking } }
    var warnings: [Issue] { issues.filter { $0.severity == .warning } }
    var isHealthy: Bool { issues.isEmpty }

    static func inspect(project: RecorderProject, duration: Double) -> Self {
        let timeline = project.timeline
        var issues: [Issue] = []

        let fullScreenCards = timeline.videoClips.compactMap { clip -> OverlayTiming? in
            guard let kind = MotionSceneEngine.kind(of: clip), kind == .chapter || kind == .brandSummary else {
                return nil
            }
            return clip.timing
        }
        for zoom in timeline.zoomClips {
            guard let card = fullScreenCards.first(where: {
                $0.startTime < zoom.endTime && zoom.startTime < $0.endTime
            }) else { continue }
            issues.append(.init(
                id: "zoom-hidden-\(zoom.id.uuidString)",
                severity: .warning,
                title: appLocalized("自动运镜被全屏包装覆盖"),
                detail: String(format: appLocalized("%@ 至 %@ 的运镜与全屏章节或片尾重叠，成片中可能看不出运镜效果。"),
                               clock(zoom.startTime), clock(min(zoom.endTime, card.endTime))),
                startTime: zoom.startTime
            ))
        }

        let captions = timeline.subtitleCues.sorted { $0.timing.startTime < $1.timing.startTime }
        for pair in zip(captions, captions.dropFirst()) {
            guard pair.0.timing.endTime > pair.1.timing.startTime + 0.01 else { continue }
            issues.append(.init(
                id: "subtitle-overlap-\(pair.1.id.uuidString)",
                severity: .warning,
                title: appLocalized("字幕时间重叠"),
                detail: appLocalized("两条字幕同时出现，导出后可能互相遮挡。"),
                startTime: pair.1.timing.startTime
            ))
        }

        for cue in captions where cue.timing.startTime < -0.001 || cue.timing.endTime > duration + 0.001 {
            issues.append(.init(
                id: "subtitle-out-of-range-\(cue.id.uuidString)",
                severity: .blocking,
                title: appLocalized("字幕超出视频范围"),
                detail: appLocalized("请调整字幕时间后再导出。"),
                startTime: cue.timing.startTime
            ))
        }

        return .init(issues: issues)
    }

    private static func clock(_ value: Double) -> String {
        let safe = max(0, value.isFinite ? value : 0)
        let minutes = Int(safe) / 60
        let seconds = safe.truncatingRemainder(dividingBy: 60)
        return String(format: "%02d:%05.2f", minutes, seconds)
    }
}
