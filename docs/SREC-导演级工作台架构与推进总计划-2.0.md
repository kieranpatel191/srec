# SREC 导演级工作台（AAA 高审美 · 高人性化 · 高交互 · 高 AGI 感）架构与推进总计划 2.0

| 项目 | 内容 |
| :--- | :--- |
| 文档版本 | 2.1（`0.20.0` 阶段性封版基线） |
| 制定日期 | 2026-11-26 |
| 起始安全基线 | `0.15.3`（build `153`，提交 `d0a810d`） |
| 备份分支与回滚标签 | `backup/srec-0.15.3-before-director-overhaul` · `backup/srec-0.20.0-stage-milestone` · `srec-0.20.0-porcelain-director-milestone` |
| 本机签名回滚包 | `/Users/fengyang-macbook-m2max/Applications/SREC-0.15.3-build-153-before-director-overhaul.app` · `/Users/fengyang-macbook-m2max/Applications/SREC-0.20.0-build-200-milestone.app` |
| 交付范围 | 连续交付 `0.16.0` → `0.17.0` → `0.18.0` → `0.19.0` → `0.20.0` 五个完整工程级里程碑 |

---

## 1. 工程目标与第一性原则

SREC 的核心竞争力在于**将专业录屏、Lumina 478 点实时美颜、确定性多轨渲染与本机 AI 导演融为一体**，让创作者无需理解复杂轨道、无需手动对齐关键帧、无需配置任何开发环境，即可稳定产出兼具高审美视觉包装与紧凑叙事节奏的成片。

本轮升级严格遵循以下四条工程准则：
1. **结果至上、隐藏技术复杂度**：底层融合 `GSAP 3.15`、原生 `HTMLMotionRenderer`、Apple `Vision`、Apple `Speech`、声学能量边界对齐与二阶临界阻尼物理模型，但向用户呈现极简、直觉、秒级响应的原生体验。
2. **全周期动效与声画同步**：废除无退场动画的静态贴纸式模板。所有动态包装组件强制具备 **弹簧入场 → 驻留微呼吸 → 光学柔化退场** 三段式时间曲线，并配备可开关的程序化合成高保真微音效（48kHz 立体声无版权风险）。
3. **100% 离线可用与隐私安全**：无外部 API Key、无网络时，所有 6 套视觉风格、10 类组件、律动字幕、视觉按钮识别、口误重说检测、语音跟读提词器与快捷键侧车均在本机离线满血运行；快捷键采集严格过滤纯文本输入并遵循系统 `IsSecureEventInputEnabled()` 隐私保护。
4. **原子可逆与零破坏兼容**：所有 AI 编辑动作统一经由 `EditorStore` 单步撤销事务落盘，旧版 `.srecproj` 工程文件、既有 `MotionSceneEngine` / `SOPCComparisonEngine` / `TeamTemplateLibrary` 资产 100% 向后兼容。

---

## 2. 开源轮子与原生引擎融合架构

| 子系统 | 选型决策 | 架构职责边界 |
| :--- | :--- | :--- |
| **实时透明包装引擎** | SREC 原生 `HTMLMotionRenderer` + 内置 `GSAP 3.15` / `window.dogsc.seek(t)` | **主力包装渲染层**。0 秒插入时间轴、原生 Alpha 透明毛玻璃叠加、4K/5K 矢量无损光栅化、支持检查器参数实时双向绑定与画布元素拖拽。 |
| **重型过场与团队模板** | `HyperFrames`（Apache-2.0）/ `OpenMotion`（Apache-2.0）/ `Remotion` 外部包导入 | **兼容与扩展层**。保留既有对照卡、深度编辑与外部团队模板导入能力；不再阻塞常规自动成片与轻量动态组件。 |
| **人声边界与口误精剪** | 本机声学包络过零/能量边界检测 + 词级序列编辑距离（`RetakeAndFillerDetector`）+ `Auto-Editor` | **精剪分析层**。精准识别「说错重说（Retakes）」与孤立语气水词，切口自动注入 `25ms` 音频淡入淡出防爆音与景别微切掩蔽。 |
| **屏幕焦点视觉理解** | Apple `Vision`（`VNRecognizeTextRequest` + 局部区域显著性分析） | **多模态感知层**。在点击时刻提取按钮真实文案与边界框，驱动精准的 `Spotlight Callout` SVG 引线标注与聚焦构图。 |
| **实时语音跟读提词** | Apple `Speech`（`SFSpeechRecognizer` 本机离线流式识别）+ 滑动窗口模糊匹配 | **录制辅助层**。驱动刘海区隐形悬浮提词器（`NSWindow.SharingType.none` 录屏绝对隐形），读到哪滚到哪，脱稿即兴自动等待。 |

---

## 3. 核心模块设计清单

