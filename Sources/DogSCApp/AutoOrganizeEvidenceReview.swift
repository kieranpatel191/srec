import SwiftUI

/// A review-ready explanation for one generated packaging candidate.
///
/// The planner stores references to source evidence, while the editor needs a
/// compact and human-readable explanation. Keeping this projection separate
/// means old drafts continue to decode and the explanation can evolve without
/// changing the timeline transaction.
struct AutoOrganizeEvidenceTrace: Identifiable, Equatable, Sendable {
    enum Quality: String, CaseIterable, Sendable {
        case strong
        case review
        case weak
        case unavailable

        var title: String {
            switch self {
            case .strong: return appLocalized("证据充分")
            case .review: return appLocalized("建议看一眼")
            case .weak: return appLocalized("依据较弱")
            case .unavailable: return appLocalized("没有可定位依据")
            }
        }

        var symbol: String {
            switch self {
            case .strong: return "checkmark.seal.fill"
            case .review: return "eye.fill"
            case .weak: return "exclamationmark.triangle.fill"
            case .unavailable: return "questionmark.circle"
            }
        }
    }

    let id: UUID
    let section: AutoOrganizeSection
    let title: String
    let reason: String
    let evidenceIDs: [String]
    let evidence: [SRECEvidence]
    let confidence: Double
    let quality: Quality

    var evidenceSummary: String {
        guard !evidence.isEmpty else { return appLocalized("没有可定位的原始证据") }
        return evidence.map { item in
            let time = SubtitleSRTDisplay.time(item.start)
            let label = item.text?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let label, !label.isEmpty {
                return "\(time) · \(label)"
            }
            return "\(time) · \(item.kind.displayName)"
        }.joined(separator: "\n")
    }

    var confidenceText: String {
        String(format: appLocalized("置信度 %.0f%%"), confidence * 100)
    }
}

extension SRECEvidenceKind {
    var displayName: String {
        switch self {
        case .narration: return appLocalized("讲解")
        case .visualChange: return appLocalized("画面变化")
        case .ocr: return appLocalized("画面文字")
        case .pointer: return appLocalized("指针操作")
        case .audio: return appLocalized("声音")
        case .face: return appLocalized("人物画面")
        case .scene: return appLocalized("场景")
        case .userNote: return appLocalized("用户备注")
        }
    }
}

enum AutoOrganizeEvidenceResolver {
    static func trace(for item: AutoOrganizePlanItem, plan: AutoOrganizePlan) -> AutoOrganizeEvidenceTrace {
        let evidenceByID = Dictionary(uniqueKeysWithValues: (plan.orchestration?.evidence ?? []).map { ($0.id, $0) })
        let resolved = item.evidenceIDs.compactMap { evidenceByID[$0] }
        let quality: AutoOrganizeEvidenceTrace.Quality
        if item.evidenceInvalid || resolved.isEmpty {
            quality = .unavailable
        } else if item.confidence >= 0.8 {
            quality = .strong
        } else if item.confidence >= 0.55 {
            quality = .review
        } else {
            quality = .weak
        }
        return AutoOrganizeEvidenceTrace(
            id: item.id,
            section: item.section,
            title: item.title,
            reason: item.evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? defaultReason(for: item.section, evidence: resolved)
                : item.evidence,
            evidenceIDs: item.evidenceIDs,
            evidence: resolved,
            confidence: min(max(item.confidence, 0), 1),
            quality: quality
        )
    }

    static func traces(for plan: AutoOrganizePlan, selectedOnly: Bool = false) -> [AutoOrganizeEvidenceTrace] {
        plan.items
            .filter { !selectedOnly || $0.selected }
            .map { trace(for: $0, plan: plan) }
    }

    static func recommendedSelection(for plan: AutoOrganizePlan) -> Set<UUID> {
        Set(plan.items.compactMap { item in
            let trace = trace(for: item, plan: plan)
            guard trace.quality != .unavailable, item.confidence >= 0.55 else { return nil }
            return item.id
        })
    }

    private static func defaultReason(for section: AutoOrganizeSection, evidence: [SRECEvidence]) -> String {
        let subject = evidence.first?.kind.displayName ?? appLocalized("时间线证据")
        switch section {
        case .hook: return String(format: appLocalized("根据 %@ 识别开场重点"), subject)
        case .problem: return String(format: appLocalized("根据 %@ 识别问题背景"), subject)
        case .demo, .steps: return String(format: appLocalized("根据 %@ 识别可展示的操作"), subject)
        case .benefits: return String(format: appLocalized("根据 %@ 识别结果和收益"), subject)
        case .architecture: return String(format: appLocalized("根据 %@ 识别方案结构"), subject)
        case .callToAction: return String(format: appLocalized("根据 %@ 识别下一步"), subject)
        case .lowerThird: return String(format: appLocalized("根据 %@ 安排讲者信息"), subject)
        case .chapters: return String(format: appLocalized("根据 %@ 划分内容章节"), subject)
        case .captions: return String(format: appLocalized("根据 %@ 生成字幕"), subject)
        case .pauses: return String(format: appLocalized("根据 %@ 检测可试听的停顿"), subject)
        case .retakes: return String(format: appLocalized("根据 %@ 识别重说口误与语气水词"), subject)
        case .motion: return String(format: appLocalized("根据 %@ 安排轻微聚焦"), subject)
        case .cameraChoreography: return String(format: appLocalized("根据 %@ 安排灵动机位与 3D 聚光运镜"), subject)
        case .outro: return String(format: appLocalized("根据 %@ 总结片尾要点"), subject)
        }
    }
}

struct AutoOrganizeEvidenceInspector: View {
    let trace: AutoOrganizeEvidenceTrace

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: trace.quality.symbol)
                    .foregroundStyle(trace.quality == .strong ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(trace.title).font(.headline)
                    Text(trace.quality.title).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                Text(appLocalized("为什么安排")).font(.caption.weight(.semibold))
                Text(trace.reason).font(.subheadline)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(appLocalized("来源证据")).font(.caption.weight(.semibold))
                    Spacer()
                    Text(trace.confidenceText).font(.caption2).foregroundStyle(.secondary)
                }
                Text(trace.evidenceSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .padding(16)
        .frame(minWidth: 280, idealWidth: 340)
    }
}
