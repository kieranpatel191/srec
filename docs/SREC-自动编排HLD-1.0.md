# SREC 自动编排 HLD 1.0

## 文档信息

| 项目 | 内容 |
| --- | --- |
| 产品 | SREC 屏幕录像与本机视频编辑器 |
| 文档版本 | 1.0 |
| 文档状态 | 工程设计基线 |
| 编写日期 | 2026-11-23 |
| 对应 PRD | `docs/SREC-自动编排PRD-1.0.md` |
| 依据 | 当前 SREC 代码、`docs/SREC-开源能力桥接研究-0.8.md` |
| 代码变更 | 本轮只新增文档，不修改业务代码 |

## 1. 设计结论

SREC 自动编排采用“本机工程真源、外部能力适配、用户确认提交”的三层边界。原始媒体、项目时间线、成片时间映射、预览、撤销、保存和导出留在 SREC。分析插件只产生证据和候选。渲染插件只处理已经确认的 `RenderPlan`，并以不可变的资源版本返回结果。

当前自动整理实现已经具备规则规划、本机语义 AI、字幕归一化、停顿候选、指针运镜、冲突解析、草稿恢复、token 并发保护、单次应用和失败恢复。当前开源能力桥接协议仍以研究文档为主，HyperFrames、OpenMotion 和 Remotion 没有形成完整业务闭环。本 HLD 定义 1.0 的可实现接口和渐进接入边界。

## 2. 架构原则

1. 原始录制是不可变证据。任何剪辑都通过主轨 `sourceSequence` 和成片时间映射表达。
2. 建议与修改分离。分析结果进入草稿，用户确认后才经过 `EditorStore` 修改工程。
3. 时间线只有一个真源。外部编辑器返回片段版本，不能直接写入 SREC 的 `project.json`。
4. 事务必须可撤销。自动编排应用和 Agent Bridge 一轮编辑都使用单个撤销批次。
5. 代次防迟到。编辑会话、媒体准备、时间线 revision、方案 basis 和插件输入哈希共同拒绝过期结果。
6. 扩展可选。缺少 AI、模型、插件、账号或网络时，录制、打开已有工程、预览既有资源和导出仍然可用。
7. 结果可追溯。每份证据、候选、渲染和交付都记录来源、版本、哈希和健康检查。
8. 恢复不破坏原件。中断录制、插件失败和导出失败都保留原始文件与旧版本。

## 3. 逻辑架构

```mermaid
flowchart TB
    UI[SwiftUI 完成页与编辑器] --> ORCH[自动编排协调器]
    UI --> EDIT[EditorStore 原生时间线]
    UI --> EXPORT[导出与交付]
    ORCH --> SNAP[输入快照与 basis]
    SNAP --> EVID[证据适配器]
    EVID --> SEM[语义策略与 AI 后端]
    SEM --> PLAN[BeatPlan / VisualPlan / RenderPlan]
    PLAN --> REVIEW[草稿与逐项审阅]
    REVIEW --> TX[应用事务]
    TX --> EDIT
    PLAN --> PLUG[插件适配器]
    PLUG -->|版本化结果| TX
    EDIT --> HEALTH[组合健康检查]
    HEALTH --> EXPORT
    BRIDGE[AgentBridgeServer] --> EDIT
    BRIDGE --> HEALTH
    REC[录制与恢复] --> PROJECT[工程包]
    EDIT --> PROJECT
    EXPORT --> LEDGER[交付记录]
```

### 3.1 分层职责

