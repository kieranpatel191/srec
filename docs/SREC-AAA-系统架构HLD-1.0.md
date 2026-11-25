# SREC AAA 系统架构 HLD 1.0

## 文档定位

| 项目 | 内容 |
| --- | --- |
| 产品 | SREC macOS 屏幕录像、摄像头录制与视频编辑应用 |
| 当前基线 | `codex/srec-aaa-upgrade`，0.14.0，build 140 |
| 文档用途 | 交接、架构约束、模块边界、验收门禁 |
| 更新日期 | 2026-11-25 |
| 适用范围 | 录制、声音、摄像头美颜、AI 编排、编辑、插件、工程和发布 |

本文描述目标架构和当前真实落地边界。已实现、已验证、进行中和规划项必须在进度文档中分开，不得把接口存在写成能力已经完成。

## 1. 架构原则

1. 录制是核心交易。视频、麦克风、系统声音和工程恢复不能依赖 AI、插件或网络。
2. 分析、预览渲染、录制写入和 UI 使用独立队列，任何重计算不能同步阻塞采集回调。
3. 自动能力生成可审阅草稿，用户确认后才改变时间线。每次应用都产生可撤销的版本。
4. 第三方能力通过适配器进入，失败时回退 SREC 原生路径，项目仍可打开、编辑和导出。
5. 资源、模型、插件和许可证随版本锁定。不能把开发机路径或外部安装状态当成运行时依赖。
6. 诊断必须反映“当前帧实际用了什么”，同时显示分析命中、结果年龄、应用帧和旁路帧。

## 2. 系统上下文

```text
┌──────────────────────────────────────────────────────────────┐
│                         SREC macOS App                       │
│                                                              │
│  录制条/UI ── 项目与状态 ── 编辑器/时间线 ── 导出/交付       │
│      │             │                 │                       │
│  AVCapture      ProjectStore      RenderCoordinator           │
│      │             │                 │                       │
│  声音混音       工程包/恢复       原生包装/插件适配器          │
│      │             │                 │                       │
│  相机美颜      自动编排草稿       HyperFrames/OpenMotion/      │
│  Vision/MP     配方/证据           Remotion 可选运行时         │
└──────┼─────────────┼─────────────────┼───────────────────────┘
       │             │                 │
  macOS AVFoundation 文件系统       本地模型/渲染进程
```

系统边界由四类数据贯穿。媒体源是录制得到的不可变输入，时间线是编辑意图，分析证据保存时间码与置信度，渲染结果是可再生成的交付物。任何一个交付物损坏，都不能反向破坏原始媒体和工程恢复点。

## 3. 模块分层

### 3.1 交互层

- `RecorderConfigurationViews` 负责显示器、窗口、区域、声音和摄像头配置。
- 录制完成页提供“自动整理这段教程”和四种内容模式入口。
- 编辑器保留制作、素材、字幕、AI 四个工作区。对照卡、章节、字幕、停顿和片尾都以时间线对象呈现。
- 设置页只暴露能力开关、默认预设、模型状态和诊断。插件的安装、模型路径和线程细节不进入普通用户主流程。

### 3.2 录制层

- `CameraRecorder` 管理 AVCapture 输入、视频帧、麦克风和系统声音。
- 视频写入、音频写入、工程自动保存和恢复分片分别拥有可恢复状态。
- `CameraBeautyPreviewProcessor` 只服务预览，`CameraBeautyRecordingProcessor` 只服务录制成片。两者共享 provider 契约，但不共享可变渲染状态。
- 采集回调只做轻量入队和时间码记录。分析和渲染不应在 `AVCaptureVideoDataOutput` 的 session queue 同步完成。

### 3.3 美颜与跟踪层

公共协议是 `CameraBeautyFaceProvider`。provider 输出统一的时间码、脸框、特征点、blendshape、变换矩阵、置信度和错误状态。

当前 provider：

