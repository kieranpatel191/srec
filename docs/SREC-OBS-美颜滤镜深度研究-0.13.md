# SREC × OBS 美颜滤镜深度研究 0.13

**核查日期** 2026-11-24  
**范围** macOS Apple Silicon 可用的 OBS 美颜滤镜、开源人脸美型实现，以及当前 SREC 摄像头美颜链路。  
**结论性质** 下面的“事实”来自仓库源码、项目许可证或项目文档。“建议”是面向 SREC 的工程取舍。  
**本次交付** 只新增本研究文档，没有修改 SREC 业务代码。

## 先看结论

1. SREC 已有可复用的产品骨架。`CameraBeautySettings` 保存归一化参数，`CameraBeautyRenderer` 统一处理预览、编辑和导出，Vision 负责检测，`CameraBeautyTracker` 负责连续帧，预览处理器用单个待处理样本避免队列堆积。这一层与 OBS 项目中“渲染线程与分析线程解耦、始终处理最新帧”的方向一致。
2. SREC 当前的主要短板在几何表达和遮罩可观测性。脸型、下颌、眼睛、鼻子、嘴唇最终仍以多个 `CIBumpDistortion` 叠加完成，脸部边界已经支持 `faceContour` 多边形但缺少局部 warp 控制点，眼眉唇保护仍主要是矩形转椭圆，`landmarks` 仍是鼻部的少量 `CGRect` 摘要。它能做保守的实时修饰，距离可控的下颌线、鼻翼、眼距、眼高和下巴长度还有一层局部网格变形。
3. 第一阶段不应把 GPL 的 OBS 插件代码直接并入 MIT 的 SREC。可以借鉴公开的参数、队列、遮罩、降级和验收策略，按 SREC 的 Core Image 与 Vision 架构重写。MIT 项目可在保留版权与许可证文本的前提下评估复用，Apache-2.0 模型还需要记录 NOTICE、版本与哈希。
4. 最值得先落地的是两件事。其一是把几何遮罩、肤色遮罩、特征保护遮罩和诊断预览分开。其二是把 Vision 分析移到有界的 latest-frame worker，并给检测质量、分析尺寸、陈旧结果和模型失败提供状态。这样可以在不引入 MediaPipe 的前提下解决实时性和可解释性问题。

## 核查对象与许可证