### 3.1 `BrandIdentityStore`（多品牌署名预设库）
- 存储路径：`~/Library/Application Support/SREC/BrandIdentities/profiles.json`
- 内置不可误删基准项：
  1. `none`：**无署名（纯净画面）** —— 自动隐藏组件署名槽位并收紧排版；
  2. `sopc`：**SOPC** —— 内置品牌徽标与 `#ED4E32` 经典强调色；
- 用户自定义项：支持完整 **新增、修改、复制、删除**，字段涵盖 `name`（品牌名）、`subtitle`（副标题/账号）、`logoPath`（自定义透明 PNG/图片导入归档）、`accentHex`（品牌主色）。

### 3.2 `MotionDesignSystem`（6 套艺术风格 × 10 类全周期动效组件）
- **6 套全局艺术风格（`SRECMotionArtStyle`）**：
  1. `pureAir`：**极简无界**（默认百搭款：无底框光学微投影、1px 呼吸细线、明暗背景自适应）
  2. `daylightStudio`：**现代柔白**（云母白微透背板、柔和弥散阴影、清爽职场教学百搭）
  3. `cupertinoGlass`：**光学毛玻璃**（多层磨砂折射、镜面内高光描边、苹果发布会阻尼）
  4. `linearNoir`：**暗黑流光**（曜石暗底、渐变流光细框、极客代码质感）
  5. `warmEditorial`：**暖调杂志**（暖米纸感、衬线与无衬线混排、手绘感墨迹重点线）
  6. `kineticPulse`：**高能律动**（弹性过冲跳字、高饱和胶囊染色、短视频快节奏）
- **10 类参数化 `.dmhtml` 组件（`SRECMotionComponentKind`）**：
  `heroOpener`（大片开场卡）、`chapterPill`（无打扰章节胶囊）、`rollingStep`（滚轮序号步骤签）、`tactileKeycap`（3D 按压键帽）、`spotlightCallout`（SVG 生长引线聚光灯）、`metricCounter`（跳字增长指标卡）、`wipeComparison`（动态拉帘对比条）、`codeSpotlight`（代码/核心结论聚焦卡）、`adaptiveLowerThird`（灵动讲者名牌）、`summaryCTA`（要点汇总行动片尾）。
- **程序化微音效库（`StudioMicroSFXLibrary`）**：
  纯数学物理合成 5 种高审美 48kHz WAV 微音效（`softWhoosh`、`glassTap`、`tactileKeyClick`、`counterTick`、`gentleChime`），零外部版权依赖，支持一键开关。

### 3.3 `KineticSubtitleEngine`（律动逐词字幕引擎 v2）
- 扩展 `SubtitleStyle`：新增 `kineticMode`（`classic` / `wordKaraoke` / `accentPill` / `minimalAir`）、`accentColor`、`autoAvoidBottomActivity`。
- 在 `FrameSubtitleScene` 与 `SubtitleRasterizer` 中支持实时进度词级高亮染色、数字/核心词自动胶囊提亮，以及当指针点击或聚焦位于画布底部 `22%` 区域时平滑上移避让。

### 3.4 `SRECDirectorEngine`（0.17.0 多模态导演与灵动机位）
- `SRECDirectorVisionAnalyzer`：抽样指针点击帧，用本机 `Vision` OCR 识别被点控件名称与精确框，自动填入引线标注与运镜焦点。
- `RetakeAndFillerDetector`：检测相邻句重说口误与独立水词，生成可勾选试听的精剪候选，并在应用时为切口两侧自动写入 `25ms` 音频淡化与微缩景别切换。
- `SmartCameraChoreographer`：分析指针轨迹与人声活跃区间，自动生成 `CameraMotionClip`（鼠标靠近画中画象限时弹簧让路；纯口播长句平滑放大讲者景别）及重点段落 `ScreenMotionClip` 3D 微倾运镜。

### 3.5 录制侧人性化套件（0.18.0）
- `NotchTeleprompterWindowController`：紧贴屏幕顶部摄像头下方的无边框毛玻璃提词窗，`sharingType = .none` 绝对防录屏泄露，支持本机流式语音实时跟读高亮滚动与匀速回退。
- `KeystrokeSidecarRecorder`：录制期安全捕获含修饰键的快捷键组合并写入工程侧车 `keystrokes.json`，一键批量转为时间轴 `tactileKeycap` 动效与机械按键微音。
- `SpringCursorTrajectory` + 录制岛麦克风声波呼吸灯环（静音说话/削波实时琥珀色微脉动提示）。