| 层 | 现有组件或文件 | 职责 | 写入边界 |
| --- | --- | --- | --- |
| 录制层 | `NativeScreenRecording.swift`、`ScreenCaptureOutput.swift`、`SystemAudioTapSession.swift` | 产生画面、系统声、麦克风、指针和恢复清单 | 只写录制工作包和媒体文件 |
| 恢复层 | `RecordingRecovery.swift`、`RecordingFragmentRecovery.swift` | 校验分片、拼接可解码前缀、保留原片 | 写恢复副本和项目引用 |
| 工程层 | `ProjectStore.swift`、`ProjectDocument.swift`、`ProjectSessionPersistenceController.swift` | 工程读写、迁移、串行保存、epoch 和 revision | 写项目快照和包内清单 |
| 媒体准备层 | `EditorMediaSession.swift`、`TimelineMap.swift`、`TimelineMediaPlan.swift` | 构建可预览、可导出的成片时间线 | 生成内存快照和缓存 |
| 证据层 | `TutorialRecipeNarration.swift`、`SpeechEditAnalysis.swift`、`NarrationPauseReview.swift` | 旁白、字幕、停顿、音频和指针证据 | 写索引和候选，不写正式时间线 |
| 规划层 | `TutorialRecipePlanner.swift`、`AutoOrganizeSemanticAI.swift`、`EditorialConflictResolver.swift` | 模式策略、候选排序、重叠和占用解析 | 写 `AutoOrganizePlan` 草稿 |
| 审阅层 | `AutoOrganizeWorkspace.swift`、`AutoOrganizeDraftStore.swift`、`TutorialRecipeWorkspace.swift` | 分组预览、修改、恢复、丢弃和 token 校验 | 写草稿文件 |
| 应用层 | `TutorialRecipeApplication.swift`、`EditorStore.swift` | 临时 staging、验证、原子替换和撤销批次 | 只经统一命令写工程 |
| 扩展层 | `SOPCComparisonRuntime`、HyperFrames、OpenMotion、Remotion 适配器 | 分析或渲染已确认片段 | 只写临时目录和资源 revision |
| 桥接层 | `AgentBridgeServer.swift`、`AgentIntegrations.swift` | 本地 AI 工具读取、预览和编辑 | 桥接调用仍经 `EditorStore` |
| 导出层 | `EditorExportRequest.swift`、`VideoExporter.swift`、`ExportFileTransaction.swift`、`ProjectDeliveryLedger` | 快照、编码、健康检查、原子发布和记录 | 写临时导出和交付账本 |

## 4. 四种内容模式的架构映射

四种模式共用证据层、时间映射、审阅、应用和导出。差异只放在 `ModeStrategy`，避免为每种模式复制事务和保存逻辑。

| 模式 | `ModeStrategy` 输出 | 证据优先级 | 视觉资源 |
| --- | --- | --- | --- |
| `tutorial` | `chapter`、`step`、`caption`、`pause`、`motion`、`outro` | 讲解句界、指针、画面文字、占用区间 | 原生章节和步骤、HyperFrames |
| `aiProductIntro` | `problem`、`promise`、`feature`、`proof`、`result`、`cta` | 问题和承诺 cue、功能画面、结果证据 | 标题卡、指标卡、对比卡、HyperFrames |
| `voiceoverRecording` | `talkingPoint`、`repeat`、`pause`、`ducking`、`nameplate`、`summary` | 麦克风、系统声、字幕、波形和指针 | 名牌、字幕、局部运镜、原生声音轨 |
| `projectIntro` | `background`、`problem`、`solution`、`architecture`、`demo`、`result`、`nextStep` | 讲解、架构或流程画面、演示路径、成果文件或数据 | 阶段卡、流程卡、架构图、成果卡、行动片尾 |

项目介绍的七个阶段是 `BeatPlan` 的必需分类。缺少证据的阶段仍生成 `missingEvidence` 状态，供用户补充或跳过。不能让语义模型单独发明指标、架构关系或交付事实。

## 5. 端到端数据流

### 5.1 生成方案

```mermaid
sequenceDiagram
    participant U as 用户
    participant W as AutoOrganizeWorkspace
    participant M as EditorMediaSession
    participant N as Narration
    participant S as ModeStrategy
    participant A as AI 后端
    participant D as DraftStore

    U->>W: 选择模式、样式与整体要求
    W->>M: 检查 prepared 和当前媒体代次
    M-->>W: duration、sourceSequence、pointerEvents
    W->>N: 读取旁白、字幕和音频证据
    N-->>W: cues、analysisId、language、basis 输入
    W->>S: 规则保底规划
    S-->>W: 初始 BeatPlan
    W->>A: 发送最小只读快照
    A-->>W: JSON 语义建议或失败
    W->>S: 校验引用、时间、占用和模式阶段
    S-->>W: 候选、字幕、停顿、运镜
    W->>D: 原子保存 plan、token 与 basis
    D-->>U: 分组预览和语义来源
```

### 5.2 一次应用

