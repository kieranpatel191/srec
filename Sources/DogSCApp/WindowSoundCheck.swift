import AVFoundation
import CoreAudio
import os
import RecorderCore
import ScreenCaptureKit
import SwiftUI

private struct WindowAudioCheckSelection: Equatable {
    let windowID: UInt32
    let enabled: Bool
    let scope: SystemAudioScope
    let bundleIdentifier: String?
    let attempt: UInt
}

/// Meter the same source used by the recording backend. No writer is created.
private final class PreviewAudioReceiver: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let meter = RecorderAudioMeter()
    let failed = OSAllocatedUnfairLock(initialState: false)
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio { meter.received(sampleBuffer) }
    }
    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        failed.withLock { $0 = true }
    }
}

/// Serializes the lifetime of audition inputs, including slow HAL startup.
/// Starting a recording awaits teardown of the last check and its predecessor.
@MainActor
final class WindowSoundCheckSession {
    private var job: Task<Void, Never>?
    private var generation = 0

    func run(_ work: @escaping @MainActor () async -> Void) async {
        guard !Task.isCancelled else { return }
        let previous = job
        previous?.cancel()
        generation &+= 1
        let id = generation
        let next = Task { @MainActor in
            await previous?.value
            guard !Task.isCancelled else { return }
            await work()
        }
        job = next
        await withTaskCancellationHandler { await next.value } onCancel: { next.cancel() }
        if generation == id { job = nil }
    }

    func stopAndWait(waitForTeardown: Bool = true) async {
        let active = job
        active?.cancel()
        if waitForTeardown { await active?.value }
    }
}

struct WindowSoundCheck: View {
    @ObservedObject var model: AppModel
    let windowID: UInt32
    @State private var attempt: UInt = 0
    @State private var receiver: PreviewAudioReceiver?
    @State private var failure: RecorderAudioEvidence.Status?
    @State private var selfPlaybackExcluded = true

