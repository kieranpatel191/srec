import Foundation

/// Stable content modes shared by the planner, preview, recipe and plugin
/// layers. Existing tutorial plans remain the storage format for the current
/// editor. These contracts provide a forward-compatible envelope around them.
enum SRECContentMode: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case tutorial
    case productIntroduction
    case projectIntroduction
    case talkingHead

    var id: Self { self }

    var title: String {
        switch self {
        case .tutorial: return appLocalized("教程")
        case .productIntroduction: return appLocalized("AI 产品介绍")
        case .projectIntroduction: return appLocalized("项目介绍")
        case .talkingHead: return appLocalized("口播录屏")
        }
    }

    var description: String {
        switch self {
        case .tutorial: return appLocalized("围绕操作步骤、章节和讲解节奏组织内容。")
        case .productIntroduction: return appLocalized("围绕问题、演示、能力、收益和行动召唤组织内容。")
        case .projectIntroduction: return appLocalized("围绕背景、方案、架构、成果和下一步组织项目说明。")
        case .talkingHead: return appLocalized("围绕自然口播、字幕、停顿和人物与屏幕关系组织内容。")
        }
    }
}

/// The user's intent for one orchestration pass. It contains preferences and
/// constraints, never generated timestamps or media-specific evidence.
struct SRECContentBrief: Codable, Equatable, Sendable {
    var schemaVersion: Int
    var mode: SRECContentMode
    var prompt: String
    var language: String
    var audience: String?
    var platform: String?
    var brandKitID: String?
    var preserveNaturalPauses: Bool
    var maximumMotionCount: Int?
    /// Stable profile identity and prompt snapshot metadata. These are
    /// optional so projects created before configurable skills remain readable.
    var skillID: String?
    var promptRevision: Int?
    var promptDigest: String?

    init(
        schemaVersion: Int = 1,
        mode: SRECContentMode = .tutorial,
        prompt: String = "",
        language: String = "zh-CN",
        audience: String? = nil,
        platform: String? = nil,
        brandKitID: String? = nil,
        preserveNaturalPauses: Bool = true,
        maximumMotionCount: Int? = nil,
        skillID: String? = nil,
        promptRevision: Int? = nil,
        promptDigest: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.mode = mode
        self.prompt = prompt
        self.language = language
        self.audience = audience
        self.platform = platform
        self.brandKitID = brandKitID
        self.preserveNaturalPauses = preserveNaturalPauses
        self.maximumMotionCount = maximumMotionCount
        self.skillID = skillID
        self.promptRevision = promptRevision
        self.promptDigest = promptDigest
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, mode, prompt, language, audience, platform, brandKitID
        case preserveNaturalPauses, maximumMotionCount, skillID, promptRevision, promptDigest
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        mode = try container.decodeIfPresent(SRECContentMode.self, forKey: .mode) ?? .tutorial
        prompt = try container.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "zh-CN"
        audience = try container.decodeIfPresent(String.self, forKey: .audience)
        platform = try container.decodeIfPresent(String.self, forKey: .platform)
        brandKitID = try container.decodeIfPresent(String.self, forKey: .brandKitID)
        preserveNaturalPauses = try container.decodeIfPresent(Bool.self, forKey: .preserveNaturalPauses) ?? true
        maximumMotionCount = try container.decodeIfPresent(Int.self, forKey: .maximumMotionCount)
        skillID = try container.decodeIfPresent(String.self, forKey: .skillID)
        promptRevision = try container.decodeIfPresent(Int.self, forKey: .promptRevision)
        promptDigest = try container.decodeIfPresent(String.self, forKey: .promptDigest)
    }
}

enum SRECEvidenceKind: String, Codable, CaseIterable, Sendable {
    case narration
    case visualChange
    case ocr
    case pointer
    case audio
    case face
    case scene
    case userNote
}

/// A traceable observation from a recording. Every generated beat or visual
/// proposal should reference one or more evidence IDs.
struct SRECEvidence: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var kind: SRECEvidenceKind
    var start: Double
    var duration: Double
    var text: String?
    var confidence: Double
    var source: String
    var metadata: [String: String]

    init(
        id: String,
        kind: SRECEvidenceKind,
        start: Double,
        duration: Double,
        text: String? = nil,
        confidence: Double = 1,
        source: String = "local",
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.kind = kind
        self.start = start
        self.duration = duration
        self.text = text
        self.confidence = min(max(confidence, 0), 1)
        self.source = source
        self.metadata = metadata
    }

    var isUsable: Bool {
        start.isFinite && duration.isFinite && start >= 0 && duration > 0 && !id.isEmpty
    }
}

enum SRECBeatKind: String, Codable, CaseIterable, Sendable {
    case hook
    case problem
    case context
    case demo
    case step
    case evidence
    case benefit
    case recap
    case callToAction
    case outro
}

