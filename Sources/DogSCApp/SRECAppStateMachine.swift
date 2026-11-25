import Foundation
import RecorderCore

// MARK: - Canonical Explicit State Machines & UX / DX / AX Projections

/// Canonical UX visual & motion contract attached to every explicit state so UI chrome,
/// animation curves, and accessibility descriptions never diverge across views.
enum SRECVisualTone: String, Codable, Equatable, Sendable {
    case neutral
    case accent
    case liveRecording
    case warning
    case success
    case critical
}

enum SRECMotionCurveToken: String, Codable, Equatable, Sendable {
    /// `RecorderMotion.morph` — island geometry & phase morphing (`response: 0.5, damping: 0.82`)
    case islandMorph
    /// `RecorderMotion.settle` — popover/disclosure expansion (`response: 0.28, damping: 0.86`)
    case panelSettle
    /// `RecorderMotion.quick` — tactile toggle/tab/badge crossfade (`0.16s` snappy)
    case quickSnap
    /// Continuous breathing indicator (`0.9s` easeInOut)
    case livePulse
}

struct SRECStateVisualSpec: Equatable, Sendable {
    let badgeTitle: String
    let subtitle: String?
    let tone: SRECVisualTone
    let motion: SRECMotionCurveToken
    let blocksDestructiveNavigation: Bool
}

/// Explicit recording substate replacing the 8-combination boolean cross-product
/// (`isRecordingPaused` × `isPauseTransitioning` × `stopRequestedDuringPauseTransition`).
enum RecordingActivityExplicitState: Equatable, Sendable {
    case live
    case pausing(stopQueued: Bool)
    case paused
    case resuming(stopQueued: Bool)

    var code: String {
        switch self {
        case .live: "live"
        case let .pausing(stopQueued): stopQueued ? "pausing_stop_queued" : "pausing"
        case .paused: "paused"
        case let .resuming(stopQueued): stopQueued ? "resuming_stop_queued" : "resuming"
        }
    }

    var visualSpec: SRECStateVisualSpec {
        switch self {
        case .live:
            SRECStateVisualSpec(
                badgeTitle: appLocalized("正在录制"),
                subtitle: nil,
                tone: .liveRecording,
                motion: .livePulse,
                blocksDestructiveNavigation: true
            )
        case let .pausing(stopQueued):
            SRECStateVisualSpec(
                badgeTitle: appLocalized(stopQueued ? "正在结束录制…" : "正在暂停…"),
                subtitle: nil,
                tone: .warning,
                motion: .quickSnap,
                blocksDestructiveNavigation: true
            )
        case .paused:
            SRECStateVisualSpec(
                badgeTitle: appLocalized("已暂停"),
                subtitle: nil,
                tone: .warning,
                motion: .quickSnap,
                blocksDestructiveNavigation: true
            )
        case let .resuming(stopQueued):
            SRECStateVisualSpec(
                badgeTitle: appLocalized(stopQueued ? "正在结束录制…" : "正在继续录制…"),
                subtitle: nil,
                tone: .accent,
                motion: .quickSnap,
                blocksDestructiveNavigation: true
            )
        }
    }
}

/// Explicit camera input readiness state replacing `(recordsCamera, cameraRuntimeFormat, cameraPreparationNeedsRetry)`.
enum CameraInputExplicitState: Equatable, Sendable {
    case off
    case connecting(deviceID: String?)
    case live(formatLabel: String)
    case failedNeedsRetry(deviceID: String?)

    var code: String {
        switch self {
        case .off: "off"
        case .connecting: "connecting"
        case .live: "live"
        case .failedNeedsRetry: "failed_needs_retry"
        }
    }
}

/// Explicit real-time beauty preview & engine state replacing `(captureMode, hasActiveParameters, isComparingOriginalBeauty, diagnostics)`.
enum BeautyPreviewExplicitState: Equatable, Sendable {
    case off
    case standbyNoParameters(slot: CameraBeautyProfileStore.ModeSlot)
    case active(
        slot: CameraBeautyProfileStore.ModeSlot,
        customized: Bool,
        provider: String,
        trackingState: CameraBeautyAnalysisState
    )
    case comparingOriginal(slot: CameraBeautyProfileStore.ModeSlot)