### 3.6 高 AGI 空间交互与多画幅派生（0.19.0）
- `EditorCanvasPointToEditOverlay`：预览画布 `⌘K` 拖拽框选区域直改（一键聚光灯标注、聚焦放大、3D 特写、隐私打码或自然语言微调）+ 修改前后即时对比。
- `TranscriptStrikeEditorView`：逐字文稿流划词即剪片（点击划除或恢复语句，自动联动主轨无缝裁剪与 `⌘Z` 撤销）。
- `SmartVerticalReframer`：横屏工程一键智能重构图为 `9:16` / `3:4` 竖屏成片（上方屏幕跟随鼠标平移构图 + 下方美颜讲者 + 中部律动字幕）。

### 3.7 工业级极简交互重构、极简灵动岛提词器 2.0 与专业剪辑细节闭环（0.20.0）
- **白瓷极简录制导航栏（`RecorderSetupSurface`）**：去胶囊化纯文字自适应范围下拉（`显示器 ⌄`）、三层墨色秩序、原版无死区麦克风弹簧微颤声波环、开启态 2.8s 浅雾慢呼吸背光、细线无框剪刀一键进剪辑台，以及右侧微缩窗口控制脊（最小化 `—` 叠于 6 点拖拽把手上方）。
- **摄像头浮窗就地操控与持久状态机（`CameraPreviewWindow` + `AppPreferences`）**：首次安装默认关闭，跨启动精准记忆摄像头开关与首选设备，最小化导航栏同步收起/恢复摄像头预览与美颜窗；准备态悬停浮现微胶囊（一键循环圆/方/原画幅、水平镜像、自然美颜），录制态自动锁死隐藏，双击画面中心即刻关闭摄像头。
- **极简灵动岛提词器 2.0 与统一 AI 复用（`NotchTeleprompterController` + `TeleprompterAIService`）**：默认极简无框模式（鼠标移开隐藏全部按钮与外框），右上角百分比胶囊支持按住左右搓动 `10%–96%` 透明度及展开字号/跟读设置卡；内置黑曜石三态工作台（`逐字稿` 一键粘贴/可撤回清空 + `[👉 屏幕动作]` 跟读自动跳过、`提纲卡片`、`贝塞尔交互思维导图`），直接复用 SREC 全局 `AgentChatModel` 已配置的同一大模型（零重复模型配置）。
- **NLE 全轨道「小眼睛」预览旁路与批量删改（`DisabledTimelineTracks` + `EditorMediaSelection`）**：`ProjectTimeline.disabledTracks` 贯通实时画布预览、音频混音、导出管线与 Agent 快照；字幕面板与媒体库均支持复选批量模式、`⇧+Click` 连续区间多选与单步 `⌘Z` 可撤销批量删除。
- **全局进出闭环与快捷键一致性（`EscapeDismissibleWindow` + `EditorMenuBridge`）**：非剪辑态保留系统 `Edit` / `Window` 菜单确保浮动面板 `⌘V` 粘贴生效，全浮动窗口统一支持失焦后 `Esc` 关闭，剪辑台顶栏补齐 `● 新录制`（`⌘N`）与对称右侧检查器开关（`⌥⌘R`）。

---

## 4. 五阶段推进与验收门禁

1. **`0.16.0`（build `160`）**：6 套风格 × 10 类全周期组件 + 品牌署名管理库 + 程序化微音效 + 律动避让字幕 + 自动编排与添加菜单全面焕新 → 自动化测试通过 → 提交并打标 `srec-0.16.0-design-system-packaging`。
2. **`0.17.0`（build `170`）**：Vision 按钮识别 + 口误重说自动消隐与防爆音跳剪掩蔽 + 3D 聚光灯运镜 + 灵动摄像头磁吸避让与叙事切景 → 自动化测试通过 → 提交并打标 `srec-0.17.0-multimodal-ai-director`。
3. **`0.18.0`（build `180`）**：刘海语音跟读隐形提词器 + 安全快捷键自动键帽侧车 + 二阶弹簧防抖光标 + 录制岛声波防呆灯环 → 自动化测试通过 → 提交并打标 `srec-0.18.0-human-centric-capture`。
4. **`0.19.0`（build `190`）**：画布圈选 `⌘K` 指哪改哪 + 逐字文稿划词剪片 + 一键 `9:16` 竖屏智能重构图 → 全量测试套件 + 正式签名打包 `.app` → 提交并打标 `srec-0.19.0-agi-director-studio`。
5. **`0.20.0`（build `200`）**：白瓷极简录制栏 + 摄像头悬停就地操控与开关记忆 + 极简灵动岛提词器 2.0（含思维导图与统一 AI 复用）+ NLE 全轨道小眼睛旁路 + 字幕/素材批量删除 + 全局进出闭环 → 专项与回归测试通过 + 签名打包安装与独立 `.app` 备份 → 提交并建立分支 `backup/srec-0.20.0-stage-milestone` 与标签 `srec-0.20.0-porcelain-director-milestone`。