/// A semantic story beat. Beats are content decisions and do not prescribe a
/// renderer or a particular visual template.
struct SRECBeat: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var kind: SRECBeatKind
    var start: Double
    var duration: Double
    var title: String
    var summary: String
    var evidenceIDs: [String]
    var confidence: Double
    var selected: Bool

    init(
        id: UUID = UUID(),
        kind: SRECBeatKind,
        start: Double,
        duration: Double,
        title: String,
        summary: String = "",
        evidenceIDs: [String] = [],
        confidence: Double = 0.75,
        selected: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.start = start
        self.duration = duration
        self.title = title
        self.summary = summary
        self.evidenceIDs = evidenceIDs
        self.confidence = min(max(confidence, 0), 1)
        self.selected = selected
    }
}

enum SRECVisualIntent: String, Codable, CaseIterable, Sendable {
    case caption
    case chapterCard
    case stepLabel
    case callout
    case zoom
    case lowerThird
    case audioDuck
    case outro
}

/// A renderer-neutral visual proposal. The existing editor maps these intents
/// to native timeline clips or an optional HyperFrames/OpenMotion adapter.
struct SRECVisualPlanItem: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var intent: SRECVisualIntent
    var start: Double
    var duration: Double
    var title: String
    var evidenceIDs: [String]
    var confidence: Double
    var selected: Bool
    var locked: Bool
    var parameters: [String: String]

    init(
        id: UUID = UUID(),
        intent: SRECVisualIntent,
        start: Double,
        duration: Double,
        title: String = "",
        evidenceIDs: [String] = [],
        confidence: Double = 0.75,
        selected: Bool = true,
        locked: Bool = false,
        parameters: [String: String] = [:]
    ) {
        self.id = id
        self.intent = intent
        self.start = start
        self.duration = duration
        self.title = title
        self.evidenceIDs = evidenceIDs
        self.confidence = min(max(confidence, 0), 1)
        self.selected = selected
        self.locked = locked
        self.parameters = parameters
    }
}

enum SRECPluginCapability: String, Codable, CaseIterable, Sendable {
    case analyze
    case render
    case inspect
    case cancel
}

/// Describes an optional backend without making its installation state part of
/// a project or a user's content brief.
struct SRECPluginDescriptor: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var version: String
    var capabilities: Set<SRECPluginCapability>
    var license: String?
    var enabled: Bool

    init(
        id: String,
        name: String,
        version: String,
        capabilities: Set<SRECPluginCapability>,
        license: String? = nil,
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.capabilities = capabilities
        self.license = license
        self.enabled = enabled
    }
}

struct SRECOutputVariant: Codable, Equatable, Sendable {
    var id: String
    var width: Int
    var height: Int
    var fileExtension: String
    var preset: String

    init(id: String, width: Int, height: Int, fileExtension: String = "mp4", preset: String = "h264-aac") {
        self.id = id
        self.width = width
        self.height = height
        self.fileExtension = fileExtension
        self.preset = preset
    }
}

struct SRECRenderPlan: Codable, Equatable, Sendable {
    var engine: String
    var pluginID: String?
    var outputs: [SRECOutputVariant]
    var requiredCapabilities: Set<SRECPluginCapability>

    init(
        engine: String = "native",
        pluginID: String? = nil,
        outputs: [SRECOutputVariant] = [],
        requiredCapabilities: Set<SRECPluginCapability> = []
    ) {
        self.engine = engine
        self.pluginID = pluginID
        self.outputs = outputs
        self.requiredCapabilities = requiredCapabilities
    }
}

/// Serializable proposal envelope used by previews and draft stores. It is
/// intentionally separate from RecorderProject so old projects can open even
/// when a proposal was created by a newer planner.
struct SRECContentOrchestrationPlan: Codable, Equatable, Sendable {
    var schemaVersion: Int
    var brief: SRECContentBrief
    var evidence: [SRECEvidence]
    var beats: [SRECBeat]
    var visuals: [SRECVisualPlanItem]
    var render: SRECRenderPlan
    var source: String

    init(
        schemaVersion: Int = 1,
        brief: SRECContentBrief,
        evidence: [SRECEvidence] = [],
        beats: [SRECBeat] = [],
        visuals: [SRECVisualPlanItem] = [],
        render: SRECRenderPlan = .init(),
        source: String = "local"
    ) {
        self.schemaVersion = schemaVersion
        self.brief = brief
        self.evidence = evidence
        self.beats = beats
        self.visuals = visuals
        self.render = render
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, brief, evidence, beats, visuals, render, source
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        brief = try container.decodeIfPresent(SRECContentBrief.self, forKey: .brief) ?? .init()
        evidence = try container.decodeIfPresent([SRECEvidence].self, forKey: .evidence) ?? []
        beats = try container.decodeIfPresent([SRECBeat].self, forKey: .beats) ?? []
        visuals = try container.decodeIfPresent([SRECVisualPlanItem].self, forKey: .visuals) ?? []
        render = try container.decodeIfPresent(SRECRenderPlan.self, forKey: .render) ?? .init()
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? "local"
    }

    var usableEvidence: [SRECEvidence] {
        evidence.filter(\.isUsable)
    }
}