    var code: String {
        switch self {
        case .off: "off"
        case .standbyNoParameters: "standby_zero_params"
        case .active: "active"
        case .comparingOriginal: "comparing_original"
        }
    }
}

/// Explicit editor media session readiness distinguishing initial load, bridge reload, verified ready, and failure.
enum EditorMediaExplicitState: Equatable, Sendable {
    case empty
    case loadingInitial(generation: UInt64)
    case reloadingWithBridge(generation: UInt64, bridgeGeneration: UInt64)
    case ready(generation: UInt64)
    case failed(generation: UInt64, message: String)

    var code: String {
        switch self {
        case .empty: "empty"
        case .loadingInitial: "loading_initial"
        case .reloadingWithBridge: "reloading_with_bridge"
        case .ready: "ready"
        case .failed: "failed"
        }
    }
}

/// Explicit export state replacing `(isExporting, status.stage, lastExportURL, errorMessage)`.
enum ExportExplicitState: Equatable, Sendable {
    case idle
    case running(stageCode: String, progress: Double)
    case cancelling
    case completed(path: String)
    case failed(message: String)

    var code: String {
        switch self {
        case .idle: "idle"
        case .running: "running"
        case .cancelling: "cancelling"
        case .completed: "completed"
        case .failed: "failed"
        }
    }
}

/// Master hierarchical workspace state eliminating invalid `AppPhase × RecorderTransitionStage` pairs.
enum WorkspaceExplicitState: Equatable, Sendable {
    case permissionGate(source: String)
    case setup(selectingSource: Bool, selectedSource: String?)
    case preparingCapture(stageTitle: String)
    case recording(RecordingActivityExplicitState)
    case finalizingCapture(stageTitle: String, hasActiveCaptureRun: Bool)
    case completionDecision(isResolving: Bool, exportError: String?)
    case editor(sessionID: UUID, persistenceCode: String, isMediaExchangeRunning: Bool)

    var phaseCode: String {
        switch self {
        case .permissionGate: "permission_gate"
        case .setup: "setup"
        case .preparingCapture: "preparing_capture"
        case .recording: "recording"
        case .finalizingCapture: "finalizing_capture"
        case .completionDecision: "completion_decision"
        case .editor: "editor"
        }
    }

    var visualSpec: SRECStateVisualSpec {
        switch self {
        case .permissionGate:
            SRECStateVisualSpec(
                badgeTitle: appLocalized("需要录屏权限"),
                subtitle: appLocalized("授权后自动继续所选录制方式"),
                tone: .warning,
                motion: .panelSettle,
                blocksDestructiveNavigation: false
            )
        case let .setup(selectingSource, _):
            SRECStateVisualSpec(
                badgeTitle: appLocalized(selectingSource ? "正在选择录制区域" : "准备就绪"),
                subtitle: nil,
                tone: selectingSource ? .accent : .neutral,
                motion: .islandMorph,
                blocksDestructiveNavigation: false
            )
        case let .preparingCapture(stageTitle):
            SRECStateVisualSpec(
                badgeTitle: stageTitle,
                subtitle: appLocalized("可随时取消"),
                tone: .accent,
                motion: .islandMorph,
                blocksDestructiveNavigation: true
            )
        case let .recording(activity):
            activity.visualSpec
        case let .finalizingCapture(stageTitle, _):
            SRECStateVisualSpec(
                badgeTitle: stageTitle,
                subtitle: nil,
                tone: .accent,
                motion: .islandMorph,
                blocksDestructiveNavigation: true
            )
        case let .completionDecision(isResolving, exportError):
            SRECStateVisualSpec(
                badgeTitle: appLocalized(isResolving ? "正在处理录制结果…" : "录制已完成"),
                subtitle: exportError,
                tone: exportError == nil ? .success : .warning,
                motion: .panelSettle,
                blocksDestructiveNavigation: isResolving
            )
        case let .editor(_, persistenceCode, isMediaExchangeRunning):
            SRECStateVisualSpec(
                badgeTitle: appLocalized(isMediaExchangeRunning ? "正在替换工程媒体…" : "编辑器已就绪"),
                subtitle: persistenceCode == "saving" ? appLocalized("正在保存…") : nil,
                tone: persistenceCode == "failed" ? .critical : .neutral,
                motion: .quickSnap,
                blocksDestructiveNavigation: isMediaExchangeRunning
            )
        }
    }
}

