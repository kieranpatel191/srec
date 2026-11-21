# SREC 单窗口录制验收

这个 AppKit 样例显示动态圆点、计时器与两个点击目标。标题中的点击次数是样例实际收到的事件回执。程序只绘制测试画面，音频开关只控制内存生成的 440 Hz 测试音。窗口标识为 `local.srec.sample`。

在仓库根目录的第一个终端运行下面的命令。默认只显示静音窗口。关闭窗口即可退出，下次验证前请先退出旧的 SREC QA 实例。

```sh
Verification/WindowFixture/run.sh
```

需要验证系统声音时，在启动命令末尾加 `--audio`。只想检查编译与签名时用 `--build-only`。每次构建在新建的私有临时目录，终端会打印完成的 App 路径。

在第二个终端先编译测试宿主。下面不会启动录制。

```sh
env -u SREC_WORKFLOW_LIVE_DIR swift test --filter LiveWindowRecordingTests
```

准备好后按需要设置开关，再运行同一个用例。点击测试要求测试宿主已有辅助功能权限，窗口保持在前台，两处目标均可见。普通单窗口录制只要求屏幕录制权限。

```sh
qa_dir="$(mktemp -d "${TMPDIR:-/tmp}/srec-proof.XXXXXX")"
mkdir -p "$qa_dir/home" "$qa_dir/projects" "$qa_dir/exports"
CFFIXED_USER_HOME="$qa_dir/home" \
SREC_WORKFLOW_LIVE_DIR="$qa_dir" \
SREC_WORKFLOW_SAMPLE_AUDIO=0 \
SREC_WORKFLOW_SAMPLE_CLICKS=0 \
xcrun xctest -XCTest SRECWorkflowTests.LiveWindowRecordingTests/testRecordOnlyFixtureWindowThenArchiveAndExport \
    -local.srec.app.projects-folder "$qa_dir/projects" \
    -local.srec.app.export-directory "$qa_dir/exports" \
    "$(swift build --show-bin-path)/SRECPackageTests.xctest"
```

| 开关 | 开启方式 | 检查内容 |
|---|---|---|
| 录制 | `SREC_WORKFLOW_LIVE_DIR` 为已创建的目录 | 指定窗口 → 试音页开始按钮 → 停止 → 保存工程 → 导出 MP4，验证编码视频可解码。 |
| 系统音 | 样例程序加 `--audio`，测试设 `SREC_WORKFLOW_SAMPLE_AUDIO=1` | 按 H.264、30 帧录制所选窗口及其应用声音。检查录制时有信号且写盘，再独立解码工程原片和导出的 MP4，分别验证 440 Hz 测试音。需要本机安装 ffmpeg。 |
| 点击与运镜 | 测试设 `SREC_WORKFLOW_SAMPLE_CLICKS=1` | 点击 A、B，核对样例回执、归档中的两个坐标、自动镜头的时间与焦点。 |

测试使用蓝色样例窗口，麦克风、摄像头均关闭。点击校验会先激活指定测试进程，再逐次核对前台 PID、窗口 ID 和点位命中。无法确认时用例停止发送点击。执行期间请让测试窗口保持可见，避免操作鼠标。报告位于 `$qa_dir/window.json` 或 `$qa_dir/window-with-audio.json`，其中记录工程和 MP4 的实际路径；该目录和样例构建目录都予以保留。
