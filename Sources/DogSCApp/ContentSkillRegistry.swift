import Foundation

/// A capability that can be planned by a content skill. The registry is
/// intentionally renderer-neutral. It describes editorial intent and the
/// safe native fallback, while the existing plan application layer remains
/// the only place that mutates a project timeline.
enum SRECContentSkillCapability: String, Codable, CaseIterable, Sendable {
    case chapters
    case steps
    case captions
    case pauseReview
    case automaticMotion
    case hook
    case problemFraming
    case productDemo
    case benefits
    case architecture
    case callToAction
    case lowerThird
    case outro
}

struct SRECNativeSkillFallback: Codable, Equatable, Sendable {
    var enabled: Bool
    var label: String
    var preservedCapabilities: Set<SRECContentSkillCapability>

    init(
        enabled: Bool = true,
        label: String,
        preservedCapabilities: Set<SRECContentSkillCapability>
    ) {
        self.enabled = enabled
        self.label = label
        self.preservedCapabilities = preservedCapabilities
    }
}

/// A stable description of one editorial skill. This is persisted by ID in
/// future project metadata, so changing copy or UI labels does not invalidate
/// an existing plan. Keep new fields optional or add decoding defaults.
struct SRECContentSkillDescriptor: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var mode: SRECContentMode
    var version: Int
    var title: String
    var summary: String
    var symbolName: String
    var beatOrder: [SRECBeatKind]
    var capabilities: Set<SRECContentSkillCapability>
    var preferredVisualIntents: Set<SRECVisualIntent>
    var defaultStyle: AutoOrganizeStyle
    var maximumMotionCount: Int
    var nativeFallback: SRECNativeSkillFallback
    var optionalPluginIDs: [String]

    func supports(_ capability: SRECContentSkillCapability) -> Bool {
        capabilities.contains(capability)
    }

    func supports(_ section: AutoOrganizeSection) -> Bool {
        switch section {
        case .hook: return supports(SRECContentSkillCapability.hook)
        case .problem: return supports(SRECContentSkillCapability.problemFraming)
        case .demo: return supports(SRECContentSkillCapability.productDemo)
        case .benefits: return supports(SRECContentSkillCapability.benefits)
        case .architecture: return supports(SRECContentSkillCapability.architecture)
        case .callToAction: return supports(SRECContentSkillCapability.callToAction)
        case .lowerThird: return supports(SRECContentSkillCapability.lowerThird)
        case .chapters: return supports(SRECContentSkillCapability.chapters)
        case .steps: return supports(SRECContentSkillCapability.steps)
        case .captions: return supports(SRECContentSkillCapability.captions)
        case .pauses, .retakes: return supports(SRECContentSkillCapability.pauseReview)
        case .motion, .cameraChoreography: return supports(SRECContentSkillCapability.automaticMotion)
        case .outro: return supports(SRECContentSkillCapability.outro)
        }
    }
}

/// The single source of truth for the four built-in content skills. The UI,
/// prompt editor, planner and optional plugin bridge can all ask this registry
/// what a mode is designed to do without duplicating mode-specific switches.
enum SRECContentSkillRegistry {
    static let schemaVersion = 1