```mermaid
sequenceDiagram
    participant U as 用户
    participant W as 审阅工作区
    participant T as EditorStore
    participant R as RenderAdapter
    participant C as ConflictResolver
    participant P as ProjectStore

    U->>W: 勾选候选并点击一键应用
    W->>T: 开始 undo batch，记录原时间线
    W->>C: 检查 revision、basis、重叠和输出范围
    C-->>W: 可提交的应用计划
    W->>R: 仅对确认片段 prepare/render
    R-->>W: RenderResult、资源清单与哈希
    W->>T: replaceTimeline 或 TutorialRecipeApplication
    T->>P: 保存工程
    P-->>W: 保存成功
    W->>W: 删除已提交草稿并结束 undo batch
    W-->>U: 已应用，可继续编辑或导出
```

### 5.3 导出

导出层从 `EditorExportRequest` 获取工程、媒体计划、资产版本、输出范围和目标路径。导出线程只接收 Sendable 值快照，不把 `AVAsset` 或预览组合跨线程传递。视频写入临时路径，完成后检查时长、视频轨、音频轨、文件大小和可解码性，再通过 `ExportFileTransaction` 发布并更新交付账本。

## 6. 数据模型与持久化

### 6.1 逻辑模型

```text
ContentMode
  = tutorial | aiProductIntro | voiceoverRecording | projectIntro

OrchestrationRequest {
  requestID: UUID
  projectRevision: String
  mediaGeneration: UInt64
  mode: ContentMode
  style: String?
  prompt: String
  language: String
  basis: SHA256
  pluginRevisions: [PluginRevision]
}

Evidence {
  id: String
  kind: speechCue | word | pause | pointer | scene | audio | visualText | delivery
  start: Double
  end: Double
  confidence: Double
  source: String
  modelVersion: String
  artifactHash: String?
  metadata: JSON
}

Proposal {
  id: UUID
  kind: chapter | step | caption | pause | motion | background | problem | solution |
        architecture | demo | result | nextStep | feature | proof | cta
  start: Double
  duration: Double
  title: String
  detail: String
  reason: String
  confidence: Double
  cueID: String?
  evidenceIDs: [String]
  previewAsset: String?
  reversible: Bool
  selected: Bool
  evidenceInvalid: Bool
}

RenderPlan {
  renderID: UUID
  projectRevision: String
  segmentID: UUID?
  mode: ContentMode
  templateID: String
  inputAssets: [AssetRef]
  outputRange: TimeRange
  variables: JSON
  sourceHash: String
  licenseRefs: [LicenseRef]
}

RenderResult {
  renderID: UUID
  status: ready | failed | cancelled
  outputFile: Path
  sourceFile: Path?
  assetManifest: [AssetRef]
  pluginRevision: PluginRevision
  licenseRefs: [LicenseRef]
  outputHash: SHA256
  health: HealthReport
}
```

### 6.2 现有模型的映射

| HLD 对象 | 现有类型或文件 | 兼容策略 |
| --- | --- | --- |
| 请求快照 | `EditorMediaRequest`、`EditorPreparedMedia` | 使用 `editorSessionID`、媒体 `generation` 和 `sourceSequence` |
| 旁白证据 | `SOPCCardNarration`、`ProductionNarrationIndex` | 按语言和 `basis` 命中缓存 |
| 规则候选 | `TutorialRecipeItem` | 保留 `kind`、`start`、`title`、`detail`、`evidenceIDs` |
| 语义候选 | `AutoOrganizeSemanticAI.Suggestion`、`MotionSuggestion` | JSON 解码后重新锚定并校验 |
| 方案项 | `AutoOrganizePlanItem` | 用 `section`、`selected`、`confidence`、`evidenceInvalid` 承载审阅状态 |
| 方案 | `AutoOrganizePlan` | 1.0 增加 `mode` 和任务元数据，旧档默认教程 |
| 时间线 | `RecorderProject.timeline`、`ProjectTimeline` | 主轨输出位置由片段累计时长推导 |
| 运镜 | `ZoomAnimationClip` | 由冲突解析器过滤并按源或语义证据生成 |
| 草稿 | `AutoOrganizeDraftStore.Record` | 包内 `auto-organize-draft.json`，原子写入与 token 校验 |
| 配方草稿 | `TutorialProductionDraft` | 包内 `tutorial-draft.json`，保存 `committing` 判断崩溃窗口 |
| 交付记录 | `ProjectDeliveryLedger` | 最近交付保留有限条数，文件本身独立于工程时间线 |

### 6.3 工程包布局

