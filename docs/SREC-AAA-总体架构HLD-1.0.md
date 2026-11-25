# SREC AAA 总体架构 HLD 1.0

更新时间为 2026-11-25。本文描述 SREC 当前实现应收敛到的工程架构，并明确现状和目标的差异。

## 1. 架构目标

SREC 的单一真源是工程时间线。录制媒体、分析证据、AI 草稿、插件渲染结果和导出交付都围绕工程版本组织，任何自动能力都必须可审阅、可撤销、可恢复。

基础录制路径必须独立于 AI、第三方渲染器和高级美颜。用户可以只录制、打开工程和导出 MP4。高级能力只增加结果，不得成为基础路径的启动依赖。

## 2. 系统上下文

```mermaid
flowchart LR
    User[用户]
    App[SREC macOS App]
    Capture[屏幕 / 摄像头 / 麦克风 / 系统声]
    AI[语义编排与本地分析]
    Beauty[原生 / MediaPipe / Lumina 引擎]
    Plugins[HyperFrames / OpenMotion / Remotion]
    Delivery[MP4 / 音频 / 工程包]
    User --> App
    Capture --> App
    App --> AI
    App --> Beauty
    App --> Plugins
    App --> Delivery
    Delivery --> User
```

## 3. 分层结构

```text
SwiftUI / AppKit UI
        │ 只提交意图，读取证据和状态
Application orchestration
        │ 录制生命周期、工程命令、审阅、应用和撤销
Domain contracts
        │ Project、Timeline、Evidence、Plan、Recipe、Engine、Delivery
Media services
        │ AVCapture、ScreenCaptureKit、AVAsset、Core Media
Analysis services
        │ Vision、MediaPipe、ASR、VAD、场景与指针证据
Render services
        │ Core Image、Metal、HyperFrames、OpenMotion、Remotion
Persistence and recovery
        │ .dogscproject、草稿、资源、版本、回滚、交付账本
Packaging boundary
        │ Framework、模型、动态库、许可证、签名和 App 资源
```

UI 不应直接持有 `lumina_engine`、`FaceLandmarker`、AVAssetWriter 或插件进程。所有外部能力通过协议和可序列化快照进入应用层。

## 4. 核心领域模型

### 4.1 工程和时间线

`ProjectStore` 持有工程包和版本，`EditorStore` 持有当前编辑状态，时间线是最终剪辑的单一真源。

工程至少包含以下版本关系。

```text
ProjectRevision
 ├─ sourceMediaRevision
 ├─ analysisEvidenceRevision
 ├─ orchestrationDraftRevision
 ├─ timelineRevision
 ├─ renderedAssetRevision[]
 └─ deliveryReceipt[]
```

任何外部渲染结果必须保存输入哈希、插件版本、模板版本、参数、父 revision 和输出哈希。新结果不可解码或健康检查失败时，回到上一份可播放 revision。

### 4.2 证据图

语音、字幕、指针、画面文字、人脸、场景和已有包装统一为带时间范围的 evidence。AI 只能引用 evidence ID 和时间范围，不能把没有证据的推测写入工程事实。

### 4.3 引擎协议

摄像头处理统一抽象为：

```swift
protocol CameraBeautyEngine: AnyObject, Sendable {
    var id: String { get }
    var capabilities: CameraBeautyEngineCapabilities { get }
    func reset()
    func update(parameters: CameraBeautyParameterSnapshot)
    func process(_ frame: CameraBeautyFrameInput) -> CameraBeautyFrameOutput
}
```

`CameraBeautyFrameOutput` 必须带有处理后的帧、provider、PTS、输入 generation、face count、mesh point count、result age、analysis latency、render latency、是否实际应用、是否旁路和失败原因。

## 5. 录制实时链路

```text
AVCapture / ScreenCaptureKit
        │
        ├─ writer queue：只负责按 PTS 写入，不等待 AI 和美颜
        ├─ preview scheduler：latest-only，替换旧帧
        └─ analysis scheduler：latest-only，有界队列
                         │
                         ├─ Vision / MediaPipe / Lumina session
                         └─ FaceRegion / processed frame / diagnostics
```

必须遵守以下约束。

- 每条处理链只有一个待处理帧，旧帧直接替换。
- 每个媒体 identity 或 generation 改变时清空分析结果、跟踪器和 pending frame。
- 结果以输入 PTS 与当前帧比较，不能用墙上时钟单独判断新鲜度。
- 预览结果年龄超过约 120 ms 时旁路原始帧。
- 录制结果年龄超过 100–150 ms 时旁路原始帧，不能堵塞 AVCapture 回调。
- “跟踪中”必须同时满足结果新鲜、当前帧拿到 regions、处理后的帧成功写入输出。
- 诊断至少记录 `fresh`、`held`、`bypassed`、`noFace`、`renderFailed` 和 `queueReplaced`。

当前预览已有独立 worker，但录制链仍应继续验证 Core Image 渲染是否完全脱离 AVCapture sessionQueue。

## 6. 摄像头美颜引擎结构

