# SREC Agent Handoff

本文给下一位 Agent 使用。它描述接手时应读取的事实、入口、验证命令和停止条件。

完整交接包从以下顺序阅读：

1. `docs/SREC-AAA-产品与工程PRD-1.0.md`，确认产品目标和验收口径。
2. `docs/SREC-AAA-总体架构HLD-1.0.md`，确认模块边界和线程模型。
3. `docs/SREC-AAA-系统架构HLD-1.0.md`，确认录制、美颜、编排和恢复的实现约束。
4. `docs/SREC-项目进度与现状-0.14.md`，确认已验证结果和未完成边界。

当前文档包只提交文档。工作区中的三处实时跟踪修复草稿仍由接手 Agent 单独审查和验证。

## 接手前先做的事

工作目录是：

`/Users/fengyang-macbook-m2max/Documents/ChatGPT/屏幕录像软件（神烦老狗）`

依次执行：

```bash
cd "/Users/fengyang-macbook-m2max/Documents/ChatGPT/屏幕录像软件（神烦老狗）"
git status --short
git branch --show-current
git log -8 --oneline
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Resources/Info.plist
```

AppOps 当前为本机 standalone 模式。涉及构建、签名、安装或回滚时，先读取
`~/.config/appops/config.json`，再运行 `~/.codex/skills/appops/scripts/appops runtime`。

## 当前工程基线

- 分支为 `codex/srec-aaa-upgrade`。
- 源码版本为 `0.20.0`，build `200`（详见 `docs/SREC-导演级工作台架构与推进总计划-2.0.md`）。
- 当前阶段性封版标签为 `srec-0.20.0-porcelain-director-milestone`，对应安全备份分支 `backup/srec-0.20.0-stage-milestone` 与本机签名回滚包 `/Users/fengyang-macbook-m2max/Applications/SREC-0.20.0-build-200-milestone.app`。
- 0.19.0 里程碑标签为 `srec-0.19.0-agi-director-studio`。
- 大升级前安全基线分支为 `backup/srec-0.15.3-before-director-overhaul`，标签为 `srec-0.15.3-before-director-overhaul`，签名回滚包为 `/Users/fengyang-macbook-m2max/Applications/SREC-0.15.3-build-153-before-director-overhaul.app`。
- 0.15.2 回滚标签为 `srec-0.15.2-tear-trough-groove-leveling`。
- 0.15.1 回滚标签为 `srec-0.15.1-jianying-pro-beauty`。
- 0.15.0 回滚标签为 `srec-0.15.0-lumina-beauty-aaa`。
- Lumina 接入前回滚标签为 `srec-0.14.0-before-lumina` 与 `srec-0.14.0-mediapipe-face-provider-final`。
- MediaPipe 接入前的回滚标签为 `srec-0.13.3-before-mediapipe`。
- 本机安装路径为 `/Users/fengyang-macbook-m2max/Applications/SREC.app`。
- 0.15.2 回滚 App 保留在 `/Users/fengyang-macbook-m2max/Applications/SREC-0.15.2-build-152-before-state-audit.app`。
- 0.15.1 回滚 App 保留在 `/Users/fengyang-macbook-m2max/Applications/SREC-0.15.1-build-151-before-groove-leveling.app`。
- 0.15.0 回滚 App 保留在 `/Users/fengyang-macbook-m2max/Applications/SREC-0.15.0-build-150-before-jianying-retouch.app`。
- 0.14.0 回滚 App 保留在 `/Users/fengyang-macbook-m2max/Applications/SREC-0.14.0-build-140-before-lumina.app`。
- 0.13.3 回滚 App 保留在 `/Users/fengyang-macbook-m2max/Applications/SREC-0.13.3-build-133-before-mediapipe.app`。
- Lumina 独立引擎、随包模型、剪映级 35+ 参数精修算子、面中泪沟高分位包络磨皮与六栏工作台已合入正式运行时。

## 工作区保护

接手时可能存在以下未提交的实时跟踪修复草稿：

- `Sources/DogSCApp/CameraBeautyAnalysisWorker.swift`
- `Sources/DogSCApp/CameraBeautyPreviewProcessor.swift`
- `Sources/DogSCApp/RecorderConfigurationViews.swift`

这些修改把预览结果复用门限收紧到约 120 ms，并增加结果年龄、实际应用帧和旁路帧诊断。先审查并运行专项测试，再决定是否提交。不要使用 `git reset --hard`、`git clean` 或删除任何项目、报告和回滚 App。

## 已实现的主要入口

### 录制和项目

- `CameraRecorder` 和 `AppModel+CaptureLifecycle` 负责录制生命周期。
- `RecordingRecovery`、`RecordingRecoveryJournal` 和 `RecordingTrackFinalizer` 负责中断恢复。
- `ProjectStore`、`ProjectCatalog` 和项目管理界面负责打开、定位、批量记录清理和确认后移入废纸篓。
- `DirectExportPipeline`、`TimelineCompositionBuilder` 和交付账本负责 MP4、音频和导出验证。