```text
Project.srec/
├── project.json
├── project.previous.json
├── auto-organize-draft.json           # 未应用自动编排草稿
├── tutorial-draft.json                # 教程配方审阅草稿
├── narration-index.json               # 旁白索引与 basis
├── recovery-manifest.json             # 录制恢复清单
├── media/
│   ├── device-0001.mov
│   ├── microphone.m4a
│   ├── camera-0001.mov
│   └── generated/                     # 只放清单可追踪的生成资源
├── events/
│   └── pointer.jsonl
└── delivery/                          # 可选的项目内交付引用
```

生成资源的文件名必须包含 asset revision 或随机标识。工程包内路径必须经过规范化和符号链接检查。外部插件不能通过相对路径逃逸到工程包外写入。

## 7. 统一插件协议

### 7.1 生命周期

```text
prepare(input, workspace, options)
  -> PreparedHandle
analyze(input, preparedHandle)
  -> EvidenceSet | ProposalSet
render(renderPlan, preparedHandle)
  -> RenderResult
inspect(result)
  -> HealthReport
cancel(jobID)
cleanup(workspace, policy)
```

`prepare` 创建隔离工作目录和输入快照。`analyze` 只读输入。`render` 只能接收已确认计划。`inspect` 检查输出和资源。`cancel` 必须幂等。`cleanup` 按清单删除插件临时文件，不删除仍被项目或交付记录引用的资源。

### 7.2 插件清单

```json
{
  "pluginID": "hyperframes",
  "displayName": "HyperFrames",
  "version": "0.9.7",
  "revision": "git-commit-or-release",
  "capabilities": ["render"],
  "entrypoint": "/path/to/adapter",
  "license": {
    "name": "Apache-2.0",
    "url": "https://example/license",
    "textHash": "sha256"
  },
  "runtime": {
    "requiresNetwork": false,
    "requiresModel": false,
    "timeoutSeconds": 900
  },
  "assetPolicy": "project-relative-or-temporary-only"
}
```

### 7.3 结果约束

- 分析结果必须包含稳定 ID、起止时间、置信度、来源和模型版本。
- 方案必须引用现有 cue 或 evidence。引用不存在时降置信并标记失效。
- 渲染结果必须包含源文件、输出文件、素材清单、插件版本、许可证清单和 SHA-256。
- 结果路径只能指向临时工作目录、工程包内生成目录或用户明确选择的导出位置。
- 重试使用 `requestID` 和输入哈希去重。相同输入的成功结果可以复用，失败结果不能伪装成成功。
- 插件超时、退出码异常、结果缺失或健康检查失败都回到 `draftReady` 或保留上一资源版本。

### 7.4 外部深度编辑

OpenMotion 第一版接收一个片段的代理视频、文案、品牌变量和时间基准。回传源文件、渲染片段和 `assetRevision`。SREC 以片段 ID 和资源版本建立映射，允许比较、接受、撤销和恢复旧版本。OpenMotion 不写 `project.json`，也不承担整条时间线的剪辑。

Remotion 适配器只暴露模板名称、缩略图、参数 schema、依赖状态和许可状态。模板缺依赖或许可证未通过时，UI 提供原生包装回退。

## 8. AI 与 Agent Bridge

### 8.1 自动整理语义 AI

`AutoOrganizeSemanticAI` 按 Ollama、Codex CLI、本机规则顺序选择后端。Ollama 请求只到 `127.0.0.1:11434`。Codex 使用临时目录、`--sandbox read-only`、`--ephemeral` 和 90 秒超时。响应只允许章节、步骤、片尾和运镜 JSON，不允许 markdown、命令或文件写入指令。

解析后执行以下校验顺序。

1. JSON 结构和字段类型。
2. 时间有限值、非负值和成片边界。
3. `cueID` 与 `evidenceIDs` 是否存在。
4. 置信度是否归一到 0 到 1。
5. 数量、时长、scale、focus 和最小运镜时长限制。
6. 已有包装和同批候选的重叠。
7. 按最近 cue 重新锚定并生成 `AutoOrganizePlanItem`。

### 8.2 Agent Bridge HTTP

编辑器打开期间，`AgentBridgeServer` 绑定 `127.0.0.1` 的随机端口，写入 0600 的 `agent-bridge.json`。请求必须使用 `Authorization: Bearer <token>`，路径为 `POST /rpc`，请求体为 `{"method":"...","params":{...}}`。未授权返回 401，业务错误使用 200 响应中的 `error` 字段，以便现有 MCP 客户端读取。