| 项目 | 平台与实现 | 许可证事实 | 可借鉴内容 | SREC 采用边界 |
| --- | --- | --- | --- | --- |
| [wtnl-zhi/obs-beauty-filter](https://github.com/wtnl-zhi/obs-beauty-filter) | OBS 31+，Windows x64 与 Apple Silicon macOS。C/C++ 原生 OBS filter，MediaPipe Face Landmarker 分析，GPU shader 合成 | 仓库源文件标注 GPL-2.0-or-later。MediaPipe 0.10.35、模型元数据和 OpenCV 的第三方许可单独记录 | latest-frame 有界队列、双 staging surface、质量档位、特征保护、陈旧轨迹失效和 mask 诊断 | 只借鉴架构和参数语义。GPL 源码、libobs 绑定和模型包不能直接并入 MIT 应用 |
| [wdominik/beauti](https://github.com/wdominik/beauti) | OBS filter，C++20。BlazeFace、Retouch U-Net、Skin Segmentation、FaceMesh，可选 Iris。GPU 六阶段合成 | GPL-3.0-or-later。第三方模型和依赖另有记录 | 低到极高预设、处理设备、分析尺寸、目标帧率、150 ms 滑杆 ramp、丢脸 300 ms 保持后淡出、状态面板 | 采用行为契约与状态设计，重新用 Vision/Core Image 实现。GPL 代码不直接复制 |
| [yasunari01/obs-filters](https://github.com/yasunari01/obs-filters) | C、HLSL、CMake。`SkinSoft` 是独立 OBS 原生滤镜 | 每个插件目录带 GNU GPL v2 `LICENSE` | HSL 肤色窗口、圆环色相距离、Mask Softness、Detail Protection、Texture Restore、Show Mask | 只采用算法思路和控件命名。源码和 effect 文件保持隔离 |
| [wuxiwuhen/obs-beauty-filter](https://github.com/wuxiwuhen/obs-beauty-filter) | MIT。Lua OBS shader，macOS OBS 30.x 测试。五个 GPU pass | MIT | 双向可分离高斯、YCbCr 肤色窗口、Sobel 边缘保护、伽马提亮、加载失败自动 passthrough | 适合作为低依赖 fallback 参考，不提供脸型几何 |
| [arraypress/swift-face-beauty](https://github.com/arraypress/swift-face-beauty) | MIT。Swift、Vision、Core Image，实时预览与导出共用 builder，支持 Codable 与 keyframe | MIT | 眼睛放大、瘦脸、鼻子缩窄、眼下提亮、牙齿美白、唇色、腮红、眉形、眼镜模式。通过 fused Metal CIWarpKernel，Core Image distortion 作为 fallback | 参数和数据结构可直接作为 Swift 侧参考，需按 SREC 的时间线和坐标约定重做 |
| [Ekaghni/facetweak](https://github.com/Ekaghni/facetweak) | MIT。MediaPipe 478 点映射到 68 点，CPU 图片与 CLI，不是视频运行时 | MIT | 眼睛、眉毛、鼻子、嘴唇、脸型和下巴的细分参数。局部高斯式 falloff，强度 0.2 到 0.5 通常较自然 | 适合作为参数目录和默认值研究，不可直接推导实时性能 |
| [ctbot000/face-beautifier](https://github.com/ctbot000/face-beautifier) | MIT。浏览器 WebGL2。478 landmarks、One Euro landmark filter、mask 与 warp shader、自测 | MIT | `slim`、`chin`、`eyes`、`nose`、`lips` 控件，Custom preset，Show Mask，局部控制点，位移上限 0.45r | 适合借鉴网格控制点、时序滤波、mask 自测和位移上限 |
| [leporel/obs-face-autoframe](https://github.com/leporel/obs-face-autoframe) | MIT 插件源码，降采样检测、忙时跳过、死区、移动与缩放平滑、速度限制和预测。当前主要面向 Windows/NVIDIA | 插件源码 MIT，但构建模板与 libobs 仍存在 GPL 边界 | 跟踪状态机、稳定 ID、调试视图和 SDK 缺失时 passthrough | 只借鉴状态机和失败处理，不把构建链或 libobs 依赖带入 SREC |
| [chfeizy/obsBeauty](https://github.com/chfeizy/obsBeauty) | Apple Silicon macOS 与 Windows，OBS 31.1.2，GPU 推理与美颜/背景能力 | 当前 GitHub 仓库没有发现 LICENSE 文件 | 可作为产品形态观察样本 | 无许可证依据，不复用源码、模型或资源 |

许可证和版本以核查日的公开仓库为准。上游提交、模型下载地址和 OBS API 可能变化，正式集成前应重新锁定 commit、许可证文本和依赖哈希。

## 参考项目的源码架构

### wtnl-zhi 的 OBS 原生 filter

它把 OBS 的 `obs_source_info` filter 生命周期、GPU effect 和人脸分析拆开。P0 是实时 shader 链，负责磨皮、提亮、红润和锐度。P1 在独立 worker 中完成 MediaPipe 初始化、模型推理、紧凑 landmark 转换、帧桥接和人脸跟踪。渲染路径不等待 GPU readback 或推理结果，分析线程只保留最新帧。双 staging surface 限制了 GPU 到 CPU 的往返成本，模型失败时保持原图或逐渐回退原图。

它的默认质量档位是 Auto 256 px、10 fps，Compatible 192 px、6 fps，High 384 px、15 fps。最多处理四张脸，检测上限为八张。遮罩由脸部区域与眼睛、嘴部保护区域组成，遮罩边缘支持 feather 和诊断预览。项目文档推荐的滤镜顺序是摄像头、advanced beauty、background removal、color correction、output。这个顺序的理由是美颜的脸部分析和肤色遮罩应尽量读取未经大幅色彩变换的画面。

源码和开发规格可读 [src/obs-beauty-filter.c](https://github.com/wtnl-zhi/obs-beauty-filter/blob/main/src/obs-beauty-filter.c)、[src/face_inference_worker.h](https://github.com/wtnl-zhi/obs-beauty-filter/blob/main/src/face_inference_worker.h)、[src/face_tracker.h](https://github.com/wtnl-zhi/obs-beauty-filter/blob/main/src/face_tracker.h) 和 [OBS_BEAUTY_PLUGIN_DEV_SPEC.md](https://github.com/wtnl-zhi/obs-beauty-filter/blob/main/docs/OBS_BEAUTY_PLUGIN_DEV_SPEC.md)。

### wdominik 的 beauti

它把渲染线程职责限定为准备输入、readback、接收结果、上传 map、GPU compose 和 present。worker 负责 BlazeFace、U-Net、皮肤分割、FaceMesh 与可选 Iris。队列有界，设置或媒体代次改变时通过 generation 使旧结果失效。最大的人脸进入分析，眼睛 map 会在 Iris 不可用、眼睛闭合或置信度不足时跳过。

它把“效果强度”和“处理设置”分开。低、中、高、极高和手动预设只写效果值，不改变分析尺寸和设备。处理设置包含 384 或 512 px retouch、256 px skin mask、960、1280 或 1920 的分析尺寸、Apple/Core AI/NVIDIA/CPU 设备和 1 到 60 fps 目标值。滑杆使用约 150 ms ramp，结果丢失最多保留约 300 ms，再淡出回原图。状态栏显示分析尺寸、实际帧率、延迟和阻塞原因。

源码结构和线程边界见 [ARCHITECTURE.md](https://github.com/wdominik/beauti/blob/main/docs/ARCHITECTURE.md)，OBS 收尾和打包边界见 [FINISHING-OBS.md](https://github.com/wdominik/beauti/blob/main/docs/FINISHING-OBS.md)。

### SkinSoft 的肤色遮罩

`SkinSoft` 不把整张脸直接模糊。它先在 HSL 中以色相中心、色相范围、饱和度和亮度范围生成肤色 mask，再以 mask softness 过渡。Detail Protection 通过原图和模糊图的边缘差异保护眼睛、鼻翼和发丝，Texture Restore 把原始纹理按比例混回。Show Mask 让用户先检查遮罩，再调整平滑强度。项目文档建议在肤色处理前读取原始色调，后续再做色彩平衡。

实现见 [skinsoft-filter.c](https://github.com/yasunari01/obs-filters/blob/main/skinsoft-filter/src/skinsoft-filter.c) 和 [skinsoft.effect](https://github.com/yasunari01/obs-filters/blob/main/skinsoft-filter/data/effects/skinsoft.effect)。

### MIT Swift 与 WebGL 参考

`swift-face-beauty` 将 Vision landmark 映射到 `FaceBeauty` Codable 数据，再由一个 builder 同时服务 live preview 和 export。几何 warp 只使用眼睛、脸部和鼻子区域，颜色效果则使用独立 mask。它提供 subtle、natural、glam 预设，旧 JSON 缺字段时回填默认值，眼镜模式会缩小眼睛变形和提亮强度。

`face-beautifier` 把 478 点转换成脸部、眼睛、鼻子和嘴唇的 shader uniform。下颌由五个左右对称的局部控制点拉向脸中线，下巴沿脸部轴线移动，鼻翼向鼻中点移动。位移限制在局部半径的 0.45 倍以内，防止逆向映射折叠。landmark 使用 One Euro filter，脸部出现和消失都用 presence 渐变。自测覆盖 neutral identity、mask isolation、位移、瘦脸方向、One Euro lag/beta 和预设 uniform 是否有限。

可读 [FaceBeauty.swift](https://github.com/arraypress/swift-face-beauty/blob/main/Sources/FaceBeauty/FaceBeauty.swift)、[FaceBeautyWarp.swift](https://github.com/arraypress/swift-face-beauty/blob/main/Sources/FaceBeauty/FaceBeautyWarp.swift)、[face-beautifier/warp.js](https://github.com/ctbot000/face-beautifier/blob/main/src/warp.js) 和 [face-beautifier/onefilter.js](https://github.com/ctbot000/face-beautifier/blob/main/src/onefilter.js)。

## SREC 当前链路

### 代码入口和已有能力

| 层 | 当前实现 | 事实依据 |
| --- | --- | --- |
| 参数与持久化 | `CameraBeautySettings` 在 `Sources/RecorderCore/CameraBeauty.swift` 中保存 0 到 1 的 smoothing、whitening、brightness、warmth、contrast、clarity、faceSlimming、jawline、eyeEnlarge、noseWidth、lipFullness、nasolabialSoftening、browEyeDistance、chinLength。缺失字段按旧格式默认值解码，已有 natural、cameraReady、custom | [CameraBeauty.swift](../Sources/RecorderCore/CameraBeauty.swift) |
| Vision 检测 | `CameraBeautyRenderer.detectFaces` 使用 `VNDetectFaceLandmarksRequest`，保存双眼、双眉、outer lips 的保护矩形，保存 nose、noseCrest 的矩形摘要，并保存 faceContour 的归一化点列 | [CameraBeautyRenderer.swift](../Sources/DogSCApp/CameraBeautyRenderer.swift) |
| 几何与色彩 | `apply` 先调用 `applyGeometry`，再建立 full face mask、皮肤色彩 mask 和局部法令纹 mask。最终以 `geometryBase` 保留几何结果，再通过皮肤 mask 叠加色彩处理 | [CameraBeautyRenderer.swift](../Sources/DogSCApp/CameraBeautyRenderer.swift) |
| 几何算子 | 每张脸依次应用 `CIBumpDistortion`。当前有脸部中心、下颌、双眼、鼻中心、嘴唇、眉眼和下巴局部 bump | [CameraBeautyRenderer.swift](../Sources/DogSCApp/CameraBeautyRenderer.swift) |
| 遮罩 | 优先用 faceContour 多边形作为边界，缺少轮廓时回退到 face ellipse。protectedRegions 以椭圆扣除眼、眉、唇。肤色通过固定 `CIColorCube` 再与 face mask 相乘 | [CameraBeautyRenderer.swift](../Sources/DogSCApp/CameraBeautyRenderer.swift) |
| 实时预览 | `CameraBeautyPreviewProcessor` 使用独立 serial queue、单个 pending sample 和 revision。新帧覆盖旧帧，开关变化会丢弃旧 pending 和旧 revision | [CameraBeautyPreviewProcessor.swift](../Sources/DogSCApp/CameraBeautyPreviewProcessor.swift) |
| 时序跟踪 | `CameraBeautyTracker` 使用 Vision sequence tracking 和周期性检测。`CameraBeautyContinuity` 在脸部局部坐标中平滑特征，遮挡约 0.4 秒后开始淡出，约 0.7 秒且透明度足够低时移除 | [CameraBeautyTracking.swift](../Sources/DogSCApp/CameraBeautyTracking.swift) |
| 导出 | `DirectExportPipeline` 为摄像头时间线复用 `CameraBeautyTracker`，把 `CameraBeautyFrame` 传给共享合成器，预览和导出共用 renderer | [DirectExportPipeline.swift](../Sources/DogSCApp/DirectExportPipeline.swift) |

### 当前滤镜顺序

```text
输入 CIImage
  ↓
Vision 检测或已有 tracker 区域
  ↓
局部几何 warp
  ↓
full face mask 合成，得到 geometryBase
  ↓
全脸磨皮与法令纹局部磨皮
  ↓
肤色 mask 内的美白、亮度、暖色、对比度和清晰度
  ↓
以 geometryBase 作为背景的最终 mask 合成
  ↓
预览 CVPixelBuffer 或导出帧
```

这条链路已经解决了一个容易出现的错误。眼睛、眉毛和嘴唇不应因肤色处理而重新从原始帧涂回去，否则眼睛和嘴唇的几何结果会被抹掉。当前实现把几何结果保留在 `geometryBase`，皮肤 mask 只控制色彩和肤质处理。这个分层应保留。

### 当前仍然存在的结构性限制

- `landmarks` 目前是 nose、noseCrest 的 `CGRect` 摘要，`faceContour` 已经保存为点列并用于脸部边界。它还没有转成沿脸部轮廓分布的局部 warp 控制点，因此 `jawline` 仍是一个下颌中心 bump，不能像五点控制器那样分别收窄左右下颌。
- `CIBumpDistortion` 适合轻量、保守、GPU 友好的局部变形。多次叠加会让参数之间互相影响，脸部中心、眼睛、鼻子和嘴唇的半径也会重叠。鼻宽目前已有鼻与鼻梁两个矩形的中点，但仍是“鼻区域放大或缩小”的近似，不等于鼻翼宽度或鼻梁宽度的独立控制。
- 皮肤遮罩来自固定 `CIColorCube`，缺少像 SkinSoft 那样的色相、饱和度、亮度阈值、边缘保护、纹理回混和 Show Mask。不同肤色、彩灯和背景色下，遮罩质量还不能从面板观察。
- Vision 检测在 SREC 的 beauty queue 或导出视频队列内完成。预览已有 latest pending sample，但分析本身还没有独立的有界 worker 和质量档位。高分辨率或多脸场景可能让美颜处理队列出现延迟。
- 当前测试重点是设置解码、旧字段兼容、预设匹配和参数范围，另有非零 `CIImage.extent.origin` 的渲染 smoke test。几何 identity、位移方向、mask isolation、连续帧 jitter、丢脸淡出和预览导出一致性仍需要更强的图像级断言。

## 参数与遮罩设计建议

### 参数分层

建议把参数分成三个组，并继续保持所有持久化强度为 0 到 1。

| 组 | 首批参数 | 几何或图像定义 | 需要的保护 |
| --- | --- | --- | --- |
| 肤质与色调 | smoothing、whitening、brightness、warmth、contrast、clarity、nasolabialSoftening | 只作用于皮肤与局部柔化 mask | 眼、眉、鼻孔、嘴唇、头发高频边缘和背景 |
| 脸型 | faceSlimming、jawline、chinLength | 脸部轮廓控制点的法向位移，下巴沿脸部轴线移动 | 脸外背景、耳朵、头发边缘，位移上限 |
| 局部五官 | eyeEnlarge、browEyeDistance、noseWidth、lipFullness | 眼睛、鼻翼、鼻梁、唇部各自的局部网格 warp | 眼球高光、牙齿、鼻孔、唇线和嘴外皮肤 |

第二批可考虑 eyeDistance、eyeHeight、eyeOpenness、noseBridge、nostrilWidth、nostrilHeight、lipWidth、lipGap、browLift 和 foreheadSize。`facetweak` 的 23 个参数说明用户确实能理解这些独立维度，但实时加入的每一个维度都需要对应 landmark、遮罩、位移方向和时序测试。

### 五类遮罩

1. `faceBoundaryMask` 只确定效果可进入脸部的大范围边界。它可由 face contour 填充并 feather，不应继续只依赖固定椭圆。
2. `skinMask` 从肤色和亮度生成柔和区域。可以参考 HSL 或 YCbCr 窗口，加入圆环色相距离、mask softness 和曝光归一化。
3. `featureProtectionMask` 保护眼睛、眉毛、鼻孔、唇线、牙齿、发际线和眼镜。保护区域需要由 landmark 点集生成椭圆或多边形，而不是所有特征共用相同矩形膨胀。
4. `geometryROIMask` 限制每个 warp 的作用半径。下颌和鼻翼不应共享脸部中心的半径。
5. `diagnosticMask` 在开发和高级设置中显示 face、skin、feature、geometry 四层。用户可以先看遮罩，再调强度，排查错脸、串色和背景污染。

### 几何 warp 的落地顺序

建议先做可验证的四项。瘦脸使用左右脸颊轮廓点向脸部中线的受限位移，下颌线用左右至少两到三组局部控制点，下巴用脸部中轴上的纵向控制点，眼睛放大继续保留双眼中心但改为眼轮廓半径。鼻宽先拆成鼻翼左右点向鼻中线的水平位移，鼻梁另设独立参数。每一个局部 warp 的最大位移可先限制为局部半径的 0.45 倍，避免逆向映射折叠，这个上限来自 MIT `face-beautifier` 的自测约束。

不要把 `CIBumpDistortion` 直接删掉。它可以作为无完整 mesh、低质量模式或 landmark 不完整时的 fallback。完整 mesh 可在高质量模式逐步加入，避免一次性扩大运行时和测试面。

## 时序稳定和隐藏状态机

### 外部项目中值得采用的状态

OBS 参考项目把“检测不到脸”“上一帧结果仍可用”“结果陈旧”“模型失败”“设置代次变化”作为独立状态，而不是把它们都当成空数组。`beauti` 的 300 ms 保持后淡出和 `obs-beauty-filter` 的 stale timeout 是可量化的用户体验约束。`face-beautifier` 的 One Euro filter 说明 landmark 的速度自适应滤波比固定平均更适合快速转头和静止讲话。

### SREC 当前状态机

当前 `CameraBeautyTracker` 已有以下边界。

```text
媒体或设置 identity 改变
  → 清空 Vision sequence、track、continuity 和缓存
首次检测到人脸
  → 新建 track，首帧或重新开始时设置透明度
连续帧
  → tracker 提供位置变化，周期性 Vision detection 更新脸部和特征目标
短暂丢脸
  → 保留上一目标，平滑位置与特征，约 0.4 秒后开始淡出
持续丢脸
  → 约 0.7 秒后移除透明度接近零的 track
```

预览处理器另有一个 `pending sample → serial beauty queue → revision 检查` 状态机。开关切换会使旧输出失效，拖动强度时不主动清空正在显示的结果。这个策略值得保留。

### 建议补齐的状态和指标

- 为分析 worker 增加 `generation` 和 `frameID`，旧模型结果即使晚到也不能覆盖新设置或新媒体。
- 用 `NoFace`、`Candidate`、`Stable`、`Occluded`、`Fading`、`Failed` 表示轨迹状态。渲染器只读取状态允许的最近结果。
- 记录检测时间、分析尺寸、最近结果年龄、置信度、处理耗时、跳帧数和当前质量档位。状态应能在 Show Mask 或诊断面板中看到。
- 参数拖动使用约 150 ms 的强度 ramp，检测点使用速度自适应平滑，几何位移使用上限和每帧速度限制。这样可以分别控制“用户调节的连续性”和“脸部跟踪的连续性”。
- 模型失败、Vision 异常、mask 构建失败和输出 buffer 失败都回退到原始帧。不得产生黑帧或半张脸的几何结果。

## SREC 差距矩阵

| 能力 | 当前事实 | 差距判断 | 优先级 |
| --- | --- | --- | --- |
| native macOS 路径 | Swift、Vision、Core Image、共享预览与导出 renderer 已存在 | 架构方向正确，不需要先换 OBS 或 MediaPipe | 保留 |
| 参数模型 | 14 个归一化强度，旧 JSON 容错，natural/cameraReady/custom 已有 | 缺少质量、检测频率、分析尺寸、诊断开关和强度 ramp 的独立设置 | P1 |
| 线程与队列 | 预览 latest pending，串行 beauty queue。导出有独立视频队列 | Vision 分析仍和单个美颜渲染作业绑定，没有独立 latest-only inference worker | P1 |
| 脸部特征 | Vision 双眼、双眉、outer lips 保护，nose、noseCrest 以矩形摘要保存，faceContour 以归一化点列保存 | 缺少鼻翼、眼轮廓、唇轮廓等局部点集和稳定的几何控制点，无法精确表达鼻翼、下颌和下巴 | P1 |
| 几何变形 | 多个 `CIBumpDistortion`，有 face、jaw、eye、nose、lips、brow、chin | 叠加变形耦合，边界和局部方向不够可控 | P1 |
| 脸部边界 | 有 faceContour 时使用多边形并 feather，缺少轮廓时回退到 face ellipse | 轮廓点尚未参与局部 warp，侧脸、遮挡和发际线场景仍需图像回归 | P0 |
| 皮肤 mask | 固定 `CIColorCube` 与 face mask 相乘 | 缺少可调 HSL/YCbCr、边缘保护、纹理回混和 Show Mask | P0 |
| 特征保护 | 眼、眉、唇 protected rectangles 转椭圆扣除 | 鼻孔、牙齿、眼镜和高光还没有独立保护层 | P1 |
| 丢脸处理 | 约 0.4 秒后淡出，约 0.7 秒移除 | 有基础约束，需补失败状态、统计和图像级回归 | P0 |
| 多脸策略 | `detectFaces` 可返回多张脸，当前 geometry 对每个 region 迭代 | 缺少主脸选择、最大处理数、远脸降级和多脸性能指标 | P2 |
| 诊断 | 没有 OBS 风格的 mask、分析尺寸、结果年龄和阻塞原因面板 | 现场调参和问题定位成本高 | P0 |
| 许可证 | SREC README 与 LICENSE 为 MIT | GPL OBS 项目不能直接复制，MIT/Apache 复用需保留通知和依赖记录 | P0 |
| 验证 | 已有设置和预设测试，另有非零 extent 的渲染 smoke test | 几何方向、mask isolation、时序和预览/导出一致性未形成完整门禁 | P0 |

## 可落地改进排序

### P0 先稳住现有实现

1. **图像级回归**。加入零强度 identity、瘦脸方向、眼睛放大方向、鼻宽方向、下巴长度方向、geometry ROI isolation、skin mask isolation、非零 `CIImage.extent.origin`、丢脸淡出和 renderer passthrough 测试。测试输入使用可控的彩色几何图和一组授权肖像，不把 Vision 是否识别测试图片作为唯一前提。
2. **诊断遮罩**。把 face boundary、skin、feature protection 和 geometry ROI 输出成可开关的叠加层。至少显示最近结果年龄、检测次数、跟踪状态和渲染耗时。
3. **保留原图降级**。检测失败、Vision 异常、遮罩为空、Core Image filter 失败和输出 buffer 失败时直接输出原始帧。旧结果必须按年龄淡出，不能无限期复用。
4. **收紧几何安全边界**。每个局部 warp 设半径、强度和单帧位移上限。优先防止背景被拉动、眼球高光变形和鼻孔折叠。
5. **把许可证和依赖记录写进工程台账**。即使第一阶段只使用 Apple Vision，也应为未来的 MediaPipe、模型和 shader 依赖预留 URL、版本、SPDX、NOTICE、哈希和分发位置字段。

### P1 增加质量和可控性

1. **独立 Vision 分析 worker**。输入采用有界 latest-frame 队列，分析分辨率可选 256、384、512 或按画面尺寸自适应。worker 输出带 generation、source identity、timestamp、置信度和局部 landmark，渲染线程只读取最近合法结果。
2. **从矩形摘要升级到点集或轻量 mesh**。优先保留 faceContour、nose、noseCrest、左右眼轮廓、唇轮廓和眉轮廓的 face-local normalized points。下颌线先做左右各两到三组控制点，再扩展到 forehead、鼻翼和嘴角。
3. **拆分肤色 mask**。保留当前 `CIColorCube` 作为快速默认路径，同时加入 HSL 或 YCbCr 阈值、softness、detail protection 和 texture restore。Show Mask 只做诊断，不改变录制输出。
4. **效果预设与处理预设分开**。继续保留 natural、cameraReady、custom。新增轻量、标准、高质量的分析档位，避免用户选择更强美颜时意外改变推理分辨率或线程行为。
5. **加入强度 ramp 和性能面板**。参数调节约 150 ms 过渡，处理面板显示实际分析 fps、延迟和最近一帧年龄。

### P2 再扩大模型和参数面

1. 在 Vision 点集稳定后，再评估 MediaPipe 478 landmarks、Face Mesh 和 Iris。需要单独做模型许可、包体、设备加速和离线分发评估。
2. 引入多脸策略。主脸按面积和中心距离选择，远脸降低分析频率，最多处理数和优先级写入设置与状态。
3. 在 mesh warp 稳定后加入 eyeDistance、eyeHeight、noseBridge、nostrilWidth、lipWidth、browLift 和 foreheadSize。每个参数都要有 neutral identity、方向、边界、时序和遮罩回归。
4. 如需“我的配方”或时间线可变美型，再把参数 keyframe 作为独立版本化数据加入工程格式，不能把逐帧模型结果写入项目文件。

## 建议的验收门禁

| 门禁 | 验收要求 |
| --- | --- |
| 中性输入 | 所有强度为零时输出像素和原图一致，或只存在已记录的色彩格式转换误差 |
| 几何方向 | 瘦脸只向脸中线收缩，下颌线不拉动肩膀和背景，眼睛放大不移动眼间距，鼻宽只影响鼻翼邻域 |
| 保护区域 | 眼球高光、眉毛、鼻孔、唇线、牙齿和眼镜边缘不被磨皮或几何错误覆盖 |
| 遮罩可见性 | face、skin、feature、geometry 四种 mask 均可独立检查，不能只凭最终成片猜测问题 |
| 时序 | 短暂丢脸保留最近结果，按年龄淡出。重新识别或媒体 seek 不复用旧脸。设置旧结果不能覆盖新 generation |
| 性能 | 在目标分辨率和目标帧率下记录分析 fps、处理延迟、跳帧和内存峰值。高分辨率分析不得阻塞采集或写盘队列 |
| 降级 | Vision、模型、Core Image 或 buffer 失败时输出原始帧，不出现黑帧、半脸或无法恢复的卡住状态 |
| 预览与导出 | 同一参数、同一时间点和同一输入素材在预览与导出中的脸部区域和几何方向一致 |
| 许可证 | 每个可分发依赖都有 SPDX、版本或 commit、来源 URL、NOTICE、模型许可和哈希记录 |

## 直接可执行的下一步

1. 先在现有 `CameraBeautyRenderer` 上补 geometry mask、skin mask、feature mask 的图像级测试和 Show Mask 调试入口。
2. 保持当前 `CIBumpDistortion` 作为低质量 fallback，同时扩展 `FaceRegion` 以保存 face-local point arrays，先实现下颌左右控制点、鼻翼左右控制点和眼轮廓半径。
3. 把 Vision 检测迁移到 latest-only worker，复用当前 preview processor 的 revision 失效模式和 `CameraBeautyTracker` 的媒体 identity 重置逻辑。
4. 在真实摄像头、不同肤色、眼镜、侧脸、背光和多人画面上记录遮罩、延迟、丢脸和导出一致性，再决定是否需要 MediaPipe。

## 参考链接

- [Apple Vision VNFaceLandmarks2D](https://developer.apple.com/documentation/vision/vnfacelandmarks2d) 提供 faceContour、nose、noseCrest、eyes、brows、pupils、lips 和 medianLine 等区域。Vision 坐标以 face observation 的 boundingBox 为参考，原点和图像坐标转换需要在 SREC 测试中固定。
- [SREC README](../README.md) 记录当前工程 MIT 许可和 macOS Apple Silicon 产品边界。
- [SREC 摄像头美颜决策](SREC-摄像头美颜-产品决策-0.2.md) 记录本项目既有的产品取舍。
- [wtnl-zhi/obs-beauty-filter](https://github.com/wtnl-zhi/obs-beauty-filter)
- [wdominik/beauti](https://github.com/wdominik/beauti)
- [yasunari01/obs-filters](https://github.com/yasunari01/obs-filters)
- [wuxiwuhen/obs-beauty-filter](https://github.com/wuxiwuhen/obs-beauty-filter)
- [arraypress/swift-face-beauty](https://github.com/arraypress/swift-face-beauty)
- [Ekaghni/facetweak](https://github.com/Ekaghni/facetweak)
- [ctbot000/face-beautifier](https://github.com/ctbot000/face-beautifier)
- [leporel/obs-face-autoframe](https://github.com/leporel/obs-face-autoframe)
