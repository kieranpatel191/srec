import Foundation
import RecorderCore

enum RecordingRecoveryLifecycleState: String, Codable, CaseIterable, Sendable {
    case recording = "recording"
    case paused = "paused"
    case complete = "complete"
    case failed = "failed"
    case discarded = "discarded"
    case failedToStart = "failed-to-start"
    case recovered = "recovered"
}

/// Immutable input for one recovery checkpoint. AppModel captures live state
/// on MainActor, then this value crosses to the journal actor for system probes,
/// JSON encoding and file I/O.
struct RecordingRecoverySnapshot: Sendable {
    let state: String
    let session: RecordingSession
    let frameRate: OutputFrameRate
    var measurement: FrameRateMeasurement? = nil
    var cameraDiagnostics: CameraCaptureDiagnostics? = nil
    var systemAudioDiagnostics: AudioCaptureDiagnostics? = nil
    var microphoneDiagnostics: AudioCaptureDiagnostics? = nil
    var performanceMonitor: RecordingPerformanceMonitor? = nil
    var appendsPerformanceSample = false
    var screenRelativePath = "media/screen-0001.mp4"

    var lifecycleState: RecordingRecoveryLifecycleState? {
        RecordingRecoveryLifecycleState(rawValue: state)
    }
}

/// Orders every recording-time recovery write away from MainActor. Final-state
/// writes use the same actor, so an in-flight heartbeat can never overwrite a
/// later `complete`, `failed` or `discarded` manifest.
actor RecordingRecoveryJournal {
    @discardableResult
    func persist(_ snapshot: RecordingRecoverySnapshot) throws -> RecordingPerformanceSample? {
        var sample: RecordingPerformanceSample?
        if snapshot.appendsPerformanceSample,
           let performanceSample = snapshot.performanceMonitor?.sample() {
            sample = performanceSample
            try ProjectStore.appendRecordingPerformanceSample(
                performanceSample,
                session: snapshot.session
            )
        }
        try ProjectStore.writeRecoveryManifest(
            state: snapshot.state,
            session: snapshot.session,
            frameRate: snapshot.frameRate,
            measurement: snapshot.measurement,
            cameraDiagnostics: snapshot.cameraDiagnostics,
            systemAudioDiagnostics: snapshot.systemAudioDiagnostics,
            microphoneDiagnostics: snapshot.microphoneDiagnostics,
            performanceSummary: snapshot.performanceMonitor?.summary,
            screenRelativePath: snapshot.screenRelativePath
        )
        return sample
    }
}
