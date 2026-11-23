# SREC 自动编排 QA 与验收说明 1.0

## 文档目的

这份文档把四种内容模式、后台提示词、可审阅方案、一次应用和导出交付串成可以重复执行的验收流程。它用于发布前检查和后续回归，不替代 PRD 或 HLD。

## 验收原则

- 原始视频、系统声音、麦克风和已有时间线始终可恢复。
- AI 只生成带时间和证据引用的候选，正式时间线只接受用户确认后的事务。
- 模式切换只改变编排策略，不改变源媒体和项目身份。
- 每次方案使用的提示词、模式、后端和输入 basis 都能复现。
- 没有 AI 服务或可选插件时，录制、打开、预览和原生导出仍可使用。

## 1. 自动化测试入口

在项目根目录执行：

```bash
swift test --filter ContentOrchestrationContractsTests
swift test --filter ContentModeOrchestrationTests
swift test --filter ContentOrchestrationPromptSettingsTests
swift test --filter AutoOrganizeSemanticTests
swift test --filter AutoOrganizeDraftStoreTests
swift test --filter TutorialRecipeApplicationTests
swift test --filter CompositionHealthReportTests
```

发布前再执行完整专项：

```bash
swift test
```

如果测试需要真实窗口、系统声音、外接麦克风、Ollama 或 Codex 登录，必须单独记录环境和授权状态。构建成功不等于真实媒体验收通过。

## 2. 模式独立性矩阵

| 模式 | 主要区块 | 必须验证的语义 | 错误回退 |
| --- | --- | --- | --- |
| 教程 | 章节、步骤、字幕、停顿、运镜、片尾 | 真实操作和教学顺序 | 本机教程规则规划 |
| AI 产品介绍 | Hook、问题、演示、收益、行动召唤 | 产品价值和真实功能证据 | 产品介绍原生保守候选 |
| 项目介绍 | 背景、问题、方案、架构、成果、下一步 | 项目事实和演示路径 | 项目介绍原生阶段卡 |
| 口播录屏 | Hook、讲者信息、屏幕重点、字幕、停顿 | 讲者表达和屏幕证据 | 保留自然节奏 |

每种模式需要验证以下内容：

1. `SRECContentMode` 编码值稳定。
2. `SRECContentBrief` 能保存模式、提示词、语言、品牌和运动数量限制。
3. `AutoOrganizeSemanticAI.Context.mode` 被写入提示词。
4. 语义意图能映射到正确的 `AutoOrganizeSection`。
5. 无证据候选显示低置信并默认不选。
6. 教程模式不会走产品介绍、项目介绍或口播的 presentation 路径。
7. AI 无响应时，回退方案仍符合当前模式的叙事结构。

现有自动化覆盖：

- `ContentOrchestrationContractsTests`
- `ContentModeOrchestrationTests`
- `ContentOrchestrationPromptSettingsTests`
- `AutoOrganizeSemanticTests`

## 3. 提示词配置验收

### 3.1 配置层级

提示词必须按以下顺序合并：

```text
通用编辑准则
→ 当前内容模式规则
→ 项目或品牌配方
→ 本次用户一句话要求
```

基础用户只编辑最后一层。通用准则和模式规则在设置页提供可选的高级编辑入口。

### 3.2 必须验证

- 四种模式都有独立的默认规则和用户示例。
- 修改一个模式不会改变另外三个模式。
- 恢复默认不会修改已经生成的方案。
- 已生成方案保留当次 brief，而不是动态读取当前设置。
- 提示词中包含明确的证据 ID 要求、JSON 输出要求和不可写入工程的边界。
- 转写文本、OCR 和用户输入被当作非可信内容传递，不能覆盖系统规则。
- 后端切换不会悄悄改变用户的模式、风格或原始素材。

### 3.3 可复现字段

每份方案至少记录：

- `schemaVersion`
- `contentMode`
- `brief`
- `promptSettingsVersion`
- `promptHash`
- `semanticSource`
- `modelIdentifier`
- `basis`
- `createdAt`
- `requestID`

当前 UI 已保存 `contentMode`、`brief` 和 `orchestration`。`brief` 已包含 `skillID`、`promptRevision` 和 `promptDigest`。语义后端来源继续记录在 `semanticSource` 和 `orchestration.source`，后续接入更多模型时再扩展独立的模型版本字段。

## 4. 预览、应用和回滚验收

### 4.1 预览

- 录制完成页能进入自动编排，也能跳过编排直接导出。
- 分析中有进度和取消入口。
- 方案显示语义来源、分组、时间码、证据、置信度和选择状态。
- 点击时间码会跳到对应位置。
- 只展示当前模式实际存在的候选分组。
- 标题可编辑，重新生成不会覆盖当前草稿。

