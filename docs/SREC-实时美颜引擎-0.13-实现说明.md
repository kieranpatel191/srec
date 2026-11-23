# SREC 实时美颜引擎 0.13

## 0.13.3 实时录制链修复

0.13.2 之前，录制写入边界在 AVCapture 串行回调里同步执行 Vision 分析和 Core Image
渲染。真人 640×480 素材上会出现约 88 ms/帧的长尾，直接挤压采集回调并制造丢帧风险。
0.13.3 将录制处理改为单槽异步分析。写入回调只提交最新帧、复用最近完成的 Face Mesh，
并在结果超过 150 ms 时让当前帧原样通过。实时写入不再等待 Vision，处理器回调预算实测
p50 约 0.6 ms、p95 约 1.6 ms，最长测试帧 19.7 ms。

真人视频全段门禁使用 85 帧、约 3 秒的真实摄像头素材。结果为人脸命中率 95.3%、Face
Mesh 连续率 100%、平均 69 个网格点、边界抖动 p95 为 0.97%、分析耗时 p95 为 32.9 ms，
输入时间戳保持单调。报告由 `CameraBeautyVideoQualityTests` 写入隔离测试目录。

## 0.13.1–0.13.2 真人帧修复

本次修复通过真人镜头 A/B 找到了旧版的三个实际失效点。`CIMaxCompositing`
在当前 macOS Core Image 链路上返回空 extent，导致肤色置信度遮罩把磨皮和色调变成了
无操作。现在改用 `CIScreenBlendMode` 合并 YCbCr/HSL 置信度，并只把它用于保边平滑，
几何脸部轮廓继续作为最终安全边界。法令纹改为鼻翼到嘴角的 Face Mesh 曲线路径，局部
柔化在最终合成前完成，不再被脸部总遮罩覆盖，并补上了鼻翼到嘴角和眼下到鼻翼的两段
曲线。局部网格变形同时修正了采样方向，瘦脸、
下颌线和单独五官滑杆现在会朝用户看到的方向变化。

真人 640×480 镜头的强度 A/B 已确认磨皮、法令纹、瘦脸和录制处理器均产生可见像素差异。

## 交付范围

0.13 把实时摄像头美颜拆成三个互不阻塞的阶段。

1. Vision 人脸分析线程只处理最新一帧，输出稳定的人脸框、局部 Face Mesh 点集和诊断指标。
2. Core Image 渲染线程用 Face Mesh 局部网格变形处理脸颊、下颌、眼睛、鼻子、嘴唇、眉眼和下巴。
3. 肤色处理使用 YCbCr 与 HSL 两个软置信度遮罩，再与脸部轮廓和五官保护区合成。高频纹理从原始画面回混，避免磨皮后的塑料感。

分析线程使用单槽最新帧队列。预览结果最多复用 450 ms，录制结果最多复用 150 ms。
渲染不会等待 Vision，超过对应时限就回到原始帧，防止暂停、切换摄像头和人脸离开画面时残留旧效果。

## 诊断面板

摄像头设置中的「分析诊断」显示当前分析后端、检测到的人脸数、Face Mesh 点数、分析耗时、估算分析帧率、队列深度和被替换的旧帧数量。状态为「跟踪中」「分析中」「未检测到人脸」或「低延迟回退」。

## 开源组件边界

本版本没有把 GPL 代码或二进制带进 SREC。OBS 美颜项目只用于研究最新帧队列、GPU 遮罩、质量档和诊断设计。

- `ctbot000/face-beautifier` 采用 MIT，参考了局部网格 falloff、YCbCr 回退、频率分离和纹理回混思路。SREC 重新实现了这些公式，未复制其 JavaScript runtime。
- `phpinside/obs-beauty-filter` 采用 MIT，参考了 YCrCb 遮罩、保边平滑和细节增强思路。Windows/Python 运行时没有随 App 分发。
- `arraypress/swift-face-beauty` 采用 MIT，但当前版本要求 macOS 26，无法直接作为 macOS 14 的 SwiftPM 依赖。其数据模型和 CIWarpKernel 方向保留到后续可替换 provider。
- `vcamapp/mediapipe` 0.0.16 提供 macOS 14 的 Apache-2.0 MediaPipe 二进制桥接，包体约 24 MB，模型约 3.7 MB。本版先保留 Vision 作为稳定默认后端，MediaPipe 作为后续可选 provider，不让外部模型下载阻塞首次启动。MediaPipe 的 478 点和 52 个 blendshape 更适合下一阶段精细五官 provider，但必须先通过 CPU、温升、内存和侧脸 A/B 门禁，不能把它当成同步录制瓶颈的替代修复。

研究来源：

- https://github.com/ctbot000/face-beautifier
- https://github.com/phpinside/obs-beauty-filter
- https://github.com/arraypress/swift-face-beauty
- https://github.com/vcamapp/mediapipe
- https://github.com/wtnl-zhi/obs-beauty-filter

## 已知边界

Vision 提供的是 Apple 2D landmarks，不是 MediaPipe 478 点模型。矩形回退帧仍使用 CIBumpDistortion 兼容路径。后续可在不改 UI、录制时间戳和渲染协议的前提下替换 `CameraBeautyTracker` 的 provider。
