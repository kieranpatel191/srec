# SREC 实时美颜引擎 0.14

## 0.14.0 MediaPipe 高密度 provider

SREC 现在内置 `vcamapp/mediapipe` 0.0.16 的 macOS 桥接，使用 CPU XNNPACK
Face Landmarker 输出 478 个 Face Mesh 点、52 个 blendshape 和人脸变换结果。预览、
录制分析、编辑器预览和导出共用 `CameraBeautyFaceProvider` 协议，默认选择
`automatic`。发布包把模型放在 `Contents/Resources`，SREC 显式从 App 资源目录加载，
不会依赖开发机的 `.build` 路径。模型不可用、初始化失败或单帧漏检时立即回到 Vision，
录制不因可选后端失败而中断。需要 A/B 或回滚时可以通过 `SREC_FACE_PROVIDER=vision`
强制使用 Vision，也可以设置为 `mediapipe` 做单独验证。

478 点会随 `FaceRegion` 进入连续跟踪与诊断链，诊断面板显示真实网格点数量和当前
provider。当前美颜渲染继续使用已有的特征级局部网格变形、五官保护区和肤色遮罩，
高密度点首先用于稳定跟踪、质量诊断和后续表情感知变形，避免在首个高密度版本里改变
已验证的渲染观感。

同一份 85 帧真人摄像头素材的本机 A/B 结果如下。MediaPipe 人脸命中率 97.65%，平均
478 点，52 个 blendshape，变换结果 83/85 帧，网格连续率 100%，边界抖动 p95 为
0.62%，分析耗时 p50 约 7.0 ms、p95 约 7.2 ms，满足 30 FPS 分析预算。Vision 的
命中率为 95.29%，分析耗时 p95 约 36.3 ms。时间戳保持单调，Vision 回退路径可用。
报告位于 `.tmp/beauty-0.13-real-camera/mediapipe-ab-report.json`。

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
- `vcamapp/mediapipe` 0.0.16 提供 macOS 14 的 Apache-2.0 MediaPipe 二进制桥接，包体约 24 MB，模型约 3.7 MB。本版随 App 固定打包，首次启动不需要下载或额外安装。默认使用 CPU XNNPACK，GPU 没有作为默认路径，避免 Apple Silicon 上的后端回归影响稳定性。

研究来源：

- https://github.com/ctbot000/face-beautifier
- https://github.com/phpinside/obs-beauty-filter
- https://github.com/arraypress/swift-face-beauty
- https://github.com/vcamapp/mediapipe
- https://github.com/wtnl-zhi/obs-beauty-filter

## 已知边界

矩形回退帧仍使用 CIBumpDistortion 兼容路径。MediaPipe 的 478 点当前用于连续跟踪和诊断，局部变形仍以特征级网格为准。侧脸、强遮挡、极端逆光和真实硬件温升还需要更长时间的设备实测，不能由这段 3 秒素材单独代表。