    static let all: [SRECContentSkillDescriptor] = [
        .init(
            id: "srec.tutorial.v1",
            mode: .tutorial,
            version: 1,
            title: appLocalized("教程编排"),
            summary: appLocalized("把真实操作组织成章节、步骤、字幕和收束。"),
            symbolName: "book.pages",
            beatOrder: [.hook, .context, .step, .recap, .outro],
            capabilities: [
                SRECContentSkillCapability.chapters, SRECContentSkillCapability.steps, SRECContentSkillCapability.captions, SRECContentSkillCapability.pauseReview,
                SRECContentSkillCapability.automaticMotion, SRECContentSkillCapability.outro
            ],
            preferredVisualIntents: [.chapterCard, .stepLabel, .caption, .zoom, .outro],
            defaultStyle: .sopcWalkthrough,
            maximumMotionCount: 4,
            nativeFallback: .init(
                label: appLocalized("使用 SREC 原生教程包装"),
                preservedCapabilities: [
                    SRECContentSkillCapability.chapters, SRECContentSkillCapability.steps, SRECContentSkillCapability.captions, SRECContentSkillCapability.pauseReview,
                    SRECContentSkillCapability.automaticMotion, SRECContentSkillCapability.outro
                ]
            ),
            optionalPluginIDs: ["hyperframes", "openmotion"]
        ),
        .init(
            id: "srec.product-introduction.v1",
            mode: .productIntroduction,
            version: 1,
            title: appLocalized("AI 产品介绍"),
            summary: appLocalized("围绕问题、产品证据、收益和下一步组织演示。"),
            symbolName: "sparkles.rectangle.stack",
            beatOrder: [.hook, .problem, .demo, .benefit, .callToAction, .outro],
            capabilities: [
                SRECContentSkillCapability.hook, SRECContentSkillCapability.problemFraming, SRECContentSkillCapability.productDemo, SRECContentSkillCapability.benefits,
                SRECContentSkillCapability.callToAction, SRECContentSkillCapability.captions, SRECContentSkillCapability.pauseReview,
                SRECContentSkillCapability.automaticMotion, SRECContentSkillCapability.outro
            ],
            preferredVisualIntents: [.chapterCard, .callout, .caption, .zoom, .outro],
            defaultStyle: .sopcWalkthrough,
            maximumMotionCount: 4,
            nativeFallback: .init(
                label: appLocalized("使用 SREC 原生产品演示包装"),
                preservedCapabilities: [
                    SRECContentSkillCapability.hook, SRECContentSkillCapability.problemFraming, SRECContentSkillCapability.productDemo, SRECContentSkillCapability.benefits,
                    SRECContentSkillCapability.callToAction, SRECContentSkillCapability.captions, SRECContentSkillCapability.pauseReview,
                    SRECContentSkillCapability.automaticMotion, SRECContentSkillCapability.outro
                ]
            ),
            optionalPluginIDs: ["hyperframes", "remotion"]
        ),
        .init(
            id: "srec.project-introduction.v1",
            mode: .projectIntroduction,
            version: 1,
            title: appLocalized("项目介绍"),
            summary: appLocalized("讲清背景、方案、架构关系、成果和下一步。"),
            symbolName: "square.stack.3d.up",
            beatOrder: [.hook, .context, .problem, .demo, .benefit, .callToAction, .outro],
            capabilities: [
                SRECContentSkillCapability.hook, SRECContentSkillCapability.problemFraming, SRECContentSkillCapability.architecture, SRECContentSkillCapability.productDemo,
                SRECContentSkillCapability.benefits, SRECContentSkillCapability.callToAction, SRECContentSkillCapability.captions, SRECContentSkillCapability.pauseReview,
                SRECContentSkillCapability.automaticMotion, SRECContentSkillCapability.outro
            ],
            preferredVisualIntents: [.chapterCard, .callout, .caption, .zoom, .outro],
            defaultStyle: .sopcWalkthrough,
            maximumMotionCount: 4,
            nativeFallback: .init(
                label: appLocalized("使用 SREC 原生项目叙事包装"),
                preservedCapabilities: [
                    SRECContentSkillCapability.hook, SRECContentSkillCapability.problemFraming, SRECContentSkillCapability.architecture, SRECContentSkillCapability.productDemo,
                    SRECContentSkillCapability.benefits, SRECContentSkillCapability.callToAction, SRECContentSkillCapability.captions, SRECContentSkillCapability.pauseReview,
                    SRECContentSkillCapability.automaticMotion, SRECContentSkillCapability.outro
                ]
            ),
            optionalPluginIDs: ["hyperframes", "remotion", "openmotion"]
        ),
        .init(
            id: "srec.talking-head.v1",
            mode: .talkingHead,
            version: 1,
            title: appLocalized("口播录屏"),
            summary: appLocalized("保留自然表达，用字幕、讲者信息和少量画面证据辅助理解。"),
            symbolName: "person.wave.2",
            beatOrder: [.hook, .context, .evidence, .recap, .callToAction, .outro],
            capabilities: [
                SRECContentSkillCapability.hook, SRECContentSkillCapability.productDemo, SRECContentSkillCapability.lowerThird, SRECContentSkillCapability.captions,
                SRECContentSkillCapability.pauseReview, SRECContentSkillCapability.automaticMotion, SRECContentSkillCapability.callToAction, SRECContentSkillCapability.outro
            ],
            preferredVisualIntents: [.caption, .lowerThird, .callout, .zoom, .outro],
            defaultStyle: .sopcWalkthrough,
            maximumMotionCount: 3,
            nativeFallback: .init(
                label: appLocalized("使用 SREC 原生口播包装"),
                preservedCapabilities: [
                    SRECContentSkillCapability.hook, SRECContentSkillCapability.productDemo, SRECContentSkillCapability.lowerThird, SRECContentSkillCapability.captions,
                    SRECContentSkillCapability.pauseReview, SRECContentSkillCapability.automaticMotion, SRECContentSkillCapability.callToAction, SRECContentSkillCapability.outro
                ]
            ),
            optionalPluginIDs: ["hyperframes", "remotion"]
        )
    ]

    static func skill(for mode: SRECContentMode) -> SRECContentSkillDescriptor {
        all.first(where: { $0.mode == mode }) ?? all[0]
    }

    static func skill(id: String) -> SRECContentSkillDescriptor? {
        all.first(where: { $0.id == id })
    }

    static func supports(_ capability: SRECContentSkillCapability, mode: SRECContentMode) -> Bool {
        skill(for: mode).supports(capability)
    }

    static func defaultStyle(for mode: SRECContentMode) -> AutoOrganizeStyle {
        skill(for: mode).defaultStyle
    }

    static func maximumMotionCount(for mode: SRECContentMode) -> Int {
        skill(for: mode).maximumMotionCount
    }

    /// Returns the first-party capabilities that can be offered when an
    /// optional renderer is unavailable. This keeps the feature switch light
    /// while preserving an actually useful editing result.
    static func nativeFallback(for mode: SRECContentMode) -> SRECNativeSkillFallback {
        skill(for: mode).nativeFallback
    }
}