    private var selection: WindowAudioCheckSelection {
        .init(windowID: windowID, enabled: model.configuration.recordsSystemAudio,
              scope: model.configuration.systemAudioScope,
              bundleIdentifier: model.configuration.selectedApplicationBundleIdentifier, attempt: attempt)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                if selection.enabled {
                    Text(appLocalized(selection.scope == .selectedApplication ? "请在所选 App 内播放声音。" : "请在 Mac 上播放声音。"))
                        .font(.appUI(size: 11)).foregroundStyle(RecorderStyle.muted)
                    if selection.scope == .selectedApplication {
                        Button(appLocalized("本次改录全部系统声音")) {
                            model.captureSetup.setSystemAudio(enabled: true, scope: .all)
                        }
                        .font(.appUI(size: 11)).buttonStyle(.link)
                    }
                } else if model.configuration.recordsMicrophone {
                    Text(appLocalized("请说句话，检查麦克风。"))
                        .font(.appUI(size: 11)).foregroundStyle(RecorderStyle.muted)
                }
                if failure != nil && selection.enabled {
                    Button(appLocalized("重新检测")) { attempt &+= 1 }
                        .font(.appUI(size: 11)).buttonStyle(.link)
                }
            }
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let now = ProcessInfo.processInfo.systemUptime
                let mic = model.microphoneRecorder.audioMeter.snapshot
                let system = receiver?.meter.snapshot ?? RecorderAudioEvidence()
                let systemStatus = !selection.enabled ? .off : (failure ?? (receiver == nil ? .connecting : system.status(at: now, enabled: true, recording: false)))
                VStack(alignment: .leading, spacing: 3) {
                    AudioTrackStatusLine(name: appLocalized("麦克风"),
                        status: microphoneStatus(evidence: mic, now: now), level: mic.level)
                    AudioTrackStatusLine(name: model.configuration.localizedSystemAudioSourceName,
                        status: systemStatus, level: system.level)
                    let preflight = RecorderAudioPreflight(
                        system: system,
                        microphone: mic,
                        recordsSystemAudio: selection.enabled,
                        recordsMicrophone: model.configuration.recordsMicrophone,
                        selfPlaybackExcluded: selfPlaybackExcluded
                    )
                    if selection.enabled || model.configuration.recordsMicrophone {
                        Label(appLocalized(preflight.readiness.rawValue),
                              systemImage: preflight.isReady ? "checkmark.shield" : "waveform.path.ecg")
                            .font(.appUI(size: 10))
                            .foregroundStyle(preflight.isReady ? RecorderStyle.mint : RecorderStyle.muted)
                            .accessibilityValue(appLocalized(preflight.readiness.rawValue))
                    }
                }
            }
        }
        .task(id: selection) {
            let selected = selection
            guard !model.isStartingAfterSoundCheck else { return }
            await model.soundCheckSession.run { await measure(selected) }
        }
        .onChange(of: model.isStartingAfterSoundCheck) { _, starting in
            if !starting, model.phase == .setup { attempt &+= 1 }
        }
    }

    private func microphoneStatus(evidence: RecorderAudioEvidence, now: TimeInterval) -> RecorderAudioEvidence.Status {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .denied, .restricted: return model.configuration.recordsMicrophone ? .denied : .disabledDenied
        case .notDetermined where model.configuration.recordsMicrophone: return .needsPermission
        default: return evidence.status(at: now, enabled: model.configuration.recordsMicrophone, recording: false)
        }
    }

    @MainActor private func measure(_ selected: WindowAudioCheckSelection) async {
        receiver = nil
        failure = nil
        selfPlaybackExcluded = true
        guard selected.enabled else { return }
        guard CGPreflightScreenCaptureAccess() else { failure = .denied; return }
        var stop: (() async -> Void)?
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            try Task.checkCancellation()
            guard let window = content.windows.first(where: { $0.windowID == selected.windowID }),
                  selected.bundleIdentifier == nil || window.owningApplication?.bundleIdentifier == selected.bundleIdentifier,
                  let display = content.displays.first(where: { $0.frame.intersects(window.frame) }) ?? content.displays.first else {
                failure = .unavailable
                return
            }
            let sink = PreviewAudioReceiver()
            if #available(macOS 15, *), selected.scope == .all {
                selfPlaybackExcluded = !CoreAudioSystemAudioTap.selfProcessObjectIDs().isEmpty
                let tap = SystemAudioTapSession()
                stop = { try? await tap.stop() }
                try await tap.start(scope: selected.scope, bundleIdentifier: selected.bundleIdentifier) {
                    sink.meter.received($0)
                }
            } else {
                let filter: SCContentFilter
                if selected.scope == .selectedApplication {
                    filter = SCContentFilter(desktopIndependentWindow: window)
                } else {
                    filter = SCContentFilter(display: display, excludingWindows: [])
                }
                let configuration = SCStreamConfiguration()
                configuration.width = 2
                configuration.height = 2
                configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                configuration.queueDepth = 1
                configuration.capturesAudio = true
                configuration.sampleRate = 48_000
                configuration.channelCount = 2
                let check = SCStream(filter: filter, configuration: configuration, delegate: sink)
                stop = {
                    try? await ScreenCaptureOperation.wait("stop-window-sound-check", timeout: 3,
                        timeoutMessage: appLocalized("试音结束确认超时")) {
                        check.stopCapture(completionHandler: $0)
                    }
                }
                try check.addStreamOutput(sink, type: .audio, sampleHandlerQueue: DispatchQueue(label: "local.srec.app.sound-check"))
                try await ScreenCaptureOperation.wait("start-window-sound-check", timeout: 5,
                    timeoutMessage: appLocalized("系统声音未能启动，请重新检测。")) {
                    check.startCapture(completionHandler: $0)
                }
            }
            try Task.checkCancellation()
            receiver = sink
            let deadline = ContinuousClock.now.advanced(by: .seconds(15))
            while !Task.isCancelled {
                if ContinuousClock.now >= deadline { failure = .checkEnded; break }
                if sink.failed.withLock({ $0 }) { failure = .unavailable; break }
                try await Task.sleep(for: .milliseconds(250))
            }
        } catch {
            if !Task.isCancelled {
                if case let CoreAudioSystemAudioTapError.coreAudio(_, status) = error, status == kAudioDevicePermissionsError {
                    failure = .denied
                } else {
                    let error = error as NSError
                    failure = error.domain == SCStreamErrorDomain && error.code == SCStreamError.userDeclined.rawValue ? .denied : .unavailable
                }
            }
        }
        await stop?()
    }
}

extension CaptureConfiguration {
    var localizedSystemAudioSourceName: String {
        if source == .device { return appLocalized("设备声音") }
        if systemAudioScope == .selectedApplication, let selectedApplicationName {
            return String(format: appLocalized("仅录 %@"), selectedApplicationName)
        }
        return appLocalized(systemAudioScope.rawValue)
    }
}

struct AudioTrackStatusLine: View {
    let name: String
    let status: RecorderAudioEvidence.Status
    let level: Double?

    var body: some View {
        HStack(spacing: 4) {
            Text(name)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 150, alignment: .leading)
            Text(appLocalized(status.rawValue))
                .foregroundStyle(status == .interrupted || status == .denied || status == .waitingWriter ? Color.orange : RecorderStyle.muted)
            if status == .signal || status == .writing, let level {
                ProgressView(value: level).frame(width: 34).tint(RecorderStyle.mint)
                    .accessibilityHidden(true)
            }
        }
        .font(.appUI(size: 11)).fixedSize()
        .accessibilityElement(children: .combine)
    }
}
