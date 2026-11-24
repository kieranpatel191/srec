# SREC × Lumina Beauty 集成研究

## 结论

Lumina Beauty 可以集成到 SREC，但它不是一个可以直接替换 `CameraBeautyRenderer` 的 Swift 滤镜文件。它是一套 C/C++ 美颜引擎，内部包含人脸检测、478 点关键点、OpenGL 离屏渲染、ONNX Runtime 模型和 YUV 帧转换。SREC 应把它作为可选的独立处理后端接入，先完成隔离桥接和 A/B 门禁，再决定是否成为默认引擎。

本次审查基于仓库提交 `f1472d581dab9706c8536e0decd46592f9045d44`，对应项目最新提交时间为 2026-10-27。仓库 README、C API、CMake、macOS CGL 上下文和核心渲染源码均已核对。

## Lumina 实际提供的能力

Lumina 的公开 C API 覆盖以下参数。

- 肤质处理，包括磨皮、美白、锐化、清晰度、美牙、黑眼圈和法令纹
- 美型处理，包括大眼、瘦脸、窄脸、颧骨、下颌、鼻翼、额头和缩头
- 色彩处理，包括色温、色调、饱和度、亮度、对比度和滤镜
- 风格妆，包括调色、口红、腮红、眉毛、眼影、眼线、睫毛、修容和粉底
- 背景虚化、图片替换、卡通头像和五个配饰槽位

