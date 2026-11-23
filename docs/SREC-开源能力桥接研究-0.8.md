# SREC 开源能力桥接研究

更新日期：2026-11-23

## 研究结论

SREC 应该继续把时间线、预览、确认、撤销、项目保存和最终导出放在本机核心。第三方项目适合承担可替换的分析或渲染工作，不能直接改动 SREC 时间线。这样可以让用户只看到“自动整理”“编辑视频”和“深度编辑”，同时保留离线可用、失败可恢复和版本可追溯的基础体验。

第一阶段优先接入本地语音转写、停顿检测和 HyperFrames 渲染。第二阶段再提供更高质量的词级时间戳、场景变化证据和候选剪点。OpenMotion 做片段级深度编辑，Remotion 只作为用户自带模板的适配器。所有外部能力都通过同一适配器协议返回候选或渲染结果，SREC 在用户确认后才把结果写入工程。

## 官方项目事实

| 能力 | 官方项目与许可证 | 可以承担的职责 | 在 SREC 的边界 |
| --- | --- | --- | --- |
| 本地 ASR | [whisper.cpp](https://github.com/ggml-org/whisper.cpp)，[MIT 许可证](https://github.com/ggml-org/whisper.cpp/blob/master/LICENSE) | 本机转写、词级时间戳、离线运行。仓库包含命令行、服务端和 Swift 相关用法 | 作为默认离线转写适配器。模型文件、模型许可证和推理参数要随项目记录 |
| 语音活动检测 | [Silero VAD](https://github.com/snakers4/silero-vad)，[MIT 许可证](https://github.com/snakers4/silero-vad/blob/master/LICENSE) | 输出说话区间和静音区间，给停顿剪辑、字幕分段和音频证据提供时间范围 | 只生成 `speechRange` 和置信度。不要直接删除源媒体，剪点由 SREC 预览、试听和撤销 |
| 更快的转写后端 | [faster-whisper](https://github.com/SYSTRAN/faster-whisper)，[MIT 许可证](https://github.com/SYSTRAN/faster-whisper/blob/master/LICENSE) | CTranslate2 版 Whisper，支持 CPU int8、词级时间戳和 Silero VAD 集成 | 作为可选 Python worker。它的运行时和模型不应强制进入主应用包 |
| 时间戳校正 | [stable-ts](https://github.com/jianfch/stable-ts)，[MIT 许可证](https://raw.githubusercontent.com/jianfch/stable-ts/main/LICENSE) | 对 Whisper 输出做稳定化、词级对齐和字幕时间修正 | 只改转写候选的时间码，不改原始转写。需固定提交版本并保留前后结果 |
| 词级对齐与说话人实验 | [WhisperX](https://github.com/m-bain/whisperX)，[BSD-2-Clause 许可证](https://github.com/m-bain/whisperX/blob/main/LICENSE) | 词级对齐和说话人相关能力，适合需要更精确字幕的项目 | 作为高级字幕适配器。对齐模型和说话人模型有额外权利与下载条款，不能未经核对就随包分发 |
| 候选静音剪辑 | [Auto-Editor](https://github.com/WyattBlue/auto-editor)，[公共领域声明](https://github.com/WyattBlue/auto-editor/blob/master/LICENSE) | 根据音量或规则生成静音区间和候选剪点 | 只返回候选 `cutProposal`。由 SREC 试听、逐项应用、统一撤销，保留口播拖动和必要停顿 |
| 画面场景证据 | [PySceneDetect](https://github.com/Breakthrough/PySceneDetect)，[BSD-3-Clause 许可证](https://github.com/Breakthrough/PySceneDetect/blob/main/LICENSE) | 依据画面变化输出场景起止时间和帧号 | 只作为视觉证据，不能直接当作章节标题或语义结论。标题仍需结合转写、指针和用户要求 |
| 模板和动效渲染 | [HyperFrames](https://github.com/heygen-com/hyperframes)，[Apache-2.0 许可证](https://raw.githubusercontent.com/heygen-com/hyperframes/main/LICENSE) | 章节卡、步骤标签、对照卡、品牌总结卡等片段渲染 | 第一种可选渲染插件。只渲染已确认的片段，保存源文件、渲染结果、版本和哈希 |
| 片段级深度编辑 | [OpenMotion](https://github.com/nexu-io/openmotion)，[Apache-2.0 许可证](https://raw.githubusercontent.com/nexu-io/openmotion/main/LICENSE) | 接收一段片段、文案和品牌素材，生成可继续编辑的 Motion.md 或视频片段 | 第一版只做片段级往返。回传新版本并保留旧版本，不承诺两个编辑器的图层实时同步 |
| React 模板生态 | [Remotion](https://github.com/remotion-dev/remotion)，[许可证说明](https://github.com/remotion-dev/remotion/blob/main/LICENSE.md) | 让熟悉 React 的团队提供自有品牌组件和模板 | 不是无条件可再分发的内核依赖。大型商业组织需要按 Remotion 许可购买相应权利，SREC 应使用模板适配器和许可门禁 |
| 另一种代码动画 | [Motion Canvas](https://github.com/motion-canvas/motion-canvas)，仓库页标注 MIT | 作为未来的源代码动画模板适配器 | 当前只做候选记录。发布前要按实际提交核对许可证文件和依赖的资产条款 |

事实范围只包括各项目当前官方仓库、许可证文件和官方说明。模型权重、字体、素材、FFmpeg、PyAV、CTranslate2 和第三方服务的条款需要在具体打包时分别核对，不能从主项目许可证推导出来。

## 推荐的接入顺序

### P0 直接提高完成率

1. **本地转写和 VAD 适配器**

   SREC 先定义稳定的数据结构，再接入 `whisper.cpp` 和 Silero VAD。每条字幕、说话区间、停顿和章节候选都带 `cueID`、原始时间范围、模型版本、置信度和证据来源。没有转写时回退到现有人工标记和波形分析，录制、编辑和导出仍可用。

2. **HyperFrames 片段渲染**

   只把用户已确认的 `RenderPlan` 交给渲染插件。插件返回渲染文件、源文件、素材清单、渲染版本和 SHA-256。SREC 负责预览代理、替换片段、撤销和导出。字体、图片和音频路径必须限制在临时工作目录内，导出前检查路径逃逸和缺失资产。

3. **导出预检和证据可视化**

   导出前展示字幕越界、包装遮挡运镜、缺失字体、音频轨道不完整和音画时长差。每个警告可以跳到对应时间点。低风险的视觉提示可以直接忽略，高风险的媒体缺失和音频缺轨需要阻止导出。

### P1 让自动整理更像真正的编辑助手

1. **faster-whisper 或 WhisperX 作为可选高质量字幕后端**

   它们适合需要更快转写或更精细词级时间戳的用户。主应用不预装 Python 运行时，而是首次启用时创建隔离 worker，下载状态、模型哈希和许可证显示在插件设置里。生成结果先进入草稿，用户确认后再替换字幕。

2. **PySceneDetect 作为画面证据，Auto-Editor 作为剪点证据**

   画面突变、鼠标进入新区域、说话停顿和字幕句界一起进入 `EvidenceGraph`。语义编排器根据多种证据生成章节、步骤、运镜和剪点，避免把单一音量阈值误判成真正的讲解转折。

3. **字幕后处理链**

   使用 `stable-ts` 或 WhisperX 生成候选后，SREC 继续执行术语保留、句子合并、双语排版和安全区检查。每次后处理都保留原始字幕，便于用户一键恢复。

### P2 形成可扩展的专业包装

1. **OpenMotion 的“深度编辑”按钮**

   只发送所选片段的代理视频、文案、品牌变量和时间基准。编辑完成后回传新渲染和源文件，SREC 用 `assetRevision` 关联版本。用户可以比较旧版和新版，项目移动后仍能恢复。

2. **Remotion 和 Motion Canvas 模板适配器**

   模板只暴露名称、缩略图、可调参数和许可状态。普通用户不需要看到 React、Node 或渲染命令。模板缺少依赖时显示安装状态和离线回退方案，不能让“编辑视频”流程突然变成命令行排障。

## 统一桥接协议

所有外部能力都应实现同一个最小协议，具体项目只负责分析或渲染，SREC 负责状态机和用户体验。

```text
prepare(input, workspace, options)
analyze(input) -> EvidenceSet | ProposalSet
render(RenderPlan) -> RenderResult
inspect(result) -> HealthReport
cancel(jobID)
cleanup(workspace, policy)
```

`EvidenceSet` 至少包含 `id`、`kind`、`start`、`end`、`confidence`、`source`、`modelVersion` 和 `artifactHash`。`ProposalSet` 还要包含 `cueID`、`evidenceIDs`、`reason`、`previewAsset` 和 `reversible`。`RenderResult` 至少包含输出文件、源文件、素材清单、插件版本、许可证清单和哈希。

SREC 的状态机应保持以下顺序。

```text
recorded
  -> analyzing
  -> draftReady
  -> previewing
  -> approved
  -> applying
  -> applied
  -> exporting
  -> exported
```

任何外部任务失败都回到 `draftReady` 或 `previewing`，不能把半成品写成已应用。应用阶段使用单个撤销事务，外部生成的文件采用临时目录加清单提交。撤销或丢弃草稿时，只有清单中标记为生成且无人引用的文件才进入垃圾回收队列。

## 三种内容模式共用一套编排内核

### 教程录屏

转写句界、指针落点、画面场景、停顿和已有卡片形成证据图。编排器输出章节、步骤标签、对照卡、字幕、自动运镜和片尾。章节和片尾占用的时间段进入冲突解析器，运镜只能使用未被全屏包装占用的窗口。

### AI 产品介绍

用户只需选择“产品介绍”配方并写一句整体要求。编排器把讲解拆成开场问题、产品承诺、功能证据、结果对比和行动提示。包装优先使用短标题、功能高亮、指标卡和品牌片尾，减少教程式步骤标签。每个亮点仍然绑定到原始讲解时间，便于用户点击卡片跳回证据。

### 口播录屏

编排器同时处理人声和屏幕。停顿候选、口头重复、字幕安全区、讲者名牌、屏幕聚焦和音频 ducking 分层生成。人声优先级高于屏幕动效，系统音和麦克风保持独立轨道证据，导出前分别检查缺失和削波。

三种模式最后都输出同一套 `BeatPlan`、`VisualPlan` 和 `RenderPlan`。这样增加新配方时只需要改变语义策略和视觉模板，时间线应用、撤销、项目保存和导出不再重复实现。

## 许可和打包要求

- 锁定每个插件的 Git 提交或发行版，安装记录保存版本、许可证 URL、许可证文本和 SHA-256。
- 将主项目许可证与模型、字体、素材、FFmpeg、PyAV、CTranslate2 和运行时许可证分开列出，发布包附带 `THIRD_PARTY_NOTICES`。
- 不把 Remotion 的许可当成 Apache 或 MIT 使用。商业分发前按组织规模、模板分发方式和运行方式核对官方条款。
- HyperFrames、OpenMotion 使用 Apache-2.0 代码时，仍需核对随模板分发的字体、图片、音频和品牌资产。
- 离线模式必须能继续录制、打开已有项目、预览已生成资源和导出。缺少可选 worker 时，功能显示为未启用，不能阻断核心录制。
- 外部插件只读临时工作副本，禁止直接覆盖原始录像和正式项目。所有回填通过 `assetRevision`、`artifactHash` 和项目清单完成。

## 暂不直接集成的能力

- 不把完整外部编辑器嵌入 SREC 主时间线。片段级往返更容易保持撤销、版本和项目可迁移。
- 不让 Auto-Editor 直接删除媒体。静音拖动在教程里可能是有意停顿，必须先试听和确认。
- 不把 Remotion 作为无条件内置运行时。许可门禁和用户自带模板路径应先完成。
- 不把说话人分离或大型模型权重打进首个安装包。它们增加体积、下载和许可复杂度，应该由插件状态管理。

## 最终落地建议

当前最值得做的完整链路是“本地转写与 VAD → 证据图 → 可审阅编排草稿 → HyperFrames 片段渲染 → 组合健康检查 → 一键应用与导出”。它可以直接服务教程、AI 产品介绍和口播录屏三种内容，也能让后续 OpenMotion、Remotion 和其他模板后端复用同一套项目状态、撤销和交付机制。

### 官方来源

- [whisper.cpp](https://github.com/ggml-org/whisper.cpp) · [MIT 许可证](https://github.com/ggml-org/whisper.cpp/blob/master/LICENSE)
- [Silero VAD](https://github.com/snakers4/silero-vad) · [MIT 许可证](https://github.com/snakers4/silero-vad/blob/master/LICENSE)
- [faster-whisper](https://github.com/SYSTRAN/faster-whisper) · [MIT 许可证](https://github.com/SYSTRAN/faster-whisper/blob/master/LICENSE)
- [stable-ts](https://github.com/jianfch/stable-ts) · [MIT 许可证](https://raw.githubusercontent.com/jianfch/stable-ts/main/LICENSE)
- [WhisperX](https://github.com/m-bain/whisperX) · [BSD-2-Clause 许可证](https://github.com/m-bain/whisperX/blob/main/LICENSE)
- [Auto-Editor](https://github.com/WyattBlue/auto-editor) · [公共领域声明](https://github.com/WyattBlue/auto-editor/blob/master/LICENSE)
- [PySceneDetect](https://github.com/Breakthrough/PySceneDetect) · [BSD-3-Clause 许可证](https://github.com/Breakthrough/PySceneDetect/blob/main/LICENSE)
- [HyperFrames](https://github.com/heygen-com/hyperframes) · [Apache-2.0 许可证](https://raw.githubusercontent.com/heygen-com/hyperframes/main/LICENSE)
- [OpenMotion](https://github.com/nexu-io/openmotion) · [Apache-2.0 许可证](https://raw.githubusercontent.com/nexu-io/openmotion/main/LICENSE)
- [Remotion](https://github.com/remotion-dev/remotion) · [许可证说明](https://github.com/remotion-dev/remotion/blob/main/LICENSE.md)
- [Motion Canvas](https://github.com/motion-canvas/motion-canvas)
