<p align="center">
  <img src="Resources/AppIconMaster.png" width="128" alt="SREC">
</p>

<h1 align="center">SREC</h1>

<p align="center">
  <b>录得清楚，剪得轻松，运镜自然。</b><br>
  macOS 原生的录屏与轻量剪辑工具。
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-111111?style=flat-square" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-111111?style=flat-square" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/简体中文%20%7C%20English-111111?style=flat-square" alt="简体中文 | English">
  <img src="https://img.shields.io/badge/license-MIT-5aaeff?style=flat-square" alt="MIT License">
</p>

SREC 是基于 [DogSC](https://github.com/laogou717/dogsc) 的本地二次开发版本。上游作者为神烦老狗。下图展示上游编辑器与运镜界面。二次开发的优先级与验收条件见[四视角审查](docs/SREC-四视角审查.md)。

0.9.0 起，自动编排统一支持四种内容模式：教程、AI 产品介绍、口播录屏和项目介绍。录制完成后可以直接导出 MP4，也可以进入「自动编排这段内容」，选择模式和一句整体要求，先审阅章节、字幕、停顿、运镜和包装，再一次应用到时间线。产品介绍和项目介绍会优先引用真实讲解与画面证据，项目介绍覆盖背景、问题、方案、架构或流程、演示、成果和下一步。

工程契约与插件边界见 [自动编排 PRD](docs/SREC-自动编排PRD-1.0.md)、[自动编排 HLD](docs/SREC-自动编排HLD-1.0.md) 和 [开源能力桥接研究](docs/SREC-开源能力桥接研究-0.8.md)。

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

- 录制时按 <kbd>⌃</kbd><kbd>⌥</kbd><kbd>M</kbd> 留下剪辑标记，之后在时间线上找回口误或重点。
- 悬浮备忘录可以当提词器用，它不会被录进画面。
- 在时间线上用 <kbd>⌘</kbd><kbd>C</kbd>／<kbd>⌘</kbd><kbd>V</kbd> 复制效果片段，<kbd>⌘</kbd><kbd>⇧</kbd><kbd>V</kbd> 只粘贴属性。
- 完整快捷键见菜单栏「显示 → 快捷键速查」。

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
