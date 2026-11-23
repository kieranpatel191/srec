# SREC 实时美颜引擎 0.13

## 交付范围

0.13 把实时摄像头美颜拆成三个互不阻塞的阶段。

1. Vision 人脸分析线程只处理最新一帧，输出稳定的人脸框、局部 Face Mesh 点集和诊断指标。
2. Core Image 渲染线程用 Face Mesh 局部网格变形处理脸颊、下颌、眼睛、鼻子、嘴唇、眉眼和下巴。
3. 肤色处理使用 YCbCr 与 HSL 两个软置信度遮罩，再与脸部轮廓和五官保护区合成。高频纹理从原始画面回混，避免磨皮后的塑料感。

分析线程使用单槽最新帧队列。渲染不会等待 Vision，结果超过 450 ms 就回到原始帧，防止暂停、切换摄像头和人脸离开画面时残留旧效果。

## 诊断面板

摄像头设置中的「分析诊断」显示当前分析后端、检测到的人脸数、Face Mesh 点数、分析耗时、估算分析帧率、队列深度和被替换的旧帧数量。状态为「跟踪中」「分析中」「未检测到人脸」或「低延迟回退」。

## 开源组件边界

本版本没有把 GPL 代码或二进制带进 SREC。OBS 美颜项目只用于研究最新帧队列、GPU 遮罩、质量档和诊断设计。

- `ctbot000/face-beautifier` 采用 MIT，参考了局部网格 falloff、YCbCr 回退、频率分离和纹理回混思路。SREC 重新实现了这些公式，未复制其 JavaScript runtime。
- `phpinside/obs-beauty-filter` 采用 MIT，参考了 YCrCb 遮罩、保边平滑和细节增强思路。Windows/Python 运行时没有随 App 分发。
- `arraypress/swift-face-beauty` 采用 MIT，但当前版本要求 macOS 26，无法直接作为 macOS 14 的 SwiftPM 依赖。其数据模型和 CIWarpKernel 方向保留到后续可替换 provider。
- `vcamapp/mediapipe` 0.0.16 提供 macOS 14 的 Apache-2.0 MediaPipe 二进制桥接，包体约 24 MB，模型约 3.7 MB。本版先保留 Vision 作为稳定默认后端，MediaPipe 作为后续可选 provider，不让外部模型下载阻塞首次启动。

研究来源：

- https://github.com/ctbot000/face-beautifier
- https://github.com/phpinside/obs-beauty-filter
- https://github.com/arraypress/swift-face-beauty
- https://github.com/vcamapp/mediapipe
- https://github.com/wtnl-zhi/obs-beauty-filter

## 已知边界

Vision 提供的是 Apple 2D landmarks，不是 MediaPipe 478 点模型。矩形回退帧仍使用 CIBumpDistortion 兼容路径。下一版可以在不改 UI 和渲染协议的前提下替换 `CameraBeautyTracker` 的 provider。
