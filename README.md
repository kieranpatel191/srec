<p align="center">
  <img src="Resources/AppIconMaster.png" width="128" alt="SREC">
</p>

<h1 align="center">SREC</h1>

<p align="center">
  <b>录完，就能发。</b><br>
  macOS 原生录屏、478 点实时美颜、隐形提词与 AI 自动剪辑工具（当前版本 <code>0.20.1</code> · <a href="https://srec.sopc.club">官网下载</a>）。
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-0.20.1-111111?style=flat-square" alt="v0.20.1">
  <img src="https://img.shields.io/badge/macOS-14%2B-111111?style=flat-square" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-111111?style=flat-square" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/简体中文%20%7C%20English-111111?style=flat-square" alt="简体中文 | English">
  <img src="https://img.shields.io/badge/license-MIT-5aaeff?style=flat-square" alt="MIT License">
</p>

> 🙏 **致谢原项目**：本项目基于开源项目 **[laogou717/dogsc](https://github.com/laogou717/dogsc)** 二次开发与演进，由衷感谢原作者的开源贡献与优秀底座。

SREC 是面向产品创作者、知识博主与技术团队打造的 macOS 原生录屏与视频包装一体化工作台（官网：https://srec.sopc.club）。

自 `0.16.0` 至 `0.20.0` 连续五个工程里程碑升级后，SREC 形成了**「前期无感备稿与精修采集 ↔ 后期多模态 AI 导演与全周期动态包装」**完整闭环：
- **极简白瓷悬浮录制栏**：纯文字自适应录制范围下拉、无死区原版麦克风弹簧声波环、开启态慢速浅雾呼吸背光、右侧微缩窗口脊（最小化 `—` 叠于 6 点拖拽手柄上方）以及一键直达剪辑工作台入口。
- **摄像头浮窗就地操控 & Lumina 478 点实时美颜**：跨启动开关状态记忆（首次默认关闭不打扰，最小化同步收起/恢复）；鼠标悬停于摄像头圆球即可就地切换 `圆形 / 圆角方形 / 原始画幅`、水平镜像与一键自然美颜，双击画面中心即可关闭摄像头；内置 35+ 项剪映级五官精雕与面中泪沟包络磨皮。
- **极简灵动岛隐形提词器 2.0**：基于 `NSWindow.SharingType.none` 实现系统级录屏绝对隐形（成片零像素泄露）；默认开启**极简无框模式**（鼠标移开按钮全隐），支持按住百分比胶囊直接左右搓动调节 `10%–96%` 超宽背景透明度，内置 **`逐字稿 · 提纲卡片 · 思维导图`** 三态同屏直改、本机流式语音实时跟读，并直接共用 SREC 已配置的默认 AI 模型一键口语化顺稿。
- **非线性多轨剪辑台 & AGI 空间导演套件**：支持预览画布 `⌘K` 圈选区域直改、文稿流划词即剪片、全轨道 NLE「小眼睛」效果实时旁路对比、字幕库与素材箱批量多选删除、6 套全局艺术风格 × 10 类全周期 GSAP 透明动效组件、自定义多品牌署名预设库以及 `9:16` / `3:4` 竖屏智能重构图。

完整架构与演进说明见 [导演级工作台架构与推进总计划 2.0](docs/SREC-导演级工作台架构与推进总计划-2.0.md)、[总体架构 HLD](docs/SREC-AAA-总体架构HLD-1.0.md)、[系统架构 HLD](docs/SREC-AAA-系统架构HLD-1.0.md) 与 [工程交接索引](docs/SREC-交接文档索引-2026-11-25.md)。

<p align="center">
  <img src="docs/images/editor.png" alt="SREC 编辑器：画面预览、背景设置与多轨时间线">
</p>

## 教程剪辑与包装

录完可以直接导出 MP4。进入「编辑视频」，在「＋ 添加」插入快捷键提示、步骤标签、讲者名牌、章节过场或品牌总结。点击时间线上的片段，在右侧调整。章节和总结支持在 SREC 内深度编辑、比较版本和恢复。

在编辑器左侧打开「制作」，点「编排教程」。选一次配方，写一句整体要求，预览系统按讲解安排的章节、步骤标签和片尾总结，再逐条修改、勾选和一次应用。「稍后继续」保留此次校对进度，退出重开也能续做。「我的配方」把整体要求带到下一个工程。

在「制作 → 讲解」提取原声后，输入听见的一句话就能跳到对应画面。片段目录也能直接选中已应用的包装进行修改。「最近导出」可以播放成片或在 Finder 定位。录制条「… → 项目管理」可搜索项目名称和筛选待审草稿。[整体设计与本机验收](docs/SREC-制作工作流-0.5.md)

「设置 → 扩展」提供团队品牌模板、停顿剪辑和离线字幕。团队提供已构建的模板文件夹，作者从 Finder 导入即可。在「字幕」面板可以试听候选停顿、决定保留哪些静默操作，也可以用本机模型生成字幕草稿。[模板格式与验收说明](docs/SREC-剪辑与包装-PRD.md)

## 功能

<table>
  <tr>
    <td width="50%" valign="top">
      <b>录制</b><br>
      显示器、窗口、区域，或用数据线连接的 iPhone／iPad。同时录摄像头、麦克风和系统声音。
    </td>
    <td width="50%" valign="top">
      <b>剪辑</b><br>
      分割、裁剪、重排、变速与恢复剪辑。缩略图和波形随时切换，边界自动吸附。
    </td>
  </tr>
  <tr>
    <td valign="top">
      <b>运镜</b><br>
      自动跟随光标与手动缩放；屏幕 3D 的倾斜、透视与聚焦虚化；开场动效。
    </td>
    <td valign="top">
      <b>画面</b><br>
      比例、裁切、留白、圆角、阴影、背景与样机外框；贴图、柔化与突出；场景预设。
    </td>
  </tr>
  <tr>
    <td valign="top">
      <b>光标与摄像头</b><br>
      光标样式、点击反馈、静止隐藏与时间校准；摄像头布局与出场动画。
    </td>
    <td valign="top">
      <b>导出</b><br>
      MP4 或 M4A；原始素材、1080p、1440p、4K；30／60 FPS。项目随时可以继续编辑。
    </td>
  </tr>
  <tr>
    <td valign="top">
      <b>素材与声音</b><br>
      素材箱只引用原文件；视频画中画或铺满、背景音乐与音效，有人说话时音乐自动压低。
    </td>
    <td valign="top">
      <b>字幕与动效</b><br>
      双语字幕、多种字体与出场动画，导入导出 SRT；Rive 与 SREC Motion 动效，参数可直接改。
    </td>
  </tr>
  <tr>
    <td colspan="2" valign="top">
      <b>AI 助手</b><br>
      连接你自己的 Codex 或 API Key，直接说要做什么：生成字幕、配音乐、原创动效。每次修改都能一步撤销；也可以在 Claude Code、Codex 里通过 MCP 编辑 SREC 项目。
    </td>
  </tr>
</table>

<p align="center">
  <img src="docs/images/motion.png" alt="SREC 运镜：缩放焦点、曲线与时间线片段">
</p>

## 第一次录一段窗口教程

1. 在录制条选择「窗口」，点击想录的窗口。确认页会显示窗口名称。首次录窗口默认只取该 App 的声音。播放一段声音或对麦克风说句话，就能看到各路输入有没有信号。
2. 点击「开始录制」。需要点击高亮或自动运镜时，到系统设置里给 SREC 开启辅助功能。只录屏幕时可直接使用系统光标。
3. 停止后，完成卡会显示工程保存状态。点击「导出 MP4」即可生成 H.264 成片，默认保存到 `~/Movies/SREC/导出`。快捷导出使用 30 帧和最高 1080p；自定义分辨率和帧率可进入编辑器。
4. 想给教程加字幕，点击「编辑视频」→「字幕」→「从原声生成字幕」。macOS 26 使用本机语音识别，首次使用某种录音语言可能需要下载系统语言包。已有字幕会先展示替换预览。较早版本可导入 SRT，或在「设置 → 扩展」启用离线字幕。

## 小技巧

- 录制前打开**隐形提词器**（默认极简模式，鼠标移开自动隐去边框按钮），按住右上角百分比左右搓动即可无极调节 `10%–96%` 透明度，录屏成片完全隐形。
- 准备阶段将鼠标移到**摄像头预览球**上即可就地切换圆形/圆角方/原画幅、镜像与自然美颜；双击摄像头画面中心可立即关闭摄像头。
- 录制时按 <kbd>⌃</kbd><kbd>⌥</kbd><kbd>M</kbd> 留下剪辑标记；进入剪辑台后按 <kbd>⌘</kbd><kbd>K</kbd> 框选画布任意区域即可就地生成聚光灯引线、3D 特写或打码。
- 时间线左侧各效果轨道均配备**小眼睛开关**，可一键旁路对比包装前后效果；导出时将严格遵循当前轨道启用状态。
- 在时间线上用 <kbd>⌘</kbd><kbd>C</kbd>／<kbd>⌘</kbd><kbd>V</kbd> 复制效果片段，<kbd>⌘</kbd><kbd>⇧</kbd><kbd>V</kbd> 只粘贴属性；完整快捷键见菜单栏「显示 → 快捷键速查」。

## 从源码构建

在本仓库根目录执行。需要 Apple Silicon Mac、Xcode 26+ 和本机的 Apple Development 签名证书。首次构建需要 Node.js、npm 和网络，用于准备 Sparkle、离线包装与剪辑工具；安装后的用户可直接使用随包提供的组件。

```bash
security find-identity -v -p codesigning
SREC_SIGNING_IDENTITY="<Apple Development 证书的 40 位 SHA-1>" bash build-app.sh
open ".build/local/SREC.app"
```

本地开发包显示为 **SREC**，标识符为 `local.srec.app.dev`。首次打开后按系统引导授权。项目沿用 `.dogscproject` 格式，新录制默认保存在 `~/Movies/SREC/项目`。如需继续保留旧工程的原始内容，先复制工程再编辑。

`swift build --product SREC` 只编译主程序。上述脚本还会打包字体、中英文资源、Sparkle 和 `srec-mcp`，并校验应用签名。本仓库中的上游历史标签仅供版本对照。

## 许可

源代码采用 [MIT License](LICENSE)。随附字体遵循其自身许可，见 [字体说明](Resources/Fonts/README.md)。
