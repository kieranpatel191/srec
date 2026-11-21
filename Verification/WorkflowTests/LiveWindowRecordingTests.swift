import AppKit
import AVFoundation
import RecorderCore
import XCTest
@testable import SRECApp

/// An opt-in hardware check. The fixture identity is fixed so an unattended
/// run cannot accidentally record another app, a whole display or a microphone.
final class LiveWindowRecordingTests: XCTestCase {
    @MainActor
    func testRecordOnlyFixtureWindowThenArchiveAndExport() async throws {
        let env = ProcessInfo.processInfo.environment
        let directory = try XCTUnwrapOrSkip(env["SREC_WORKFLOW_LIVE_DIR"])
        let evidence = URL(fileURLWithPath: directory, isDirectory: true)
        let includeAudio = env["SREC_WORKFLOW_SAMPLE_AUDIO"] == "1"
        let includeClicks = env["SREC_WORKFLOW_SAMPLE_CLICKS"] == "1"
        _ = NSApplication.shared
        let selector = SoundCheckSelector()
        let setup = CaptureSetupController(configuration: CaptureConfiguration(captureFrameRate: .fps30),
                                           presenter: selector)
        let model = AppModel(workspace: ProjectWorkspace(), captureSetup: setup)
        await model.verifyRequiredRecordingPermissions()
        XCTAssertTrue(model.hasRequiredRecordingPermissions, "测试宿主需要系统屏幕录制权限")
        guard model.hasRequiredRecordingPermissions else { return }
        model.selectCaptureSource(.window)
        try await wait(until: { !setup.isRefreshingWindows })
        let window = try XCTUnwrap(setup.availableWindows.first {
            $0.applicationBundleIdentifier == "local.srec.sample" && $0.title.contains("SREC QA")
        }, "请启动指定的独立测试窗口")
        if includeClicks {
            guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else {
                XCTFail("录制与发送测试点击需要测试宿主的辅助功能权限")
                return
            }
            try await activateFixture(window)
        }
        selector.onWindowSelect?(window, try XCTUnwrap(setup.selectionToken))
        XCTAssertEqual(setup.windowForSoundCheck?.id, window.id)
        XCTAssertEqual(model.phase, .setup)
        if includeAudio {
            // This combination normally uses SCRecordingOutput for video
            // alone. Window-scoped sound instead requires the joint A/V writer.
            var configuration = setup.configuration
            configuration.captureFrameRate = .fps30
            configuration.captureCodec = .h264
            setup.replaceConfiguration(configuration)
        }
        setup.setSystemAudio(enabled: includeAudio, scope: .selectedApplication)
        model.recordingTitleDraft = "SREC-QA-" + String(UUID().uuidString.prefix(8))
        guard !model.configuration.recordsCamera, !model.configuration.recordsMicrophone else {
            XCTFail("实机用例只能采集指定窗口及其可选设备内声音")
            return
        }
        model.startAfterWindowSoundCheck(windowID: window.id)
        try await wait(until: { model.phase != .setup || (!model.isStartingAfterSoundCheck && model.errorMessage != nil) })
        try await wait(until: { model.phase == .recording || model.phase == .setup })
        guard model.phase == .recording else {
            XCTFail("录制准备失败 \(model.errorMessage ?? "")")
            return
        }
        var heardAudio = false
        let expectedX: [Double] = [0.25, 0.75]
        var acknowledgedClicks = 0
        let originalPointer = includeClicks ? CGEvent(source: nil)?.location : nil
        var lastPostedPoint: CGPoint?
        defer {
            if let originalPointer, let lastPostedPoint, let current = CGEvent(source: nil)?.location,
               current != originalPointer, hypot(current.x - lastPostedPoint.x, current.y - lastPostedPoint.y) < 2 {
                CGWarpMouseCursorPosition(originalPointer)
            }
        }
        for tick in 0..<24 {
            try await Task.sleep(for: .milliseconds(200))
            if includeClicks, tick == 3 || tick == 17 {
                do {
                    try await clickFixture(window, fractionX: expectedX[acknowledgedClicks]) { lastPostedPoint = $0 }
                    acknowledgedClicks += 1
                } catch {
                    XCTFail("点击校验失败，已停止发送事件：\(error.localizedDescription)")
                    break
                }
            }
            let audio = model.recorder.liveSystemAudioEvidence
            if audio.status(at: ProcessInfo.processInfo.systemUptime, enabled: includeAudio, recording: true) == .writing {
                heardAudio = true
            }
        }
        model.stopRecording()
        try await wait(until: { model.phase != .finishing })
        XCTAssertEqual(model.phase, .recordingComplete, model.errorMessage ?? "")
        let package = try XCTUnwrap(model.currentSession?.packageURL)
        let opened = try ProjectOpenSnapshot.load(at: package)
        XCTAssertTrue(opened.isSaved)
        XCTAssertEqual(opened.project.capture.windowID, window.id)
        XCTAssertEqual(opened.project.capture.selectedApplicationBundleIdentifier, "local.srec.sample")
        XCTAssertNotNil(opened.recordingURL)
        let clicks = opened.pointerEvents.filter { $0.kind == .leftClick }
        let zooms = opened.project.zoomAnimations.filter { $0.origin == .automatic }
        if includeClicks {
            XCTAssertEqual(acknowledgedClicks, 2, "测试窗口应接收到两个真实点击")
            XCTAssertEqual(clicks.count, 2, "保存的工程应包含且仅包含两个测试点击")
            XCTAssertEqual(zooms.count, 2, "两个独立操作应产生两个自动镜头")
            for (click, x) in zip(clicks, expectedX) {
                XCTAssertEqual(click.location.x, x, accuracy: 0.04)
                XCTAssertEqual(click.location.y, 0.5, accuracy: 0.07)
                XCTAssertTrue(zooms.contains { abs($0.focus.x - x) < 0.06 && abs($0.focus.y - click.location.y) < 0.07 &&
                    $0.startTime <= click.time + 0.1 && $0.endTime >= click.time - 0.1 },
                    "自动镜头的焦点和时间必须对应经过确认的点击")
            }
        }
        await model.exportCompletedRecording()
        let output = try XCTUnwrap(model.exporter.lastExportURL, model.completionExportError ?? "")
        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration)
        XCTAssertGreaterThan(duration.seconds, 3)
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(video.count, 1)
        let frameGenerator = AVAssetImageGenerator(asset: asset)
        let frame = try await frameGenerator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
        XCTAssertGreaterThan(frame.width, 300)
        let source = try XCTUnwrap(opened.recordingURL)
        var result = ["project": package.path, "source": source.path,
                      "mp4": output.path, "seconds": String(duration.seconds),
                      "audioTracks": String(audio.count), "heardAudio": String(heardAudio),
                      "requestedClicks": String(includeClicks), "fixtureAcknowledgements": String(acknowledgedClicks),
                      "recordedClicks": String(clicks.count), "automaticZooms": String(zooms.count)]
        if includeAudio {
            XCTAssertTrue(heardAudio, "没有同时观察到非静音信号和成功写盘")
            XCTAssertEqual(audio.count, 1)
            for (name, url) in [("source", source), ("mp4", output)] {
                // The 440 Hz fixture fades in and out once a second. Inspect
                // two half-period-spaced windows to include one loud portion.
                let peak = try [1.0, 1.5].map { start in
                    let samples = try AudioToneFixture.samples(in: url, startingAt: start)
                    return AudioToneFixture.amplitude(at: 440, in: samples)
                }.max() ?? 0
                XCTAssertGreaterThan(peak, 0.001, "\(name) 没有录到测试窗口播放的 440 Hz 声音")
                result[name + "440HzAmplitude"] = String(peak)
            }
        }
        try JSONEncoder().encode(result).write(to: evidence.appendingPathComponent(includeAudio ? "window-with-audio.json" : "window.json"))
    }

    @MainActor private func activateFixture(_ window: CaptureWindowInfo) async throws {
        let app = try XCTUnwrap(NSRunningApplication(processIdentifier: window.applicationProcessID))
        guard app.bundleIdentifier == "local.srec.sample", !app.isTerminated else { throw FixtureError.wrongTarget }
        _ = app.activate(options: [.activateAllWindows])
        try await wait(until: { NSWorkspace.shared.frontmostApplication?.processIdentifier == window.applicationProcessID })
    }

    @MainActor private func clickFixture(_ window: CaptureWindowInfo, fractionX: Double, postedAt: (CGPoint) -> Void) async throws {
        // Resolve the current frame and title by exact window ID. The hit test
        // also detects floating panels over the sample. No fallback target.
        func target() throws -> (point: CGPoint, count: Int) {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == window.applicationProcessID,
                  NSRunningApplication(processIdentifier: window.applicationProcessID)?.bundleIdentifier == "local.srec.sample",
                  let rows = CGWindowListCopyWindowInfo([.optionIncludingWindow], window.id) as? [[String: Any]],
                  let row = rows.first,
                  (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value == window.id,
                  (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == window.applicationProcessID,
                  let title = row[kCGWindowName as String] as? String, title.hasPrefix("SREC QA · clicks "),
                  let count = Int(title.dropFirst("SREC QA · clicks ".count)),
                  let dict = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: dict as CFDictionary) else { throw FixtureError.wrongTarget }
            let point = CGPoint(x: frame.minX + frame.width * fractionX, y: frame.midY)
            let appKit = CGPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
            guard NSWindow.windowNumber(at: appKit, belowWindowWithWindowNumber: 0) == Int(window.id)
            else { throw FixtureError.obscured }
            return (point, count)
        }

        let first = try target()
        let source = try XCTUnwrap(CGEventSource(stateID: .hidSystemState))
        let down = try XCTUnwrap(CGEvent(mouseEventSource: source, mouseType: .leftMouseDown,
                                         mouseCursorPosition: first.point, mouseButton: .left))
        let up = try XCTUnwrap(CGEvent(mouseEventSource: source, mouseType: .leftMouseUp,
                                       mouseCursorPosition: first.point, mouseButton: .left))
        // WindowServer annotates events with the actual dispatch target after
        // the recorder's session tap. Discard our tagged events if the system
        // resolves another PID/window or if a last-moment hit test fails.
        let gate = FixtureClickGate(pid: window.applicationProcessID, windowID: window.id, accepts: {
            (try? target().point) == first.point
        })
        guard let tap = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap,
            options: .defaultTap, eventsOfInterest: (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue),
            callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                let gate = Unmanaged<FixtureClickGate>.fromOpaque(info).takeUnretainedValue()
                guard type == .leftMouseDown || type == .leftMouseUp,
                      event.getIntegerValueField(.eventSourceUserData) == gate.tag else { return Unmanaged.passUnretained(event) }
                let pid = event.getIntegerValueField(.eventTargetUnixProcessID)
                let eventWindow = event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent)
                let allowed = MainActor.assumeIsolated { gate.allow(targetPID: pid, targetWindow: eventWindow) }
                return allowed ? Unmanaged.passUnretained(event) : nil
            }, userInfo: Unmanaged.passUnretained(gate).toOpaque()),
              let runSource = CFMachPortCreateRunLoopSource(nil, tap, 0) else { throw FixtureError.guardUnavailable }
        CFRunLoopAddSource(CFRunLoopGetMain(), runSource, .commonModes)
        defer {
            CFMachPortInvalidate(tap)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runSource, .commonModes)
            withExtendedLifetime(gate) {}
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap), try target().point == first.point else { throw FixtureError.obscured }
        postedAt(first.point)
        for event in [down, up] {
            event.setIntegerValueField(.eventSourceUserData, value: gate.tag)
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cghidEventTap)
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while try target().count != first.count + 1 || gate.forwarded != 2 {
            if gate.rejected { throw FixtureError.obscured }
            guard ContinuousClock.now < deadline else { throw FixtureError.noReceipt }
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    @MainActor private final class FixtureClickGate {
        let tag = Int64.random(in: 1...Int64.max)
        let pid: pid_t
        let windowID: UInt32
        let accepts: () -> Bool
        var forwarded = 0
        var rejected = false

        init(pid: pid_t, windowID: UInt32, accepts: @escaping () -> Bool) {
            self.pid = pid; self.windowID = windowID; self.accepts = accepts
        }

        func allow(targetPID: Int64, targetWindow: Int64) -> Bool {
            guard !rejected, targetPID == Int64(pid), targetWindow == Int64(windowID), accepts()
            else {
                NSLog("SREC QA blocked click; dispatch PID %lld / window %lld, expected %d / %u",
                      targetPID, targetWindow, pid, windowID)
                rejected = true
                return false
            }
            forwarded += 1
            return true
        }
    }

    private enum FixtureError: LocalizedError {
        case wrongTarget, obscured, noReceipt, guardUnavailable
        var errorDescription: String? {
            switch self {
            case .wrongTarget: return "当前前台应用、窗口 ID 或回执标题与 SREC QA 不符。"
            case .obscured: return "测试点未命中指定窗口，或窗口已被遮挡。"
            case .noReceipt: return "指定测试窗口没有确认收到这次点击。"
            case .guardUnavailable: return "无法安装仅限测试窗口的事件路由，未发送点击。"
            }
        }
    }

    @MainActor private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(35))
        while !condition() {
            if ContinuousClock.now > deadline { throw XCTWaiterError.timeout }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private enum XCTWaiterError: Error { case timeout }
    private func XCTUnwrapOrSkip(_ directory: String?) throws -> String {
        guard let directory else { throw XCTSkip("仅在指定独立测试窗口及验收目录时运行实机录制") }
        return directory
    }
}