```text
CameraBeautyEngineSelector
        ├─ NativeCoreImageEngine
        ├─ MediaPipeProvider + SREC Renderer
        ├─ LuminaEngineBridge + LuminaSession
        └─ AutomaticPolicy
```

MediaPipe 负责高密度追踪和 52 个 blendshape。Lumina 作为独立后端时由 Lumina 独占检测和渲染，不能把同一个 engine 同时交给预览和录制，也不能在不同线程调用同一个 engine。

### Lumina 目标链路

```text
CVPixelBuffer NV12
        │ 读取 stride、BT.601/709、full/limited range
        ▼
LuminaSessionQueue
        │ C++ engine + 单一串行线程 + CGL context
        ├─ lumina_set_param / lumina_set_look_json
        ├─ lumina_process_nv12
        └─ output NV12 buffer
        │
        ├─ 预览转显示格式
        ├─ 录制交给 writer
        └─ 失败旁路原始帧并记录 reason
```

Lumina 核心 SDK 是 MIT，模型为 Apache-2.0，OBS 插件为 GPL-2.0-or-later。SREC 只能集成核心 SDK，不能直接集成 OBS 插件。OpenGL/CGL 作为短期后端，长期应预留 Metal 迁移层。

## 7. 自动编排链路

```text
ProjectSnapshot
    │
    ├─ LocalSpeech / VAD / pointer / scene evidence
    └─ existing timeline / recipes / user prompt
            ▼
AutoOrganizePlanner
            ▼
AutoOrganizeSemanticAI
            ▼
ReviewableDraft
            │ 用户逐项修改、勾选、取消
            ▼
ApplicationTransaction
            │ token、revision、撤销回执
            ▼
EditorStore / Timeline
            ▼
HyperFrames / OpenMotion / Remotion adapters
            ▼
CompositionHealthCheck → Delivery
```

AI 输出必须先落到草稿，应用时检查工程 revision 和 evidence 仍然有效。插件只处理已确认片段，SREC 持有时间线和撤销权。

## 8. 插件适配器

所有第三方能力遵循同一契约。

```swift
protocol SRECPluginAdapter: Sendable {
    var manifest: PluginManifest { get }
    func prepare(for request: PluginRequest) async throws -> PluginSession
    func render(_ session: PluginSession) async throws -> RenderedAsset
    func cancel(_ session: PluginSession) async
}
```

适配器必须声明版本、许可证、输入格式、输出格式、资源依赖、是否可离线和失败回退。运行时不可用时保留上一次可播放结果，不能让基础导出失败。

## 9. 数据一致性和恢复

- 录制写入使用独立 recovery journal，状态包含 preparing、recording、paused、finalizing、completed 和 failed。
- 工程保存采用临时文件、校验、原子替换和旧版本保留。
- 自动编排应用使用 compare-and-apply token，工程变化后拒绝旧草稿覆盖新时间线。
- 导出先写临时文件，再读回视频轨、音频轨、时长、解码错误和文件大小，最后登记 delivery receipt。
- 任何失败都必须保留源媒体、旧工程和旧渲染结果。

## 10. 诊断和质量门禁

### 实时门禁

| 指标 | 预览目标 | 录制目标 |
| --- | ---: | ---: |
| 结果年龄 p95 | ≤120 ms | ≤150 ms |
| 分析 p95 | ≤33 ms | 不阻塞写入 |
| 旁路率 | 快速移动时可升高，但有明确原因 | 不因分析阻塞而丢写入 |
| 时间戳 | 单调 | 单调 |
| 失败行为 | 原始帧旁路 | 原始帧旁路 |

### AI 和包装门禁

- 每个候选有 evidence IDs 和 confidence。
- 低证据候选默认不勾选。
- 应用前可预览，应用后可撤销。
- 外部渲染结果可解码，源文件、版本和哈希齐全。
- 直接导出不依赖插件、网络或模型服务。

## 11. 发布和依赖布局

发布包必须将 Framework、ONNX Runtime、模型、字体、looks、插件 runtime 和许可证放入标准 App 资源布局。禁止读取源码仓库 `.build`、临时目录或用户本机 PATH 中的模型和动态库。

每个依赖记录 URL、固定版本、commit、SPDX、NOTICE、SHA-256、是否随包和是否可选。发布顺序为构建、静态检查、签名、deep verify、安装、启动、运行时加载路径确认、回滚包保留。

## 12. 分阶段实施

1. 收敛实时跟踪诊断和录制处理调度，解决截图中“显示跟踪中但实际掉”的问题。
2. 建立统一 `CameraBeautyEngine` 和 `CameraBeautyFrameOutput`，保留现有 Vision/MediaPipe 行为。
3. 以 Objective-C++ bridge 接入 Lumina 核心，先做隔离 fixture 和独立 A/B。
4. 将 Lumina 参数映射为 SREC 预设和高级调节，不把 C 枚举直接暴露给 UI。
5. 通过 5 分钟真人长跑、侧脸、遮挡、温升、导出和回滚门禁后，才决定是否进入 automatic。
6. 最后再考虑将 Lumina 的 OpenGL 后端迁移为 Metal，避免一次性重写影响交付。
