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

    private var selection: WindowAudioCheckSelection {
        .init(windowID: windowID, enabled: model.configuration.recordsSystemAudio,
              scope: model.configuration.systemAudioScope,
              bundleIdentifier: model.configuration.selectedApplicationBundleIdentifier, attempt: attempt)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(appLocalized("说句话或播放声音，检查两路输入。"))
                    .font(.appUI(size: 11)).foregroundStyle(RecorderStyle.muted)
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
                    AudioTrackStatusLine(name: appLocalized(selection.scope == .selectedApplication ? "所选窗口 App" : "全部系统声音"),
                        status: systemStatus, level: system.level)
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
            if #available(macOS 15, *) {
                let tap = SystemAudioTapSession()
                stop = { try? await tap.stop() }
                try await tap.start(scope: selected.scope, bundleIdentifier: selected.bundleIdentifier) {
                    sink.meter.received($0)
                }
            } else {
                let filter: SCContentFilter
                if selected.scope == .selectedApplication {
                    guard let app = window.owningApplication,
                          app.bundleIdentifier == selected.bundleIdentifier else { failure = .unavailable; return }
                    filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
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
                stop = { try? await check.stopCapture() }
                try check.addStreamOutput(sink, type: .audio, sampleHandlerQueue: DispatchQueue(label: "local.srec.app.sound-check"))
                try await check.startCapture()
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

struct AudioTrackStatusLine: View {
    let name: String
    let status: RecorderAudioEvidence.Status
    let level: Double?

    var body: some View {
        HStack(spacing: 4) {
            Text(name)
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
