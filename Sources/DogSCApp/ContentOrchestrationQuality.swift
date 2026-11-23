import Foundation
import SwiftUI

/// A deterministic preflight for an AI proposal. It runs before the timeline
/// transaction and gives the user a compact explanation when a proposal needs
/// another look. It never mutates the project or silently drops an item.
enum SRECOrchestrationIssueSeverity: String, Codable, CaseIterable, Sendable {
    case blocking
    case warning

    var title: String {
        switch self {
        case .blocking: return appLocalized("需要处理")
        case .warning: return appLocalized("建议检查")
        }
    }
}

struct SRECOrchestrationQualityIssue: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let severity: SRECOrchestrationIssueSeverity
    let title: String
    let detail: String
}

struct SRECOrchestrationQualityReport: Codable, Equatable, Sendable {
    let issues: [SRECOrchestrationQualityIssue]
    let selectedVisualCount: Int
    let evidenceBackedCount: Int

    var blockingIssues: [SRECOrchestrationQualityIssue] {
        issues.filter { $0.severity == .blocking }
    }

    var warnings: [SRECOrchestrationQualityIssue] {
        issues.filter { $0.severity == .warning }
    }

    var isReadyToApply: Bool { blockingIssues.isEmpty && selectedVisualCount > 0 }

    var summary: String {
        if !blockingIssues.isEmpty {
            return String(format: appLocalized("%d 项需要处理"), blockingIssues.count)
        }
        if !warnings.isEmpty {
            return String(format: appLocalized("可应用 · %d 项建议检查"), warnings.count)
        }
        return appLocalized("已通过编排检查")
    }
}

enum SRECOrchestrationQualityAudit {
    static func inspect(_ plan: SRECContentOrchestrationPlan) -> SRECOrchestrationQualityReport {
        let skill = plan.brief.skillID.flatMap(SRECContentSkillRegistry.skill(id:))
            ?? SRECContentSkillRegistry.skill(for: plan.brief.mode)
        let evidenceIDs = Set(plan.evidence.map(\.id))
        var issues: [SRECOrchestrationQualityIssue] = []
        var seenIDs = Set<UUID>()
        var selectedVisualCount = 0
        var evidenceBackedCount = 0

        func add(_ id: String, _ severity: SRECOrchestrationIssueSeverity, _ title: String, _ detail: String) {
            issues.append(.init(id: id, severity: severity, title: title, detail: detail))
        }

        if plan.brief.skillID == nil {
            add("skill-metadata-missing", .warning, appLocalized("技能版本未记录"),
                appLocalized("这是旧方案格式。重新生成后会记录模式技能版本，便于复现和比较。"))
        } else if plan.brief.skillID != skill.id {
            add("skill-mismatch", .warning, appLocalized("技能版本与当前模式不同"),
                appLocalized("当前方案保留原技能版本，继续应用不会改写原有编排。"))
        }

        if plan.brief.promptDigest == nil {
            add("prompt-digest-missing", .warning, appLocalized("提示词快照未记录"),
                appLocalized("这是旧方案格式。重新生成后可以比较提示词规则是否发生变化。"))
        }

        for visual in plan.visuals where visual.selected {
            selectedVisualCount += 1
            guard seenIDs.insert(visual.id).inserted else {
                add("duplicate-visual-\(visual.id.uuidString)", .blocking, appLocalized("发现重复包装项"),
                    appLocalized("同一个包装项出现了两次，应用前需要重新生成方案。"))
                continue
            }
            guard visual.start.isFinite, visual.duration.isFinite, visual.start >= 0, visual.duration > 0 else {
                add("invalid-visual-\(visual.id.uuidString)", .blocking, appLocalized("包装时间无效"),
                    appLocalized("开始时间或持续时间不是有效数值，无法安全写入时间线。"))
                continue
            }
            let validEvidence = visual.evidenceIDs.filter { evidenceIDs.contains($0) }
            if !validEvidence.isEmpty { evidenceBackedCount += 1 }
            if !visual.evidenceIDs.isEmpty && validEvidence.count != visual.evidenceIDs.count {
                add("missing-evidence-\(visual.id.uuidString)", .warning, appLocalized("部分依据已失效"),
                    appLocalized("该包装仍可预览，但建议跳回原始讲解确认位置。"))
            } else if validEvidence.isEmpty && visual.intent != .caption {
                add("unbacked-visual-\(visual.id.uuidString)", .warning, appLocalized("包装缺少可定位依据"),
                    appLocalized("它可以继续保留，但应用前建议检查时间点和标题是否准确。"))
            }
            if !skill.preferredVisualIntents.contains(visual.intent) {
                add("style-intent-\(visual.id.uuidString)", .warning, appLocalized("包装风格超出当前技能偏好"),
                    appLocalized("可以应用，但当前模式通常不会优先使用这种包装。"))
            }
            if visual.confidence < 0.55 {
                add("low-confidence-\(visual.id.uuidString)", .warning, appLocalized("候选置信度较低"),
                    appLocalized("建议先试听或跳到依据位置确认，再决定是否保留。"))
            }
        }

        let motionCount = plan.visuals.filter { $0.selected && $0.intent == .zoom }.count
        if motionCount > skill.maximumMotionCount {
            add("motion-budget", .warning, appLocalized("自动运镜超过当前模式预算"),
                String(format: appLocalized("当前有 %d 个运镜，建议控制在 %d 个以内。"), motionCount, skill.maximumMotionCount))
        }

        if selectedVisualCount == 0 {
            add("empty-selection", .blocking, appLocalized("没有选中的包装项"),
                appLocalized("至少保留一项章节、字幕、运镜或片尾后才能应用。"))
        }

        return SRECOrchestrationQualityReport(issues: issues,
                                              selectedVisualCount: selectedVisualCount,
                                              evidenceBackedCount: evidenceBackedCount)
    }
}

struct AutoOrganizeQualityBanner: View {
    let report: SRECOrchestrationQualityReport

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: report.isReadyToApply ? (report.warnings.isEmpty ? "checkmark.seal.fill" : "eye.fill") : "exclamationmark.triangle.fill")
                .foregroundStyle(report.isReadyToApply ? (report.warnings.isEmpty ? .green : .orange) : .red)
            VStack(alignment: .leading, spacing: 3) {
                Text(report.summary).font(.caption.weight(.semibold))
                if let issue = report.issues.first {
                    Text(issue.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
