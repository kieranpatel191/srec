# SREC 项目进度与现状

更新时间为 2026-11-26。本文记录当前工作区的事实状态，供后续版本演进与 Agent 接手使用。

## 基线

| 项目 | 当前值 |
| --- | --- |
| 工作区 | `/Users/fengyang-macbook-m2max/Documents/ChatGPT/屏幕录像软件（神烦老狗）` |
| 分支 | `codex/srec-aaa-upgrade` |
| 源码版本 | `0.20.0`，build `200` |
| 当前阶段性封版标签 | `srec-0.20.0-porcelain-director-milestone`（备份分支 `backup/srec-0.20.0-stage-milestone`） |
| 0.19.0 里程碑标签 | `srec-0.19.0-agi-director-studio` |
| 0.18.0 里程碑标签 | `srec-0.18.0-human-centric-capture` |
| 0.17.0 里程碑标签 | `srec-0.17.0-multimodal-ai-director` |
| 0.16.0 里程碑标签 | `srec-0.16.0-design-system-packaging` |
| 大升级前安全基线 | 分支 `backup/srec-0.15.3-before-director-overhaul`、`srec-0.15.3-before-director-overhaul` |
| 0.15.2 回滚标签 | `srec-0.15.2-tear-trough-groove-leveling` |
| 0.15.1 回滚标签 | `srec-0.15.1-jianying-pro-beauty` |
| 0.15.0 回滚标签 | `srec-0.15.0-lumina-beauty-aaa` |
| 0.14.0 回滚标签 | `srec-0.14.0-before-lumina`、`srec-0.14.0-mediapipe-face-provider-final` |
| 0.13.3 回滚标签 | `srec-0.13.3-before-mediapipe` |
| 当前签名安装 | `/Users/fengyang-macbook-m2max/Applications/SREC.app` |
| 0.20.0 阶段封版回滚包 | `/Users/fengyang-macbook-m2max/Applications/SREC-0.20.0-build-200-milestone.app` |
| 0.15.3 大升级前回滚安装 | `/Users/fengyang-macbook-m2max/Applications/SREC-0.15.3-build-153-before-director-overhaul.app` |
| 0.15.2 回滚安装 | `/Users/fengyang-macbook-m2max/Applications/SREC-0.15.2-build-152-before-state-audit.app` |
| 0.15.1 回滚安装 | `/Users/fengyang-macbook-m2max/Applications/SREC-0.15.1-build-151-before-groove-leveling.app` |
| 0.15.0 回滚安装 | `/Users/fengyang-macbook-m2max/Applications/SREC-0.15.0-build-150-before-jianying-retouch.app` |
| 0.14.0 回滚安装 | `/Users/fengyang-macbook-m2max/Applications/SREC-0.14.0-build-140-before-lumina.app` |
| AppOps 执行主机 | 本机 standalone 模式，Apple Silicon |

0.15.2 在 0.15.1 剪映级 35+ 项精修基础上，针对真人实拍面中斜向鼻泪沟/印第安纹黑沟升级了双椭圆面中覆盖区、鼻梁立体侧影保护带与 82% 高分位肤色域包络对焦磨皮着色器（`kGrooveBlurShader` + 极高频原生皮肤微纹理回填），彻底消除面中斜向黑沟与粗毛孔暗斑且无假白条纹、无硅胶贴片感，通过全量 169 项回归（168 通过、1 跳过、0 失败）。

## 已完成并有证据

### 录制与工程工作流

- 选择窗口、确认声音、开始录制、工程自动保存和 MP4 导出已接通。
- 录制恢复、损坏分片恢复、项目管理、批量整理和废纸篓确认已实现。
- 录制声音检查会读已保存音轨，不通过播放检查，避免产生回录或刺耳声。
- 长录制、恢复和导出链保留失败现场以及可恢复项目。

证据目录包括 `.tmp/workflow50/capture`、`.tmp/workflow50/delivery` 和
`.tmp/workflow50`。

### 自动编排和剪辑包装

- 支持教程、AI 产品介绍、口播录屏和项目介绍四种内容模式的语义规划契约。
- 已有章节、步骤标签、字幕、停顿候选、自动运镜、片尾和预览后一次应用流程。
- `AutoOrganizePlanner`、`AutoOrganizeSemanticAI`、`AutoOrganizeDraftStore` 和
  `TutorialRecipeWorkspace` 负责规划、证据、草稿、配方和应用回滚。
- HyperFrames、OpenMotion 和 Remotion 已有可选能力边界及运行时封装。外部能力不可用时，
  原生录制、编辑和导出仍可用。

