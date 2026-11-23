import AVFoundation
import Foundation
import os

/// The meter tracks the last actual PCM callback separately from the last
/// accepted writer append. An enabled input alone is never evidence of sound.
struct RecorderAudioEvidence: Equatable, Sendable {
    var receivedAt: TimeInterval?
    var writtenAt: TimeInterval?
    var measuredAt: TimeInterval?
    var level: Double?

    enum Status: String, Equatable, Sendable {
        case checkEnded = "检测已结束"
        case off = "已关闭"
        case disabledDenied = "已关闭（未授权）"
        case connecting = "正在连接，若系统询问请允许"
        case noData = "暂无采样"
        case silent = "未检测到声音"
        case signal = "检测到声音"
        case received = "收到采样"
        case waitingWriter = "等待写入"
        case writing = "正在录入声音"
        case writingQuiet = "当前未检测到声音"
        case writingUnmeasured = "正在写入，音量未知"
        case paused = "已暂停"
        case interrupted = "已中断"
        case denied = "未授权"
        case needsPermission = "等待授权"
        case unavailable = "无法检测"
    }

    func status(at now: TimeInterval, enabled: Bool, recording: Bool,
                paused: Bool = false, interrupted: Bool = false) -> Status {
        if interrupted { return .interrupted }
        guard enabled else { return .off }
        if paused { return .paused }
        guard let receivedAt, now - receivedAt < 1.5 else { return .noData }
        if recording {
            guard let writtenAt, now - writtenAt < 1.5 else { return .waitingWriter }
            guard let level, level.isFinite else { return .writingUnmeasured }
            return level > 0 ? .writing : .writingQuiet
        }
        guard let level, level.isFinite else { return .received }
        return level > 0 ? .signal : .silent
    }
}

/// A small, reusable decision model for the recorder's preflight surface.
/// It deliberately describes evidence, not permissions or device discovery.
/// Callers can use it before a recording starts and keep the same semantics
/// while the recording is being written.
struct RecorderAudioPreflight: Equatable, Sendable {
    enum Readiness: String, Equatable, Sendable {
        case ready = "声音已准备好"
        case noInputs = "未开启声音输入"
        case waitingForSignal = "等待声音信号"
        case microphoneMissing = "麦克风没有采样"
        case systemAudioMissing = "系统声音没有采样"
        case selfPlaybackRisk = "需要排除 SREC 自身播放"
    }

    var system: RecorderAudioEvidence
    var microphone: RecorderAudioEvidence
    var recordsSystemAudio: Bool
    var recordsMicrophone: Bool
    var selfPlaybackExcluded: Bool

    var readiness: Readiness {
        guard recordsSystemAudio || recordsMicrophone else { return .noInputs }
        if recordsSystemAudio && !selfPlaybackExcluded { return .selfPlaybackRisk }
        if recordsSystemAudio && system.level == nil { return .waitingForSignal }
        if recordsMicrophone && microphone.level == nil { return .waitingForSignal }
        if recordsSystemAudio && (system.level ?? 0) <= 0 { return .systemAudioMissing }
        if recordsMicrophone && (microphone.level ?? 0) <= 0 { return .microphoneMissing }
        return .ready
    }

    var isReady: Bool { readiness == .ready }
}

final class RecorderAudioMeter: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: RecorderAudioEvidence())
    var snapshot: RecorderAudioEvidence { state.withLock { $0 } }

    func reset() { state.withLock { $0 = RecorderAudioEvidence() } }

    func received(level: Double?) {
        let now = ProcessInfo.processInfo.systemUptime
        state.withLock { state in
            state.receivedAt = now
            state.measuredAt = now
            state.level = level
        }
    }

    func received(_ buffer: CMSampleBuffer) {
        guard CMSampleBufferDataIsReady(buffer), CMSampleBufferGetNumSamples(buffer) > 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let measure = state.withLock { state in
            state.receivedAt = now
            if let last = state.measuredAt, now - last < 0.1 { return false }
            state.measuredAt = now
            return true
        }
        if measure {
            let level = MicrophoneRecorder.inputLevel(from: buffer)
            state.withLock { if $0.measuredAt == now { $0.level = level } }
        }
    }

    func wrote() { state.withLock { $0.writtenAt = ProcessInfo.processInfo.systemUptime } }
}