现有方法覆盖项目摘要、媒体列表与导入、字幕读写、音频转写和分析、时间线读写与剪切、指针事件、运镜、贴图、HTML 动效、声音、画布快照、设置和帮助。`timeline.update`、`timeline.cut` 等支持 revision 检查，防止 AI 基于旧时间线写入。

每轮 Agent 对话开始时保存 `turnSnapshots`，编辑通过 `EditorStore` 的命令和 undo batch 执行。用户停止时取消当前任务。轮次结束后显示步骤、进度和可撤销结果。

## 9. 状态机

### 9.1 自动编排状态

```mermaid
stateDiagram-v2
    [*] --> recorded
    recorded --> preparing: 打开自动编排
    preparing --> analyzing: media prepared
    preparing --> recorded: 媒体未就绪或取消
    analyzing --> draftReady: 规则或 AI 规划完成
    analyzing --> recorded: 取消、无旁白且无可用候选
    draftReady --> previewing: 读取草稿
    previewing --> previewing: 修改标题、勾选、清空分组
    previewing --> analyzing: 重新生成
    previewing --> applying: 点击一键应用
    previewing --> discarded: 显式丢弃
    applying --> applied: 全部事务提交
    applying --> draftReady: 校验或渲染失败
    applied --> exported: 导出成功
    applied --> previewing: 撤销并重新审阅
```

### 9.2 插件任务状态

```mermaid
stateDiagram-v2
    [*] --> queued
    queued --> preparing
    preparing --> ready
    preparing --> failed
    ready --> analyzing
    ready --> rendering
    analyzing --> completed
    rendering --> completed
    analyzing --> cancelled
    rendering --> cancelled
    analyzing --> failed
    rendering --> failed
    completed --> inspecting
    inspecting --> accepted
    inspecting --> failed
    failed --> queued: 输入相同且允许重试
    cancelled --> cleaned
    accepted --> cleaned
```

### 9.3 录制和恢复状态

录制主状态由 `AppPhase` 和录制运行生命周期共同表达。准备阶段依次经过权限检查、创建工程、启动摄像头、启动麦克风、启动主采集、对齐时间线、收束轨道、验证录制和保存工程。运行生命周期是 `starting`、`capturing`、`terminal` 和 `stopping`。`runID` 与 `streamGeneration` 用来丢弃迟到回调。

恢复清单表达 `recording`、`paused` 和 `failed`。恢复操作使用目录锁，只移动私有工作包，保留原始断片和损坏尾段。可恢复媒体通过前缀检测、分片拼接和可解码检查后建立新的项目引用。

### 9.4 保存与导出状态

项目持久化状态为 `clean`、`saving` 和 `failed`，由 session epoch 与 revision 串行提交。导出状态为 `preparing`、`processing`、`finishing` 和 `cancelling`。只有通过输出范围、媒体流、大小、时长和可解码检查的临时文件才能进入发布阶段。

## 10. 事务、一致性与并发

### 10.1 草稿写入

`AutoOrganizeDraftStore.save` 使用 `NSFileCoordinator` 和原子写入。记录包含 `version`、`token`、`createdAt` 和 `plan`。写入前读取当前 token，token 不匹配时拒绝旧窗口的写入。读取时检查常规文件、非符号链接、版本、时长有限值和候选 ID 唯一性。

`TutorialRecipeWorkspace` 具有相同并发保护，并额外保存 `committing` ID。若应用已经写入时间线但草稿删除尚未完成，重开时可根据 ID 判断提交状态，避免重复应用。

### 10.2 应用事务

自动编排应用按以下顺序执行。

1. 捕获 `originalTimeline`、当前 project revision 和媒体 generation。
2. 开启 `EditorStore` undo batch。
3. 校验候选时长、重叠、资源和 basis。
4. 生成外部包装片段到临时目录。
5. 校验 `RenderResult` 和资源清单。
6. 通过 `replaceTimeline` 或 `TutorialRecipeApplication` 一次提交。
7. 保存工程并发布生成资源引用。
8. 删除已提交草稿，结束 undo batch。

任一步失败都恢复 `originalTimeline`，删除无引用的临时资源，保留草稿供用户修复。已发布的资源只在清单确认无人引用时进入回收。

### 10.3 时间映射

`ProjectTimeline` 不持久化重复的 output start。主轨片段按顺序累计 duration 推导成片时间。源时间由 `sourceStart`、`sourceDuration` 和 `playbackRate` 表达。所有旁白、字幕、指针和包装候选必须在当前成片时钟上计算。剪切、变速和插入会让旧索引 basis 失效。