参数均通过 `lumina_set_param` 设置，滤镜和风格妆还支持 JSON 素材文件。参数线程安全，单个引擎的帧处理调用必须固定在同一线程上。公开接口允许 I420、I420 多平面和 NV12 输入输出，可原地处理。来源是 [`include/lumina/lumina.h`](https://github.com/dinjufen/lumina-beauty/blob/f1472d581dab9706c8536e0decd46592f9045d44/include/lumina/lumina.h)。

Lumina 的渲染顺序是 YUV 转 RGB、模糊和保边处理、局部肤质处理、变形、背景合成、头像和配饰叠加，再转回 YUV。这个顺序适合做完整的摄像头成像链，能覆盖当前 SREC 中 Core Image 没有直接覆盖的妆容、背景和趣味包装。来源是 [`src/engine/LmPipeline.hpp`](https://github.com/dinjufen/lumina-beauty/blob/f1472d581dab9706c8536e0decd46592f9045d44/src/engine/LmPipeline.hpp) 和 [`src/engine/LmPipeline.cpp`](https://github.com/dinjufen/lumina-beauty/blob/f1472d581dab9706c8536e0decd46592f9045d44/src/engine/LmPipeline.cpp)。

## 和当前 SREC 的关系

SREC 当前已经有 MediaPipe 478 点和 52 个 blendshape provider，且预览、录制、编辑器预览和导出共用 `CameraBeautyFaceProvider`。Lumina 也包含自己的 Face Detector 和 Face Landmarks ONNX 模型，因此直接同时启用两个引擎会产生重复检测、重复模型内存和重复时间开销。

Lumina 当前的 C API 不接收外部 Face Mesh。它在 `lumina_process_*` 内部根据参数决定是否调用自己的检测器，随后自己构造 warp、局部区域和妆容图层。来源是 [`src/engine/LmEngine.cpp`](https://github.com/dinjufen/lumina-beauty/blob/f1472d581dab9706c8536e0decd46592f9045d44/src/engine/LmEngine.cpp) 和 [`src/engine/LmFaceDetector.cpp`](https://github.com/dinjufen/lumina-beauty/blob/f1472d581dab9706c8536e0decd46592f9045d44/src/engine/LmFaceDetector.cpp)。

因此有三种架构选择。

### 独立 Lumina 后端

SREC 的 `CameraBeautyEngine` 负责选择 `native`、`mediapipe`、`lumina` 和 `automatic`。选择 `lumina` 后，由 Lumina 独占检测和渲染，SREC 只负责帧调度、参数快照、预览显示、录制写入、诊断和回退。

这是第一阶段最稳妥的接入方式。它不需要改 Lumina 的内部算法，也不会把 SREC 的 MediaPipe 结果强行转换成 Lumina 私有结构。

### Lumina 渲染加 SREC 跟踪

SREC 先用 MediaPipe 得到 478 点和 blendshape，再把结果传给 Lumina 的渲染器。这个方案目前无法只靠公开 C API 实现，因为 Lumina 没有外部 landmark 注入接口。若要走这条路，需要在 MIT 核心上增加一组 C API，例如 `lumina_set_face_mesh`、`lumina_clear_face_mesh` 和 `lumina_process_with_tracking`，并让内部 `LmEngine` 跳过重复检测。

这条路线可以消除重复推理，也能让 SREC 的连续跟踪和 Lumina 的妆容、肤质、背景共享同一张脸，但需要维护一个 SREC 专用分支，并为 478 点索引、坐标系、遮挡和时间戳建立稳定协议。

### SREC 原生渲染加 Lumina 组件

只引入 Lumina 的 ONNX 模型、滤镜 JSON 或部分 shader 逻辑，继续由 SREC Core Image 或 Metal 完成渲染。这种方式会失去 Lumina 现成的完整管线优势，需要重新实现很多局部效果，维护成本最高，暂不建议。

## macOS 技术链路

Lumina 的 macOS 后端通过 CGL 创建独立的 OpenGL Core 3.2 离屏上下文，使用 FBO 和 GLSL shader 完成渲染。来源是 [`src/platform/mac/LmGLContext.cpp`](https://github.com/dinjufen/lumina-beauty/blob/f1472d581dab9706c8536e0decd46592f9045d44/src/platform/mac/LmGLContext.cpp)。

SREC 当前预览和导出使用 Core Image，摄像头帧通常以 `CVPixelBuffer` 进入处理链。推荐的桥接结构如下。

```text
AVCaptureVideoDataOutput
        │
        ▼
CameraFrameScheduler
        │  latest-only，有界队列，PTS 与 generation 校验
        ▼
LuminaSessionQueue
        │  一个 session 固定一个串行线程和一个 C++ engine
        ├─ CVPixelBuffer NV12 直接锁定 Y / UV 平面
        ├─ lumina_set_color_space 根据附件映射 BT.601 / BT.709 与 full / limited
        ├─ lumina_set_param 应用当前预设快照
        └─ lumina_process_nv12 输出到复用的 NV12 buffer
        │
        ├─ 预览：Metal / Core Image 转为显示用 BGRA
        ├─ 录制：交给现有 CameraRecorder 写入队列
        └─ 失败：原始帧旁路，并记录 engine、frame age、drop reason
```

Lumina 的 C API 明确要求同一引擎的处理调用在同一个线程。SREC 不能把同一个 `lumina_engine` 同时交给预览和录制，也不能在渲染线程外直接销毁它。推荐每个实时处理链一个 `LuminaSession`，录制链和预览链各自拥有独立实例，编辑器离线导出另建实例。

Lumina 当前默认 BT.601 全范围。SREC 的 1080p 摄像头不能无条件使用这个默认值，应从 `CVImageBuffer` 色彩附件和 `CMFormatDescription` 推断 BT.709 或 BT.601，以及 full range 或 video range，然后调用 `lumina_set_color_space`。否则肤色和亮度会出现整体偏差。

## 依赖和发布边界

Lumina 核心 SDK 是 MIT。OBS 插件目录是 GPL-2.0-or-later，因为它链接了 libobs，不能把 OBS 插件作为 SREC 的内置依赖。模型目录标注 Apache-2.0，ONNX Runtime 为 MIT。来源是 [`LICENSE`](https://github.com/dinjufen/lumina-beauty/blob/f1472d581dab9706c8536e0decd46592f9045d44/LICENSE)、[`plugins/obs/LICENSE`](https://github.com/dinjufen/lumina-beauty/blob/f1472d581dab9706c8536e0decd46592f9045d44/plugins/obs/LICENSE)、[`models/NOTICE.md`](https://github.com/dinjufen/lumina-beauty/blob/f1472d581dab9706c8536e0decd46592f9045d44/models/NOTICE.md)。

Lumina 的 CMake 会下载或接收 ONNX Runtime，并把 `libonnxruntime*.dylib`、四个 ONNX 模型和 `looks` 素材放在运行目录。SREC 的发布脚本需要把这些内容改成标准 App 资源布局，并对动态库、桥接库和 App 重新签名。不能依赖用户本机已有的 CMake、ONNX Runtime 或模型目录。

Lumina 使用 OpenGL 3.3 离屏渲染。Apple 明确说明 OpenGL 在 macOS 10.14 起已弃用，并建议新代码使用 Metal。Apple Silicon 仍可运行 OpenGL，但它不适合作为 SREC 长期唯一的 GPU 后端。来源是 [Apple Silicon 平台迁移说明](https://developer.apple.com/documentation/apple-silicon/porting-your-macos-apps-to-apple-silicon) 和 [OpenGL for OS X 说明](https://developer.apple.com/library/archive/documentation/GraphicsImaging/Conceptual/OpenGL-MacProgGuide/opengl_intro/opengl_intro.html)。

Lumina 的 ONNX Runtime 可以考虑 CoreML Execution Provider。ONNX Runtime 官方说明 macOS arm64 构建可包含 CoreML EP，并支持 CPU、GPU、ANE 和 ALL 等计算单元，但 Lumina 当前 CMake 只查找通用 `onnxruntime` 动态库，没有把 CoreML provider 作为可选策略暴露。第一版应先保持 CPU 基线，再单独构建 CoreML 版本做 A/B。来源是 [ONNX Runtime CoreML Execution Provider](https://onnxruntime.ai/docs/execution-providers/CoreML-ExecutionProvider.html)。

## SREC 需要的结构改造

### 统一引擎协议

新增 `CameraBeautyEngine` 协议，至少包含以下能力。

```swift
protocol CameraBeautyEngine: AnyObject, Sendable {
    var id: String { get }
    var displayName: String { get }
    var capabilities: CameraBeautyEngineCapabilities { get }
    func reset()
    func update(parameters: CameraBeautyParameterSnapshot)
    func process(_ frame: CameraBeautyFrameInput) -> CameraBeautyFrameOutput
}
```

`CameraBeautyFrameOutput` 需要带回 processed buffer、provider、face count、mesh point count、result age、analysis latency、render latency、fallback reason 和 frame PTS。UI 只读这些证据，不再用“最近一次分析成功”推断当前画面成功。

### Lumina C++ 桥接

建议新增独立 `ThirdParty/LuminaBeauty`，保持上游提交、许可证、模型和补丁记录。SREC 通过 Objective-C++ 的 `LuminaEngineBridge.mm` 暴露纯 C 或 Objective-C ABI，Swift 不直接持有 C++ 类型。桥接层负责：

- `CVPixelBuffer` 到 NV12 平面的锁定和 stride 映射
- 颜色空间附件转换
- `lumina_engine` 生命周期和串行线程归属
- 参数快照和 JSON look 资源加载
- OpenGL context 初始化失败时的明确错误
- 输出 buffer、尺寸变化、设备切换和 generation 重置
- 动态库与模型资源的 App 内路径解析

### 调度和旁路

实时链只允许一个待处理帧。处理超出当前 PTS 或超过实时预算时，当前帧直接旁路原始画面并记录一次 `staleFallback`，不能复用半秒前的人脸网格。预览结果年龄建议门限为 120 ms，录制门限建议为 100–150 ms，并在诊断中区分 `fresh`、`held`、`bypassed` 和 `noFace`。

### 参数和预设

Lumina 的参数需要映射为 SREC 的 `CameraBeautySettings`，不要把 Lumina 的枚举值直接暴露在 SwiftUI。预设可分为“日常自然”“镜头表现”“专业口播”“清晰妆容”和“关闭滤镜”。每个预设保存统一的 SREC 参数快照，包含引擎、版本、色彩空间、强度、look JSON 和可选背景资源。

### 编辑器和导出

录制时使用 Lumina 的实时输出作为摄像头轨道。导出时默认复用录制结果，用户选择“重新套用美颜”才在离线导出链创建 Lumina session。这样可以避免实时录制已经美颜后，导出又叠加一次造成双重处理。编辑器预览若需要实时改参数，应显示“预览结果”和“最终导出结果”是否同源。

## 分阶段落地方案

### 阶段一，先修当前实时跟踪的假健康状态

- 把预览 `maxResultAge` 从 450 ms 降到约 120 ms
- 诊断增加结果年龄、实际应用帧数、旁路帧数和最近一次应用 PTS
- “跟踪中”必须同时满足当前结果年龄、当前帧确实拿到 regions 和效果实际写入输出
- 增加快速转头、遮挡、离开画面和重新进入画面的回归

### 阶段二，隔离构建 Lumina

- 只构建 MIT 核心，不构建 GPL OBS 插件
- 固定 Lumina 提交、ONNX Runtime 版本和模型 SHA-256
- 生成 `LuminaBeautyBridge`，先用 I420/NV12 命令行 fixture 验证颜色、法令纹、瘦脸和背景
- 记录 CGL 创建、模型加载、GPU 渲染、回读和总帧耗时

### 阶段三，SREC 双引擎 A/B

- 使用同一真人镜头、同一分辨率、同一帧时间戳
- A 为当前 MediaPipe + SREC renderer
- B 为 Lumina 独立后端
- 比较人脸命中率、效果应用率、旁路率、结果年龄、渲染 p50/p95、色彩偏差、法令纹与瘦脸局部变化、内存和温升
- 连续运行 5 分钟后再决定默认引擎

### 阶段四，统一 UI

用户只看到“镜头效果”和预设。高级面板里显示“处理引擎”，允许选择自动、SREC 原生和 Lumina。用户不需要知道 ONNX、OpenGL、CGL 或模型路径。Lumina 专属的风格妆、背景和头像以能力卡片呈现，关闭卡片不会改变基础录制流程。

## 关键判断

Lumina 值得接入，因为它已经把美肤、美型、妆容、背景和趣味效果组织成完整的实时管线，覆盖面明显大于当前 SREC 的 Core Image 局部效果。

第一版不应把它和当前 MediaPipe 渲染链逐帧叠加，也不应直接集成 GPL OBS 插件。推荐先做独立 `lumina` 后端和严格 A/B，再决定是否为 Lumina 增加外部 Face Mesh 注入接口。长期方案应把 Lumina 的效果模型和参数协议保留，逐步把 OpenGL 渲染后端迁移为 Metal，避免 SREC 依赖已弃用的 OpenGL。