- Vision provider，用于系统原生回退和兼容性路径。
- MediaPipe provider，已接入 478 点、52 个 blendshape 和变换矩阵，负责密集跟踪诊断。
- `CameraBeautySettings` 保存磨皮、提亮、色彩、脸型、眼鼻嘴、眉眼间距和法令纹等参数。
- `CameraBeautyRenderer` 当前以特征级局部网格和 Core Image 操作为主。478 点和 52 个 blendshape 进入 provider 与诊断，不等同于全量网格变形已经完成。

### 3.4 分析线程模型

```text
采集帧 ──> 最新帧槽/有界队列 ──> AnalysisWorker ──> 最新结果槽
   │                                  │
   └────────> PreviewProcessor <──────┘
   └────────> RecordingProcessor <────┘
```

规则如下：

- 分析队列只保留有意义的最新帧，旧帧可以丢弃，不能无界堆积。
- 结果必须按输入 PTS 判断年龄。超过阈值时旁路或安全保持，不能只看“最近一次分析完成”。
- 每帧记录 `analysisHit`、`resultAge`、`applied`、`held`、`bypassed` 和渲染耗时。
- UI 的“跟踪中”只表示分析链有输出，不能代替当前帧实际应用率。

### 3.5 Lumina 适配器

Lumina 作为独立可选后端，不直接替换现有 renderer。建议结构如下：

```text
LuminaBeautyProvider (Swift)
        │ C ABI
LuminaBridge.mm (Objective-C++)
        │ NV12 planes + CGL context
Lumina core / ONNX Runtime / bundled models
        │
Lumina output frame + diagnostics
```

- 只集成 Lumina core 的 MIT 部分。OBS 插件是 GPL-2.0-or-later，不能因为研究 OBS 滤镜就把 OBS 插件代码或 GPL 运行时打包进 SREC。
- 每条预览和录制链使用独立 session。一个 Lumina engine 的 `process` 必须固定在同一串行线程。
- 优先使用 NV12，避免从摄像头格式重复转换。参数更新可从 UI 线程进入线程安全快照，在 engine 线程应用。
- 模型和 ONNX Runtime 随 App 签名分发，禁止依赖用户另外安装。缺失、版本不符或初始化超时必须回退 Vision，并写入可读诊断。
- Lumina 当前公开 C API 自带检测与 478 点流程，暂不假设可以把 SREC 外部 Face Mesh 直接注入。外部 mesh 注入需要单独研究和 A/B 门禁。
- Lumina 当前 macOS 路径使用 CGL/OpenGL。OpenGL 只作为兼容适配层，长期路线是 Metal 纹理和 Metal compute。

### 3.6 自动编排层

`AutoOrganizePlanner` 接收媒体、时间码、转写、屏幕变化和用户要求，生成 `AutoOrganizeDraft`。草稿包含：

- 内容模式：教程、AI 产品介绍、口播录屏、项目介绍。
- 章节、步骤标签、字幕、停顿候选、自动运镜、片尾和包装片段。
- 每项建议的时间范围、证据来源、置信度、风险和可编辑参数。
- 原始输入版本、模型/规则版本、提示词和配方 ID，保证可复现。

草稿流程是 `分析 → 预览 → 用户修改/取消 → 一次应用 → 生成新时间线版本`。应用失败时保留原时间线和草稿，不做半应用。

### 3.7 插件与渲染层

插件适配器统一为：

```text
PluginManifest
  capability / version / license / model requirements
PluginAdapter
  prepare(input) -> preview(input) -> render(input) -> result
```

- HyperFrames 负责可选的动态对照图、章节过场和品牌卡。
- OpenMotion 负责片段级深度编辑，回填新版本并保留旧版本。
- Remotion 作为第二模板适配器，需按具体分发主体和商业用途核对许可。
- 原生包装提供无插件 fallback。插件失败只影响对应片段，不影响工程打开和基础导出。

## 4. 工程和数据一致性