### 10.4 迟到结果

媒体准备结果带 `generation`，编辑会话带 `editorSessionID`，桥接时间线调用可以带 `revision`，方案带 `basis`，导出请求带 `mediaGeneration` 和 `sourceSequence`。任一身份不匹配都丢弃迟到结果并给出重试提示。

## 11. 失败恢复设计

| 故障类别 | 检测位置 | 恢复动作 | 数据保留 |
| --- | --- | --- | --- |
| AI 不可用 | 语义后端 | 切换规则规划 | 原工程、证据和草稿 |
| AI 输出无效 | JSON 解码与规划校验 | 丢弃响应，使用保底或重试 | 输入快照和旧草稿 |
| 旁白识别错误 | 预览人工检查 | 修改字幕、导入 SRT、重新生成 | 原始音频和原 cue |
| 静音误判 | 停顿审阅 | 取消单项或清空分组 | 原始节奏和音轨 |
| 包装重叠 | `EditorialConflictResolver` | 移除或重排候选 | 已有包装 |
| 插件无响应 | job watchdog | cancel、保留旧版本、清理临时目录 | 旧渲染、草稿和源文件 |
| 资产路径失效 | `inspect`、导出预检 | 指向具体路径，禁止高风险提交 | 项目和源媒体 |
| 工程被其他窗口修改 | token、revision、epoch | 拒绝旧写入，要求重载 | 磁盘上的新版本 |
| 应用中途异常 | undo batch、原时间线快照 | 恢复 `originalTimeline` | 草稿和原素材 |
| 录制进程中断 | recovery manifest、分片解析 | 拼接完整前缀，保留损坏尾段 | 原始录制和恢复副本 |
| 导出失败 | ExportStage、健康检查 | 删除临时输出，保留上一份成片 | 交付账本和旧输出 |

异常信息必须包含错误类别、相关文件或时间范围、可执行恢复动作和是否已保留原件。日志不应包含 Bearer token、供应商密钥或完整原始媒体内容。

## 12. 权限、安全与许可证

### 12.1 权限边界

录屏、麦克风、系统声音和辅助功能权限由对应原生功能请求。插件运行器默认没有写入正式工程的权限。插件输入使用最小代理视频、字幕、品牌变量和必要素材，工作目录在任务结束后清理。

### 12.2 Agent Bridge 安全

桥只绑定回环地址，不提供公网监听。随机 token 每次应用进程生命周期生成，`agent-bridge.json` 为 0600。桥在编辑器关闭时停止监听并删除信息文件。外部工具只能使用清单中公开的 RPC 方法，所有变更经过项目验证和撤销批次。

### 12.3 路径与符号链接

输入路径必须是本地文件。工程内资源使用相对路径，解析时检查标准化路径是否仍位于项目包或受控临时目录。插件不能写入任意父目录。输出位置不能覆盖输入素材或工程源文件。

### 12.4 许可证记录

每个插件锁定 Git 提交或发行版，记录许可证 URL、许可证文本哈希、依赖清单和资产来源。模型权重、字体、素材、FFmpeg、PyAV 和 CTranslate2 单独核对。Remotion 使用许可门禁，未通过时只显示未启用并提供原生回退。

## 13. 导出与交付

导出请求由 `EditorExportRequestBuilder` 从当前编辑会话构造，冻结 project、media plan、asset references、output range、codec 和 loudness 策略。`EditorExportRequest` 不携带可变 AVFoundation 对象，避免导出线程读取过期会话。

导出分为准备、处理、收尾和取消。准备阶段锁定素材版本和输出范围。处理阶段写临时文件并报告进度。收尾阶段检查视频轨、音频轨、范围、时长、文件大小、解码能力和音画差。通过后使用原子文件事务发布。`ProjectDeliveryLedger` 记录最近交付、真实路径、输入与输出哈希、范围和状态，同名占用时生成新名字或返回失败。

允许 audio-only export 的条件是项目仍有可解码声音轨，并且用户明确选择音频输出。与视频无关的缺失包装不能阻断纯音频交付。

## 14. 性能与资源策略

