# SREC 项目进度与现状

更新时间为 2026-11-25。本文记录当前工作区的事实状态，供后续 Agent 接手使用。

## 基线

| 项目 | 当前值 |
| --- | --- |
| 工作区 | `/Users/fengyang-macbook-m2max/Documents/ChatGPT/屏幕录像软件（神烦老狗）` |
| 分支 | `codex/srec-aaa-upgrade` |
| 源码版本 | `0.14.0`，build `140` |
| 主要发布标签 | `srec-0.14.0-mediapipe-face-provider-final` |
| 0.13.3 回滚标签 | `srec-0.13.3-before-mediapipe` |
| 当前签名安装 | `/Users/fengyang-macbook-m2max/Applications/SREC.app` |
| AppOps 执行主机 | 本机 standalone 模式，Apple Silicon |

工作区当前存在三处未提交修改，涉及 `CameraBeautyAnalysisWorker.swift`、
`CameraBeautyPreviewProcessor.swift` 和 `RecorderConfigurationViews.swift`。它们是针对
实时跟踪“诊断显示正常但实际效果掉帧”的修复草稿，尚未作为发布版本验收。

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

## 当前进行中

用户实际使用时发现 UI 显示“跟踪中”，但人脸效果会掉或滞后。静态检查确认现有诊断曾经只反映
最近一次分析结果，不代表当前帧确实套用了 regions。当前未提交修复草稿包含以下调整。

- 预览结果复用上限从 450 ms 降到约 120 ms。
- 结果年龄按输入 PTS 计算，而不是只看分析完成时间。
- 增加实际应用帧、旁路帧和 held 结果计数。
- UI 显示结果年龄以及实际应用与旁路数量。

这些修改必须先用真人快速转头、遮挡、离开和重新进入画面验证，再决定是否提升版本和安装。
在它们通过前，不应把当前版本描述为实时跟踪稳定。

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