工程包至少包含 `project.json`、媒体引用、时间线版本、分析证据、草稿、配方和导出记录。写入遵守：

1. 先写临时文件和校验值，再原子替换索引。
2. 每次应用生成版本号和操作日志，支持撤销、恢复和回滚。
3. 素材丢失、网络盘断连、磁盘不足和异常退出都进入可恢复状态，保留最后一致快照。
4. 导出使用快照，不直接读取可能被编辑中的对象。MP4 写入完成且可探测后才写入交付记录。

## 5. 关键状态机

### 录制状态

`idle → preparing → recording → paused → recording → finalizing → completed`

异常分支为 `recording/paused → recovering → ready-to-resume | recoverable-project | failed-with-artifacts`。磁盘不足、网络盘断连和多次暂停必须走同一恢复协议，不能静默丢片段。

### AI 编排状态

`empty → collecting → planning → preview-ready → editing → applying → applied`，任何阶段均可 `cancelled`。`applying` 必须幂等，重复点击不能重复插入包装。

### 插件状态

`unavailable → checking → ready → rendering → result | degraded | failed`。`degraded` 只影响插件片段，原生 renderer 继续可用。

## 6. 性能与可靠性门禁

### 录制门禁

- 30 FPS 录制不得因美颜或分析阻塞采集队列。
- 1080p 下连续 5 分钟无非预期掉帧，音视频时间戳单调。
- 30 分钟、磁盘接近满、网络盘断连、连续暂停/恢复和异常退出均可恢复或明确失败。
- 导出 MP4 可被 `ffprobe` 探测，画面、系统声和麦克风声轨与项目记录一致。

### 美颜门禁

- 真实真人视频验证脸命中率、结果年龄、实际应用率、旁路率、p50/p95 分析和渲染耗时。
- 快速转头、遮挡、离开/重新进入、侧脸和多人场景不能长期复用过期结果。
- 视觉 A/B 必须同时保存原图、效果图、差异图和参数快照。

### AI/插件门禁

- 草稿每个建议都有时间码和证据，可逐项取消或修改。
- 一次应用可撤销，重做和重新导出结果稳定。
- 插件不可用时，原生路径可独立完成编辑和 MP4 导出。

## 7. 构建、签名和回滚

- 版本由 `Resources/Info.plist` 统一声明，build number 单调递增。
- 模型、Framework、模板和许可证进入 App bundle 前做路径、散列和签名检查。
- 本机发布使用 AppOps standalone 流程。签名、公证、安装和运行验收分别记录，不把签名成功等同于功能通过。
- 每次重大版本创建 Git tag、安装包备份和可启动回滚包。当前可用基线包括 `srec-0.14.0-mediapipe-face-provider-final` 与 `srec-0.13.3-before-mediapipe`。

## 8. 当前架构风险与后续决策

| 风险 | 影响 | 处理顺序 |
| --- | --- | --- |
| 诊断显示跟踪中但当前帧没有实际套用 | 用户感知掉效，难以定位 | P0，先验证实际应用/旁路指标 |
| 录制渲染仍可能同步运行在采集回调 | 高分辨率或长录制掉帧 | P0，拆分录制渲染线程 |
| 478 点和 blendshape 尚未驱动全量变形 | 与专业美颜插件仍有差距 | P1，独立网格变形和回混 A/B |
| Lumina 未进入 SREC runtime | 尚未获得其滤镜效果 | P1，独立 bridge、模型打包和真人 A/B |
| OpenGL 兼容层长期维护成本 | macOS 图形栈演进风险 | P2，规划 Metal backend |
| OBS 真人 A/B 尚未完成 | 缺少外部参照 | P2，仅在本机具备 OBS 时执行 |

## 9. 架构验收输出

每个版本必须提交以下材料：版本和标签、变更范围、构建签名信息、自动化测试结果、真人视频报告、性能样本、失败现场、安装路径、回滚路径和已知边界。后续 Agent 不得只提交截图或“已启动”作为端到端完成证明。