| 工作 | 约束 |
| --- | --- |
| 语义 AI 健康检查 | 本机 Ollama 使用短超时，Codex 语义任务不超过 90 秒 |
| 长渲染 | 外部桥默认 900 秒，支持取消和逐帧进度 |
| 预览缩略图 | 使用 `EditorThumbnailPermits` 限制并发，按 media generation 清理缓存 |
| 旁白分析 | 复用 `ProductionNarrationIndex`，只有 basis、语言或输入改变时重新分析 |
| 任务取消 | 在音频页、分片、帧和文件写入边界检查 cancellation |
| 大文件 | 逐段读写和哈希，不把完整媒体载入内存 |
| 磁盘 | 临时目录、生成资源和导出文件均需要空间检查，失败时保留源文件 |
| 模型包 | 可选下载、哈希和空间配额，不放入核心安装包 |

## 15. 观测与诊断

诊断事件至少包括 `plan.started`、`plan.backendSelected`、`plan.finished`、`draft.saved`、`draft.conflict`、`apply.started`、`apply.rollback`、`plugin.started`、`plugin.finished`、`export.started`、`export.published` 和 `export.failed`。

每个事件可关联 `requestID`、`turnID`、`callID`、project revision、media generation、plugin revision、durationMS 和结果状态。日志字段只写路径的必要摘要和哈希，不能写 token、密钥、完整转写或原始媒体。

## 16. 测试与验收映射

### 16.1 单元与专项

- `AutoOrganizeSemanticAI` 覆盖 JSON 解码、证据失效、数量限制、时间范围、运镜最短时长和规则回退。
- `TutorialRecipePlanner` 覆盖四种模式策略的阶段选择、占用避让、数量限制和提示词过滤。
- `AutoOrganizeDraftStore` 覆盖原子保存、损坏文件、token 冲突、恢复不自动应用和显式删除。
- `EditorialConflictResolver` 覆盖全屏包装、已有运镜、同批候选和最短时长。
- `TutorialRecipeApplication` 覆盖临时 staging、revision 变化、重叠、失败清理和一次撤销。
- `RecordingFragmentRecovery` 覆盖完整 ISO BMFF、截断 moof、零长度首片和原片保留。
- `EditorExportRequestBuilder` 与 `ExportFileTransaction` 覆盖素材版本变化、输出撞输入、同名冲突、范围和原子发布。
- Agent Bridge 覆盖 127.0.0.1、token、未知方法、revision 拒绝、停止和轮次撤销。

### 16.2 端到端矩阵

| 场景 | 必须验证 |
| --- | --- |
| 教程 | 完成页、生成、审阅、局部应用、一次撤销、导出 |
| AI 产品介绍 | 缺少指标、前后证据、功能卡、行动提示和手工补点 |
| 口播录屏 | 双轨声音、重复和停顿候选、ducking、字幕和音画同步 |
| 项目介绍 | 七阶段覆盖、架构或流程卡、演示片段、成果卡和下一步 |
| 无插件 | 录制、打开、原生预览、直接导出 |
| 无 AI | 规则规划、人工字幕或 SRT、候选审阅 |
| 并发 | 双窗口草稿、跨窗口工程保存和桥接 revision |
| 中断 | 录制恢复、插件取消、应用失败、导出取消 |
| 介质变化 | 替换源文件、移动工程、缺失字体、网络盘断连 |

### 16.3 当前证据与未验边界

已有 0.5.0 工作流记录了 83 项自动测试中的 82 项通过、1 项实窗条件项单独通过，并有真实窗口和签名构建证据。自动编排 0.8.0 结构化方案覆盖语义 JSON、证据引用、冲突、字幕清洗、草稿恢复和导出检查。全量 `npm test`、Electron 实窗、长时录制、网络盘、断电、多次暂停叠加侧车和四种内容模式的完整真实素材验收需要在 1.0 发布前补齐。

## 17. 回滚与发布

### 17.1 代码与应用

正式构建前建立独立分支、tag、Git bundle、签名 app、SHA-256SUMS 和恢复说明。安装前备份旧应用和插件运行时。升级失败时恢复应用包、插件版本和配置，不删除用户工程和原始媒体。

### 17.2 工程与资源

`project.json` 保留上一份 revision。草稿、旁白索引、生成资源和交付记录独立存储。新资源通过父 revision 链接到旧版本，健康检查失败时切回最近一份可播放 revision。

### 17.3 协议升级

插件清单和 RPC 方法带协议版本。未知字段允许忽略，未知必需能力必须拒绝。读取旧草稿时执行显式迁移并保留原文件副本。协议不兼容时使用原生渲染和直接导出路径。