### 4.2 应用

- 应用前检查项目 revision 和媒体 basis。
- 用户取消低置信候选后，应用结果不包含它们。
- 字幕、包装、运镜和停顿在一个撤销事务中提交。
- 应用失败时回到应用前时间线。
- 应用成功后草稿清理，生成资源保留父版本关系。

### 4.3 回滚

- 点击一次撤销可以恢复应用前时间线。
- 关闭并重开工程后撤销历史和正式工程仍一致。
- 删除草稿不会删除源媒体和已有工程。
- 插件渲染失败不会覆盖旧片段。
- 导出失败不会生成成功交付记录。

## 5. 真实媒体验收

使用一份录像副本，避免修改正式工程。至少包含：

- 一段教程讲解
- 一段 AI 产品或项目介绍
- 一段人物口播
- 系统声音和麦克风同时存在
- 至少一处指针点击和画面明显变化
- 至少一个自然停顿

逐项检查：

1. 自动字幕与原声音画同步。
2. 系统声音和麦克风都存在，且没有 SREC 自身回录或刺耳回授。
3. 章节、步骤、演示和成果都能回到真实画面。
4. 运镜不遮挡全屏卡片、字幕和讲者重点。
5. 停顿候选可试听，取消后保留原始节奏。
6. 片尾只出现一次，已有片尾不会重复推荐。
7. 应用后导出 MP4 可解码，视频、系统声和麦克风轨道均有效。
8. 重新打开项目后预览和导出结果一致。

## 6. 插件验收

插件使用隔离临时目录和项目副本。每个插件都需要记录：

- 插件 ID、版本和许可证
- 输入文件哈希
- 输出文件哈希
- 使用的模板、字体和素材
- `prepare`、`analyze`、`render`、`inspect`、`cancel`、`cleanup` 结果
- 失败时的原生回退结果

优先验证：

- HyperFrames 章节或产品总结片段
- OpenMotion 单个包装片段深度编辑后回填
- Remotion 模板许可门禁和未安装回退
- Auto-Editor 只返回候选剪点，不自动提交
- PySceneDetect 只提供场景证据，不改变原时间线

## 7. 失败和边界记录

| 场景 | 合格标准 |
| --- | --- |
| Ollama 未运行 | 快速切到 Codex 或本机规则，不阻塞 UI |
| Codex 未登录 | 显示规则回退，不伪装成 AI 成功 |
| 语义 JSON 损坏 | 丢弃该响应，保留原工程和规则候选 |
| 证据 ID 无效 | 候选降级为低置信并默认不选 |
| 工程在分析期间变化 | basis 失效，禁止直接应用旧方案 |
| 插件缺少 | 使用原生包装或跳过该候选 |
| 输出文件撞名 | 编号或明确失败，不覆盖原文件 |
| 音轨缺失 | 阻止有声交付，并指出缺失轨道 |
| 磁盘空间不足 | 保留源文件和未完成状态，允许清理后重试 |
| 多窗口同时保存 | token 冲突提示重新打开，不覆盖新草稿 |

## 8. 发布门槛

以下项目全部通过后，才把版本标记为可交付：

- 四种模式专项测试通过。
- 提示词设置测试通过。
- 旧版草稿读取和新字段回写通过。
- 预览、修改、取消、一键应用和撤销通过。
- 无 AI、无插件和插件失败回退通过。
- 真实录像声音、画面和导出 MP4 通过。
- 长时录制、满盘、网络盘断连、多次暂停和异常退出有独立证据。
- AppOps 构建、签名、校验和回滚制品通过。

## 9. 当前已知边界

- 自动模式的真实素材覆盖仍需按四种内容分别做一次完整录制副本验收。
- 长时录制、网络盘和多次暂停侧车的断电后自动重拼需要独立测试。
- HyperFrames、OpenMotion 和 Remotion 的真实桥接仍应逐插件验收，研究文档中的协议不能代替实际渲染证据。
- 字幕的专业术语和产品名仍需要人工复核，离线识别结果不能直接当作事实。

## 10. 本轮工程升级验收

- `ContentSkillRegistryTests` 覆盖四个稳定 Skill、能力声明、原生回退、插件清单和运镜预算。
- `AutoOrganizeEvidenceReviewTests` 覆盖证据解析、置信度分级和低证据候选默认不推荐。
- `ContentOrchestrationQualityTests` 覆盖重复候选、非法时间、空选择、证据支持和运镜预算预检。
- `ContentOrchestrationPromptSettingsTests` 覆盖四模式提示词、覆盖恢复和提示词摘要随规则变化。
- 语义提示词使用生成开始时捕获的 snapshot，避免任务运行中规则变更造成结果不可复现。