端到端证据位于 `.tmp/e2e-organizer/verification.json`，相关产品文档位于
`docs/SREC-自动编排PRD-1.0.md`、`docs/SREC-自动编排HLD-1.0.md` 和
`docs/SREC-剪辑与包装-PRD.md`。

### 实时美颜

- Vision + Core Image 原生美颜链已具备磨皮、提亮、色彩、瘦脸、下颌、眼睛、鼻翼、嘴唇、
  眉眼间距、下巴和法令纹等参数。
- 预览、录制、编辑器预览和导出共用 `CameraBeautyFaceProvider` 协议。
- MediaPipe provider 已接入 478 个 Face Mesh 点、52 个 blendshape 和变换矩阵。
- MediaPipe 模型和 Framework 已打进 App。运行时验证过模型路径位于
  `SREC.app/Contents/Resources/MediaPipe_MediaPipeTasksVisionFaceLandmarker.bundle`。
- MediaPipe 空结果可回退 Vision，支持 `automatic`、`vision` 和 `mediapipe` 选择。

85 帧真人镜头 A/B 报告在
`.tmp/beauty-0.13-real-camera/mediapipe-ab-report.json`。该次结果包括 MediaPipe
人脸命中率 97.65%、478 点、52 个 blendshape、网格连续率 100%、分析 p95 约 7.2 ms，
Vision 命中率 95.29%、分析 p95 约 36.3 ms。全套回归当时为 159 项通过、1 项跳过、0 项失败。

## 0.15.0 已完成验收摘要

- **实时跟踪真实性**：`CameraBeautyAnalysisWorker` 按有符号输入 PTS 差计算 `resultAgeMilliseconds`，拒绝负向回跳，收紧遮挡/离场衰减门限，确保 `.ready`（“跟踪中”）仅在当前帧真实套用美颜并输出时成立；真人快速位移、遮挡、离开与重新进入画面测试全部通过（报告位于 `.tmp/beauty-0.15-lumina-ab/tracking-truth-report.json`）。
- **录制渲染队列解耦**：新增 `CameraRecordingRenderPipeline`，将录制美颜渲染彻底移出 `CameraRecorder` 的 `AVCapture` `sessionQueue`；积压或超龄帧 0 ms 原画旁路，保证采集回调低延迟与单调时间戳。
- **Lumina 独立后端与随包分发**：仅集成 MIT 核心 SDK（排除 GPL OBS 插件），通过 `LuminaBeautyBridge` + 单物理线程 `LuminaBeautySession` 原生处理 NV12 (`420v`/`420f`) 与 `32BGRA`，自动映射 BT.601/709 与色域范围；`libonnxruntime.1.dylib`（1.31.0）、4 个 Apache-2.0 ONNX 模型及 26 款妆容滤镜 JSON 全部随 `SREC.app` 签名分发（清单与哈希见 `Resources/LuminaBeauty/THIRD_PARTY_MANIFEST.json` 与 `SHA256SUMS`）。
- **双模式持久预设与全功能工作台**：`CameraBeautyProfileStore` 独立记忆用户在“自然模式”与“夸张模式”下的全部调节，跨重启自动生效；新增独立 `CameraBeautyStudioWindow`（含实时大画面预览、按住原片对比、美肤 7 项、美型 8 项、15 款滤镜 + 5 项画质、11 款风格妆 + 自定义 `.json` 素材导入、人像背景虚化/背景图、6 款表情驱动头像与 5 槽位配饰混搭），并由 `bakedDuringCapture` 防止导出二次叠加美颜。
- **三引擎同源真人 A/B 与 5 分钟长稳结果**（`.tmp/beauty-0.15-lumina-ab/`）：
  - Lumina NV12（85 帧真人）：命中率 `97.65%`、推理 p50 `7.46 ms` / p95 `7.92 ms`、GL 渲染 p50 `2.86 ms` / p95 `3.62 ms`、总耗时 p50 `10.86 ms` / p95 `11.73 ms`、结果年龄 `0 ms`、中性亮度漂移 `0.0027/255`。
  - 5 分钟长稳（9,000 帧 / `300.00s` H.264 + 48kHz AAC MP4）：等效吞吐 `81.87 FPS`，p50 `11.45 ms` / p95 `14.28 ms`，全程热状态 `0`（nominal），`ffprobe` 核验视频 9,000 帧 / 音频 14,065 帧（均值 `-15.3 dB`、峰值 `-12.1 dB`）。
  - 全量回归（0.15.1）：共执行 `169` 项，`168` 项通过、`1` 项跳过（`LiveWindowRecordingTests.testRecordOnlyFixtureWindowThenArchiveAndExport`，需独立实机测试窗口）、`0` 项失败。

## 0.15.1 剪映级人像精修升级摘要