## 18. 未来扩展设计

- 用 `EvidenceGraph` 接纳词级对齐、说话人、场景、OCR 和交付数据，保持证据来源可追溯。
- 为项目介绍增加架构图和流程图导入适配器，输出仍是可审阅的视觉候选。
- 增加多片段 OpenMotion 比较、回拉和冲突解决，但继续保持片段级版本边界。
- 增加批量项目和多机渲染时，复用 job、资产、许可证和交付账本。
- 增加模板签名、供应链哈希、依赖锁定和可撤销安装。
- 增加离线模型包的增量更新、回滚和空间配额。

## 19. 参考资料

- [SREC 自动编排 PRD 1.0](SREC-自动编排PRD-1.0.md)
- [SREC 开源能力桥接研究 0.8](SREC-开源能力桥接研究-0.8.md)
- [SREC 0.8.0 结构化优化方案](SREC-0.8.0-结构化优化方案.md)
- [SREC 制作工作流 0.5](SREC-制作工作流-0.5.md)
- [HyperFrames](https://github.com/heygen-com/hyperframes)
- [OpenMotion](https://github.com/nexu-io/openmotion)
- [Remotion 许可证说明](https://github.com/remotion-dev/remotion/blob/main/LICENSE.md)

## 20. 提示词配置与技能边界

`SRECOrchestrationPromptSettings` 是本机级配置边界，使用带版本的 UserDefaults 字典保存通用准则和四种模式规则。设置页只修改该配置，不修改工程包。`AutoOrganizeSemanticAI.makePrompt` 在请求前按“通用准则 → 模式规则 → 当前 brief”合并，并以明确分隔符传递编辑指令、转写证据和指针证据。

`AutoOrganizeStyle` 为每种模式提供呈现方向和 fallback 指令。UI、规则规划器和语义 AI 读取同一模式和风格，不再把教程风格文案误用于产品、项目或口播。生成的 `AutoOrganizePlan` 仍保存 `contentMode`、`brief` 和 `orchestration`，因此设置修改不会改变旧草稿的复现结果。

预览层只渲染实际存在候选的 section，空 section 不创建卡片。可编辑标题覆盖章节、步骤、Hook、问题、演示、收益、架构、行动召唤、讲者信息和片尾。应用仍由单一撤销事务提交，提示词配置只影响下一次规划。

## 21. Content Skill Registry

`SRECContentSkillRegistry` 是四种内容模式的单一能力目录。`SRECContentSkillDescriptor` 保存稳定 `id`、版本、目标摘要、`beatOrder`、`capabilities`、`preferredVisualIntents`、`maximumMotionCount`、原生回退能力和可选插件 ID。Skill 描述不直接写入时间线，也不负责渲染，它只定义规划边界。

`AutoOrganizePlanner` 从 registry 读取运镜预算和 Skill ID。`AutoOrganizeSemanticAI` 将 Skill 摘要、Beat 顺序、视觉意图和预算注入语义请求。插件桥接使用同一 ID 选择能力，插件缺失时继续使用 `nativeFallback`，保证录制、审阅和原生导出可用。

Skill 的版本和提示词快照写入 `SRECContentBrief`。其中 `promptRevision` 用于判断本机规则是否改变，`promptDigest` 用于复核一次规划使用的完整合并提示词。旧 brief 缺失这些字段时按旧格式读取，并在预检中提示重新生成。

## 22. 证据追溯与编排预检

`AutoOrganizeEvidenceResolver` 把 `AutoOrganizePlanItem.evidenceIDs` 解析成可读的 `AutoOrganizeEvidenceTrace`。预览行上的信息入口展示安排理由、置信度和定位证据，点击时间码仍由播放控制器跳到原始位置。

`SRECOrchestrationQualityAudit` 在应用前执行只读检查。阻断项包括重复候选 ID、非法时间范围和空选择。建议项包括依据缺失、依据失效、低置信、视觉意图偏离和超过模式运镜预算。质量报告只决定是否允许提交，不修改候选和时间线。

## 23. 提示词快照一致性

生成开始时创建 `SRECOrchestrationPromptSettings.Snapshot`，把通用准则、模式规则和本次要求合并成不可变文本。规则规划器和语义 AI 共用这份 snapshot，避免用户在后台设置页修改内容时，正在运行的任务前后使用两套规则。快照摘要与 Skill ID 随方案保存，旧草稿继续使用当时的原始 prompt。