/// Complete, side-effect-free UX + DX + AX runtime state snapshot of SREC.
struct SRECAppStateSnapshot: Equatable, Sendable {
    let workspace: WorkspaceExplicitState
    let cameraInput: CameraInputExplicitState
    let beautyPreview: BeautyPreviewExplicitState
    let editorMedia: EditorMediaExplicitState
    let exportState: ExportExplicitState
    let editorAttached: Bool
    let isPlaying: Bool
    let recoverableProjectCount: Int
    let recentProjectCount: Int
    let validActions: [String]

    @MainActor
    static func capture(
        appModel: AppModel?,
        editorStore: EditorStore?,
        playback: EditorPlaybackController?,
        mediaSession: EditorMediaSession? = nil
    ) -> SRECAppStateSnapshot {
        guard let model = appModel else {
            let attached = editorStore != nil
            return SRECAppStateSnapshot(
                workspace: .editor(
                    sessionID: UUID(),
                    persistenceCode: "clean",
                    isMediaExchangeRunning: false
                ),
                cameraInput: .off,
                beautyPreview: .off,
                editorMedia: Self.projectEditorMedia(mediaSession: mediaSession, playback: playback, attached: attached),
                exportState: .idle,
                editorAttached: attached,
                isPlaying: playback?.isPlaying ?? false,
                recoverableProjectCount: 0,
                recentProjectCount: 0,
                validActions: attached ? Self.editorActions(mediaReady: playback?.preparedMedia != nil) : ["app.state", "app.help"]
            )
        }

        let persistenceCode: String = switch model.persistenceStatus {
        case .clean: "clean"
        case .saving: "saving"
        case .failed: "failed"
        }

        let workspace: WorkspaceExplicitState
        if let pendingSource = model.pendingPermissionSource, model.phase == .setup {
            workspace = .permissionGate(source: String(describing: pendingSource))
        } else {
            switch model.phase {
            case .setup:
                workspace = .setup(
                    selectingSource: model.captureSetup.isPresentingSelection,
                    selectedSource: model.selectedCaptureSource.map { String(describing: $0) }
                )
            case .preparing:
                workspace = .preparingCapture(stageTitle: model.recorderTransitionStage.title)
            case .recording:
                let activity: RecordingActivityExplicitState
                if model.isPauseTransitioning {
                    activity = model.isRecordingPaused
                        ? .resuming(stopQueued: model.stopRequestedDuringPauseTransition)
                        : .pausing(stopQueued: model.stopRequestedDuringPauseTransition)
                } else {
                    activity = model.isRecordingPaused ? .paused : .live
                }
                workspace = .recording(activity)
            case .finishing:
                workspace = .finalizingCapture(
                    stageTitle: model.recorderTransitionStage.title,
                    hasActiveCaptureRun: model.recordingRuns.active != nil
                )
            case .recordingComplete:
                workspace = .completionDecision(
                    isResolving: model.isResolvingCompletedRecording,
                    exportError: model.completionExportError
                )
            case .editor:
                workspace = .editor(
                    sessionID: model.editorSessionID,
                    persistenceCode: persistenceCode,
                    isMediaExchangeRunning: model.isMediaExchangeRunning
                )
            }
        }

        let cameraInput: CameraInputExplicitState
        if model.cameraPreparationNeedsRetry {
            cameraInput = .failedNeedsRetry(deviceID: model.configuration.cameraDeviceID)
        } else if !model.configuration.recordsCamera {
            cameraInput = .off
        } else if let fmt = model.cameraRuntimeFormat {
            cameraInput = .live(formatLabel: fmt.label)
        } else {
            cameraInput = .connecting(deviceID: model.configuration.cameraDeviceID)
        }

        let beautySettings = model.recordingCameraBeauty
        let beautyPreview: BeautyPreviewExplicitState
        if beautySettings.captureMode == .original {
            beautyPreview = .off
        } else if model.isComparingOriginalBeauty {
            beautyPreview = .comparingOriginal(slot: model.activeBeautyModeSlot)
        } else if !beautySettings.hasActiveParameters {
            beautyPreview = .standbyNoParameters(slot: model.activeBeautyModeSlot)
        } else {
            beautyPreview = .active(
                slot: model.activeBeautyModeSlot,
                customized: model.isActiveBeautyModeCustomized,
                provider: model.cameraBeautyDiagnostics.provider,
                trackingState: model.cameraBeautyDiagnostics.state
            )
        }

        let exporter = model.exporter
        let exportState: ExportExplicitState
        if exporter.isExporting {
            if exporter.status.stage == .cancelling {
                exportState = .cancelling
            } else {
                exportState = .running(
                    stageCode: String(describing: exporter.status.stage),
                    progress: exporter.exportProgress
                )
            }
        } else if let err = exporter.errorMessage, !err.isEmpty {
            exportState = .failed(message: err)
        } else if let url = exporter.lastExportURL {
            exportState = .completed(path: url.path)
        } else {
            exportState = .idle
        }

        let attached = editorStore != nil
        let mediaExplicit = Self.projectEditorMedia(
            mediaSession: mediaSession,
            playback: playback,
            attached: attached
        )

        var actions = ["app.state", "app.help", "methods"]
        if attached {
            actions += Self.editorActions(mediaReady: playback?.preparedMedia != nil)
        }
        return SRECAppStateSnapshot(
            workspace: workspace,
            cameraInput: cameraInput,
            beautyPreview: beautyPreview,
            editorMedia: mediaExplicit,
            exportState: exportState,
            editorAttached: attached,
            isPlaying: playback?.isPlaying ?? false,
            recoverableProjectCount: model.recoverableProjects.count,
            recentProjectCount: model.recentProjects.count,
            validActions: actions
        )
    }