- **修复瘦鼻反向与变形**：修正 `LuminaBeautySession` 对 `LUMINA_NOSE` 的符号映射（`0.5 + noseWidth * 0.5`），将 `LmFace.cpp` 鼻翼/鼻孔外缘形变改为严格投影至鼻中轴线（山根 `6` → 鼻底 `2`）正交对称内收，并将 `LmPipeline.cpp` 液化网格密度由 `80×45` 提升至 `128×72`，往右拉滑杆鼻翼自然缩小且不拉歪鼻孔或人中。
- **新增「祛鼻泪沟纹」与全套面部去纹**：基于内眼角下凹（`114/343`）至泪沟中下段（`101/330, 118/347`）构建斜向解剖窄带，结合跨沟苹果肌参考亮度与保边阴影补偿，独立填平泪沟暗影且不伤卧蚕睫毛；同步新增「祛抬头纹」「眼神亮眼」「红润气色」「匀肤遮瑕」。
- **补齐剪映同款五官与骨相精雕（共 35+ 可调项）**：新增 V 脸收尖、丰太阳穴、下巴长短、高挺窄鼻梁、鼻尖长短、开内眼角、眼距宽窄、眼尾角度、樱桃小嘴、丰唇饱满、微笑嘴角、缩短人中；工作台升级为「美肤去纹 / 脸型轮廓 / 五官精雕 / 滤镜画质 / 整妆风格 / 背景趣味」六大板块，双向滑杆支持方向提示与一键归零，旧版 `0.15.0` 已存预设自动平滑补齐泪沟与亮眼默认强度。

## 已知边界

- MediaPipe 的 478 点和 52 个 blendshape 已进入 provider、连续跟踪和诊断链，当前实际渲染仍以
  特征级局部网格为主，尚未完成全量 478 点三角网格变形和全量 blendshape 驱动。
- 录制链仍需确认 Core Image 渲染是否完全脱离 AVCapture sessionQueue。分析已异步化，但同步渲染
  可能在设备温升或高分辨率长录制时增加掉帧风险。
- 真实摄像头侧脸、强遮挡、极端逆光、多人和长时间温升尚未形成完整设备门禁。
- Lumina Beauty 目前只完成研究，没有并入正式代码。其核心 SDK 为 MIT，OBS 插件为 GPL-2.0-or-later，
  不能直接把 OBS 插件带入 SREC。建议先做独立 Lumina 后端和 A/B，再考虑外部 Face Mesh 注入。
- 当前工作区的未提交修改不能直接覆盖或丢弃，下一位 Agent 应先审查并单独提交。

## 文档索引

| 文档 | 用途 |
| --- | --- |
| `docs/SREC-AAA-产品与工程PRD-1.0.md` | 产品目标、四种内容模式、功能需求和版本门禁 |
| `docs/SREC-AAA-总体架构HLD-1.0.md` | 总体分层、领域模型、线程模型、插件和发布架构 |
| `docs/SREC-AAA-系统架构HLD-1.0.md` | 录制、美颜、编排、恢复和质量门禁的详细实现约束 |
| `docs/SREC-Agent-Handoff-0.14.md` | 下一位 Agent 的接手顺序、命令和停止条件 |
| `docs/SREC-实时美颜引擎-0.13-实现说明.md` | 美颜实现、MediaPipe A/B 和当前边界 |
| `docs/SREC-OBS-美颜滤镜深度研究-0.13.md` | OBS、遮罩、线程和参数研究 |
| `docs/SREC-Lumina-Beauty-集成研究.md` | Lumina 技术链路、许可证和集成方案 |
| `docs/SREC-自动编排PRD-1.0.md` | 自动编排产品需求 |
| `docs/SREC-自动编排HLD-1.0.md` | 自动编排高层架构 |
| `docs/SREC-自动编排QA验收-1.0.md` | 自动编排验收门禁 |
| `docs/SREC-剪辑与包装-PRD.md` | 编辑、包装和插件体验 |
| `docs/SREC-制作工作流-0.5.md` | 录制到导出的整体工作流 |

## 下一阶段进入条件

1. 先提交并验证实时跟踪诊断修复，证明“跟踪中”与当前帧实际应用一致。
2. 用同一真人素材对比原生、MediaPipe 和 Lumina，记录命中率、结果年龄、旁路率、渲染 p95、
   色彩偏差、效果像素差、内存和温升。
3. 只有独立 Lumina session、模型随包、签名、失败旁路和回滚证据齐全后，才允许把 Lumina 放进
   `automatic`。
4. 更新本机前建立新回滚 App 和 Git tag，避免覆盖 0.14.0/140 基线。