### 自动编排

- `AutoOrganizePlanner` 负责候选章节、字幕、步骤和包装规划。
- `AutoOrganizeSemanticAI` 负责语义建议和证据绑定。
- `AutoOrganizeDraftStore` 负责可审阅草稿、并发 token 和恢复。
- `TutorialRecipeWorkspace` 负责配方、证据和应用回执。
- `ContentOrchestrationContracts` 负责教程、AI 产品介绍、口播录屏和项目介绍四种模式的共享契约。

### 摄像头美颜

- `CameraBeautySettings` 保存参数和录制快照。
- `CameraBeautyFaceProvider` 是 Vision 与 MediaPipe 的统一 provider 协议。
- `CameraBeautyMediaPipeProvider` 输出 478 点、52 个 blendshape 和变换矩阵。
- `CameraBeautyTracker` 负责连续跟踪和人脸 identity 重置。
- `CameraBeautyAnalysisWorker` 负责 latest-only 分析。
- `CameraBeautyPreviewProcessor` 负责预览异步处理。
- `CameraBeautyRecordingProcessor` 负责录制帧处理。
- `CameraBeautyRenderer` 负责 Core Image 几何、肤色遮罩和局部效果。

## 可复用的验证命令

### MediaPipe 和真人 A/B

```bash
SREC_REAL_CAMERA_FIXTURE=/tmp/srec-human-camera-0.13.mp4 \
swift test -c debug --filter CameraBeautyMediaPipeABTests
```

报告应写入：

`.tmp/beauty-0.13-real-camera/mediapipe-ab-report.json`

当前历史基线为 85 帧，MediaPipe 命中率 97.65%、478 点、52 个 blendshape、网格连续率 100%、
分析 p95 约 7.2 ms。该结果不能替代快速转头、遮挡、侧脸和长时运行测试。

### 完整 Swift 回归

```bash
SREC_REAL_CAMERA_FIXTURE=/tmp/srec-human-camera-0.13.mp4 swift test -c debug
```

0.15.1 基线为执行 169 项（168 项通过、1 项跳过、0 项失败）。唯一跳过项为 `LiveWindowRecordingTests.testRecordOnlyFixtureWindowThenArchiveAndExport`（仅在显式指定实机独立测试窗口及验收目录时运行）。

### 签名构建

```bash
SREC_SIGNING_IDENTITY=E049F411ACEE9FC7B7C3D0BB3895EB6DAD722FB5 \
SREC_BUILD_JOBS=8 bash build-app.sh
```

构建前必须退出正在运行的 SREC。构建完成后验证：

```bash
codesign --verify --deep --strict .build/local/SREC.app
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' .build/local/SREC.app/Contents/Info.plist
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' .build/local/SREC.app/Contents/Info.plist
```

安装前用 `mv` 保存旧 App，再用 `ditto` 放置新 App。禁止删除旧 App。启动后用 `vmmap` 确认 MediaPipe 模型来自 App 资源目录，不得来自 `.build`：

```bash
open -n /Users/fengyang-macbook-m2max/Applications/SREC.app
pid=$(pgrep -x SREC | head -1)
vmmap "$pid" | rg 'MediaPipeTasksVision|face_landmarker.task'
```

## Lumina 接入边界

Lumina Beauty 的核心 SDK 是 MIT，模型为 Apache-2.0，OBS 插件为 GPL-2.0-or-later。不要把 OBS 插件直接集成到 SREC。Lumina 自带 ONNX 人脸检测、478 点、OpenGL/CGL 离屏渲染和 I420/NV12 C API，单个 engine 的处理调用必须固定在同一串行线程。

推荐实现顺序如下。

1. 先完成当前实时跟踪诊断修复。
2. 新增独立 `LuminaBeautyBridge` 和 `LuminaSession`，预览、录制和离线导出各自持有 engine。
3. 使用同一真人素材对原生、MediaPipe 和 Lumina 做命中率、结果年龄、旁路率、渲染 p95、色彩偏差、效果像素差、内存和温升 A/B。
4. 模型、ONNX Runtime、动态库和许可随 App 打包，失败时旁路原始帧并可回退 Vision。
5. 只有通过长时运行和签名安装门禁后，才讨论把 Lumina 放入 `automatic`。

## 下一位 Agent 的完成标准

- 先把“跟踪中”改成当前帧真实应用证据，并用真人镜头验证。
- 不把分析命中率当成渲染成功率。
- 不把 3 秒离线素材结果扩大成长期稳定性结论。
- 不在未完成 A/B、许可证核对、签名和回滚前更换默认引擎。
- 新代码、测试、报告和发布包都要写入 Git 或明确列出未提交状态。
- 交付前更新 `docs/SREC-项目进度与现状-0.14.md` 和本 handoff，记录实际命令、结果、失败边界和回滚路径。