    @MainActor
    private static func projectEditorMedia(
        mediaSession: EditorMediaSession?,
        playback: EditorPlaybackController?,
        attached: Bool
    ) -> EditorMediaExplicitState {
        if let mediaSession {
            return mediaSession.explicitState
        }
        guard attached else { return .empty }
        if let prepared = playback?.preparedMedia {
            return .ready(generation: prepared.generation)
        }
        return .loadingInitial(generation: 0)
    }

    private static func editorActions(mediaReady: Bool) -> [String] {
        var list = [
            "project.summary", "media.list", "media.import",
            "subtitles.get", "subtitles.set", "subtitles.updateText", "subtitles.style",
            "timeline.get", "timeline.inspect", "timeline.update", "timeline.remove",
            "timeline.insertBlack", "timeline.addAudio", "timeline.addVideo", "timeline.addSticker",
            "zoom.add", "motion3d.add", "highlight.add", "settings.get", "settings.set",
            "html.create", "html.update", "html.preview", "sound.create", "sound.download",
            "pointer.events",
        ]
        if mediaReady {
            list += [
                "timeline.cut", "canvas.snapshot", "audio.export",
                "audio.transcribe", "audio.analyzeEdits",
                "subtitles.fromWords", "subtitles.alignToSpeech",
            ]
        }
        return list
    }

    func toAXDictionary() -> [String: Any] {
        let visual = workspace.visualSpec
        return [
            "phase": workspace.phaseCode,
            "editorAttached": editorAttached,
            "isPlaying": isPlaying,
            "cameraInput": cameraInput.code,
            "beautyPreview": beautyPreview.code,
            "editorMedia": editorMedia.code,
            "exportState": exportState.code,
            "recoverableProjectCount": recoverableProjectCount,
            "recentProjectCount": recentProjectCount,
            "visualFeedback": [
                "badgeTitle": visual.badgeTitle,
                "subtitle": visual.subtitle ?? "",
                "tone": visual.tone.rawValue,
                "motionToken": visual.motion.rawValue,
                "blocksDestructiveNavigation": visual.blocksDestructiveNavigation,
            ] as [String: Any],
            "validActions": validActions,
        ]
    }
}
