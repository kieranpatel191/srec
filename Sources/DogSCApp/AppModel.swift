import AppKit
import AVFoundation
import Combine
import Foundation
import OSLog
import RecorderCore
import UniformTypeIdentifiers

let preparationLogger = Logger(
    subsystem: "local.srec.app",
    category: "recording-preparation"
)

enum AppPhase: Equatable {
    case setup
    case preparing
    case recording
    case finishing
    case recordingComplete
    case editor

    /// Device preferences may create live camera/microphone sessions. Only the
    /// setup surface is allowed to restore them automatically; reconnect
    /// notifications received while editing must remain catalog-only state.
    var allowsAutomaticLiveInputRestoration: Bool {
        self == .setup
    }
}

enum AppModelPurpose {
    case recording
    case editing
}

enum RecorderTransitionStage: Equatable, Sendable {
    case idle
    case checkingPermissions
    case creatingProject
    case startingCamera
    case startingMicrophone
    case startingPrimaryCapture
    case aligningTimeline
    case finalizingTracks
    case validatingRecording
    case savingProject
    case discardingRecording
    case openingEditor

    var title: String {
        switch self {
        case .idle: appLocalized("正在处理…")
        case .checkingPermissions: appLocalized("正在检查设备与权限…")
        case .creatingProject: appLocalized("正在创建录制项目…")
        case .startingCamera: appLocalized("正在启动摄像头…")
        case .startingMicrophone: appLocalized("正在启动麦克风…")
        case .startingPrimaryCapture: appLocalized("正在等待首个屏幕帧…")
        case .aligningTimeline: appLocalized("正在对齐各轨时间轴…")
        case .finalizingTracks: appLocalized("正在结束所有录制轨道…")
        case .validatingRecording: appLocalized("正在校验录制素材…")
        case .savingProject: appLocalized("正在保存项目…")
        case .discardingRecording: appLocalized("正在安全丢弃录制…")
        case .openingEditor: appLocalized("正在打开编辑器…")
        }
    }
}

enum CaptureDevicePreferenceKey {
    static let cameraEnabled = "capture.camera.enabled"
    static let cameraID = "capture.camera.device-id"
    static let cameraName = "capture.camera.device-name"
    static let systemAudioEnabled = "capture.system-audio.enabled"
    static let systemAudioScope = "capture.system-audio.scope"
    static let microphoneEnabled = "capture.microphone.enabled"
    static let microphoneID = "capture.microphone.device-id"
    static let microphoneName = "capture.microphone.device-name"
}

/// Fast microphone-meter updates live outside AppModel.objectWillChange.
/// Otherwise every 55 ms level sample invalidates the complete setup toolbar,
/// including camera menus and device-format discovery.
@MainActor
final class LiveMicrophoneLevelState: ObservableObject {
    @Published private(set) var value: Double = 0

    func update(_ value: Double) {
        let normalized = min(max(value, 0), 1)
        guard abs(normalized - self.value) >= 0.002 || normalized == 0 else { return }
        self.value = normalized
    }
}

/// Upgrades only the untouched legacy motion preset. User-authored spring
/// values remain authoritative. The new values form separate near-critically
/// damped cursor and screen systems, so the cursor can lead while the camera
/// settles without oscillation or locking onto each input sample.
enum LegacyMotionDefaultsUpgrade {
    static func upgraded(_ motion: MotionStyle) -> MotionStyle {
        var result = motion
        let tolerance = 0.000_001
        if abs(motion.screenSpringMass - 1) < tolerance,
           abs(motion.screenSpringStiffness - 180) < tolerance,
           abs(motion.screenSpringDamping - 24) < tolerance {
            result.screenSpringMass = 2.4
            result.screenSpringStiffness = 210
            result.screenSpringDamping = 42
        }
        if abs(motion.cursorSpringMass - 1) < tolerance,
           abs(motion.cursorSpringStiffness - 260) < tolerance,
           abs(motion.cursorSpringDamping - 30) < tolerance {
            result.cursorSpringMass = 2.8
            result.cursorSpringStiffness = 450
            result.cursorSpringDamping = 66
        }
        if motion.defaultZoomEasing == .cubic,
           abs(motion.defaultZoomTransitionDuration - 0.55) < tolerance {
            result.defaultZoomEasing = .spring
            result.defaultZoomTransitionDuration = 0.7
        } else if motion.defaultZoomEasing == .spring,
                  abs(motion.defaultZoomTransitionDuration - 0.6) < tolerance {
            // Upgrade the immediately preceding untouched default without
            // changing any user-authored duration.
            result.defaultZoomTransitionDuration = 0.7
        }
        return result
    }
}

@MainActor
final class AppModel: ObservableObject {
    let purpose: AppModelPurpose
    @Published var phase: AppPhase = .setup {
        didSet {
            if phase == .setup || phase == .editor { capturePackageLease = nil }
            if purpose == .recording { cameraPreviewController.setLensHUDAllowed(phase == .setup) }
        }
    }
    private var capturePackageLease: RecordingPackageLease?
    @Published var recorderTransitionStage = RecorderTransitionStage.idle
    let workspace: ProjectWorkspace
    let captureSetup: CaptureSetupController
    var projectDocument: ProjectDocument { workspace.document }
    var project: RecorderProject {
        get { projectDocument.project }
        set { projectDocument.replace(with: newValue) }
    }
    @Published var recordingURL: URL?
    @Published var cameraRecordingURL: URL?
    @Published var microphoneRecordingURL: URL?
    @Published var pointerEvents: [PointerEventRecord] = []
    @Published var recentProjects: [URL] = []
    @Published var recoverableProjects: [URL] = []
    @Published var availableCameras: [CaptureDeviceInfo] = []
    @Published var availableMicrophones: [CaptureDeviceInfo] = []
    @Published var availableCameraResolutions: [CameraCaptureResolution] = []
    @Published var cameraRuntimeFormat: CameraRuntimeFormat?
    @Published private(set) var cameraBeautyDiagnostics = CameraBeautyDiagnosticsSnapshot()
    @Published var errorMessage: String?
    /// Completion decisions own the current project until their persistence
    /// barrier finishes. Keep the completion card present and disable repeat
    /// actions instead of briefly opening an editor or another recording.
    @Published var isResolvingCompletedRecording = false
    @Published var completionExportError: String?
    /// Where the last completed take was saved (the completion card's
    /// "Saved" strip opens it from there).
    var lastSavedRecordingURL: URL?
    /// Non-fatal mid-recording interruptions (e.g. microphone unplugged).
    /// Merged into the stop-reporting message once recording finalizes.
    @Published private(set) var microphoneInterruptionWarning: String?

    func noteMicrophoneInterruption(runID: RecordingRunID, detail: String) {
        guard recordingRuns.isCurrent(runID), microphoneInterruptionWarning == nil else { return }
        let elapsed = max(0, Int(elapsedRecordingTime(at: Date())))
        microphoneInterruptionWarning = String(format: appLocalized("%02ld:%02ld · 麦克风中断：%@"), elapsed / 60, elapsed % 60, detail)
    }

    func clearMicrophoneInterruption() { microphoneInterruptionWarning = nil }

    /// A stream terminal error that arrived while preparation was still in
    /// flight. Checked right before `.recording` so a dead stream surfaces as
    /// a preparation rollback instead of a silent "recording" phase.
    var preparingInterruptedError: (any Error)?
    @Published var startedAt: Date?
    @Published var isRecordingPaused = false
    @Published var isPauseTransitioning = false
    @Published var recordingMarkerShortcutAvailable = false
    let microphoneInputLevel = LiveMicrophoneLevelState()
    let configurationCameraFrameSink = ImmediateCameraPreviewFrameSink()
    let beautyStudioFrameSink = ImmediateCameraPreviewFrameSink()
    @Published var recordingDestinationName = ProjectStore.savedProjectsFolder.lastPathComponent
    @Published var recordingTitleDraft = ""
    @Published var recordingCameraMirrored = UserDefaults.standard.object(forKey: "recording.camera-mirrored") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(recordingCameraMirrored, forKey: "recording.camera-mirrored")
            cameraPreviewController.setMirrored(recordingCameraMirrored)
        }
    }
    @Published private(set) var activeBeautyModeSlot: CameraBeautyProfileStore.ModeSlot = CameraBeautyProfileStore.activeSlot()
    @Published private(set) var isComparingOriginalBeauty = false
    private var isApplyingBeautySlotSwitch = false

    @Published var recordingCameraBeauty: CameraBeautySettings = {
        let slot = CameraBeautyProfileStore.activeSlot()
        if let legacyData = UserDefaults.standard.data(forKey: "recording.camera-beauty"),
           let decoded = try? JSONDecoder().decode(CameraBeautySettings.self, from: legacyData) {
            if decoded.captureMode == .beauty {
                return decoded
            }
            return CameraBeautyProfileStore.savedSettings(for: slot).withCaptureMode(.original)
        }
        return CameraBeautyProfileStore.savedSettings(for: slot).withCaptureMode(.original)
    }() {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(recordingCameraBeauty), forKey: "recording.camera-beauty")
            if recordingCameraBeauty.captureMode == .beauty && !isApplyingBeautySlotSwitch {
                CameraBeautyProfileStore.save(recordingCameraBeauty, for: activeBeautyModeSlot)
            }
            cameraBeautyPreviewProcessor.setSettings(recordingCameraBeauty)
            cameraPreviewController.setBeautyActive(recordingCameraBeauty.isEnabled)
            if phase == .setup || phase == .preparing {
                captureSetup.setCameraBeautyMode(recordingCameraBeauty.captureMode)
            }
            if phase == .preparing { project.camera.beauty = recordingCameraBeauty }
        }
    }

    var recordingCameraBeautyPreset: CameraBeautyPreset {
        switch activeBeautyModeSlot {
        case .natural: .natural
        case .cameraReady: .cameraReady
        }
    }

    var isActiveBeautyModeCustomized: Bool {
        CameraBeautyProfileStore.isCustomized(activeBeautyModeSlot)
    }

    func setComparingOriginalBeauty(_ comparing: Bool) {
        guard isComparingOriginalBeauty != comparing else { return }
        isComparingOriginalBeauty = comparing
        cameraBeautyPreviewProcessor.setComparingOriginal(comparing)
    }

    func setRecordingCameraBeautyEnabled(_ enabled: Bool) {
        if enabled {
            let slotSettings = CameraBeautyProfileStore.savedSettings(for: activeBeautyModeSlot)
            if !recordingCameraBeauty.hasActiveParameters {
                isApplyingBeautySlotSwitch = true
                recordingCameraBeauty = slotSettings.withCaptureMode(.beauty)
                isApplyingBeautySlotSwitch = false
            } else {
                recordingCameraBeauty = recordingCameraBeauty.withCaptureMode(.beauty)
            }
        } else {
            setComparingOriginalBeauty(false)
            recordingCameraBeauty = recordingCameraBeauty.withCaptureMode(.original)
        }
    }

    func selectRecordingBeautyModeSlot(_ slot: CameraBeautyProfileStore.ModeSlot) {
        isApplyingBeautySlotSwitch = true
        activeBeautyModeSlot = slot
        CameraBeautyProfileStore.setActiveSlot(slot)
        recordingCameraBeauty = CameraBeautyProfileStore.savedSettings(for: slot).withCaptureMode(.beauty)
        isApplyingBeautySlotSwitch = false
    }

    func resetActiveBeautyModeSlotToDefault() {
        isApplyingBeautySlotSwitch = true
        let reset = CameraBeautyProfileStore.resetSlotToDefault(activeBeautyModeSlot)
        recordingCameraBeauty = reset.withCaptureMode(.beauty)
        isApplyingBeautySlotSwitch = false
    }

    func applyRecordingCameraBeautyPreset(_ preset: CameraBeautyPreset) {
        switch preset {
        case .natural:
            selectRecordingBeautyModeSlot(.natural)
        case .cameraReady:
            selectRecordingBeautyModeSlot(.cameraReady)
        case .custom:
            setRecordingCameraBeautyEnabled(true)
        }
    }

    func openBeautyStudio() {
        if !configuration.recordsCamera, let firstCamera = availableCameras.first {
            selectCamera(firstCamera)
        }
        if recordingCameraBeauty.captureMode == .original {
            setRecordingCameraBeautyEnabled(true)
        }
        CameraBeautyStudioWindowController.shared.show(model: self)
    }
    @Published var editorSessionID = UUID()
    @Published var editorContextRevision: UInt64 = 0
    @Published var isMediaExchangeRunning = false
    @Published var pendingPermissionSource: CaptureSource?
    @Published var hasVerifiedScreenRecordingPermission = false
    @Published var cameraPreparationNeedsRetry = false
    @Published var hasAccessibilityPermission = AXIsProcessTrusted()
    @Published var isCheckingRequiredPermissions = false
    @Published var hasCompletedRequiredPermissionOnboarding = UserDefaults.standard.bool(
        forKey: "permissions.required-onboarding-completed"
    )

    /// A freshly recorded project may be discarded from its first editor
    /// session only while the user has not authored any edit. The project is
    /// already archived on disk; this flag controls close UX, not durability.
    var offersDiscardForUntouchedRecording = false
    var currentRecordingHasEditorChanges = false

    var isCurrentProjectSaved: Bool { workspace.isSaved }
    var persistenceStatus: ProjectPersistenceStatus { workspace.status }
    var configuration: CaptureConfiguration { captureSetup.configuration }
    var availableDisplays: [CaptureDisplay] { captureSetup.availableDisplays }
    var availableWindows: [CaptureWindowInfo] { captureSetup.availableWindows }
    var availableScreenDevices: [CaptureDeviceInfo] { captureSetup.availableScreenDevices }
    var captureReadiness: CaptureReadiness { captureSetup.readiness }

    var hasScreenRecordingPermissionForOnboarding: Bool {
        hasVerifiedScreenRecordingPermission
            || (hasCompletedRequiredPermissionOnboarding
                && captureReadiness.hasScreenRecordingPermission)
    }

    var hasRequiredRecordingPermissions: Bool {
        hasScreenRecordingPermissionForOnboarding
    }

    var showsRequiredPermissionGate: Bool {
        phase == .setup && pendingPermissionSource != nil
    }

    lazy var recorder = ScreenRecorder()
    let exporter = VideoExporter()
    lazy var cameraRecorder = CameraRecorder()
    lazy var deviceRecorder = CameraRecorder(role: .iosDevice)
    lazy var microphoneRecorder = MicrophoneRecorder()
    lazy var cameraPreviewController: CameraPreviewWindowController = {
        let controller = CameraPreviewWindowController()
        controller.setBeautyActive(recordingCameraBeauty.isEnabled)
        controller.onDoubleClick = { [weak self] in
            self?.dismissCameraPreviewByDoubleClick()
        }
        controller.onToggleMirror = { [weak self] in
            self?.recordingCameraMirrored.toggle()
        }
        controller.onToggleBeauty = { [weak self] in
            guard let self else { return }
            self.setRecordingCameraBeautyEnabled(!self.recordingCameraBeauty.isEnabled)
        }
        return controller
    }()
    lazy var cameraBeautyPreviewProcessor: CameraBeautyPreviewProcessor = {
        let processor = CameraBeautyPreviewProcessor(
            sinks: [cameraPreviewController.frameSink, configurationCameraFrameSink, beautyStudioFrameSink],
            settings: recordingCameraBeauty,
            provider: CameraBeautyFaceProviderFactory.make()
        )
        processor.setDiagnosticsHandler { [weak self] snapshot in
            Task { @MainActor [weak self] in
                self?.cameraBeautyDiagnostics = snapshot
            }
        }
        return processor
    }()
    lazy var pointerRecorder = PointerEventRecorder()
    lazy var trackFinalizer = RecordingTrackFinalizer(operations: .live(
        screenRecorder: recorder,
        iosDeviceRecorder: deviceRecorder,
        cameraRecorder: cameraRecorder,
        microphoneRecorder: microphoneRecorder,
        pointerRecorder: pointerRecorder
    ))
    var workspaceSubscriptions = Set<AnyCancellable>()
    var projectOpenTask: Task<Void, Never>?
    var projectCatalogRefreshTask: Task<Void, Never>?
    var projectCatalogRefreshGeneration: UInt64 = 0
    var currentSession: RecordingSession? { workspace.session }
    var recoveryHeartbeatTask: Task<Void, Never>?
    let recordingRecoveryJournal = RecordingRecoveryJournal()
    var recordingPerformanceMonitor: RecordingPerformanceMonitor?
    var recordingStorageWarningRunID: RecordingRunID?
    var recordingStorageStopRunID: RecordingRunID?
    var surfaceVisibilityTask: Task<Void, Never>?
    var captureCatalogTask: Task<Void, Never>?
    var cameraResolutionTask: Task<Void, Never>?
    var cameraResolutionDeviceID: String?
    var cameraPreviewTask: Task<Void, Never>?
    var pendingRecordingRestartTask: Task<Void, Never>?
    var pendingRecordingRestartGeneration: UInt64 = 0
    var microphoneMeterTask: Task<Void, Never>?
    var recordingRuns = RecordingRunState()
    var preparationTask: Task<Void, Never>?
    var finishingTask: Task<Void, Never>?
    lazy var captureDeviceLifecycle = CaptureDeviceLifecycle { [weak self] in
        self?.refreshCaptureDevicesInBackground()
    }
    var stopRequestedDuringPauseTransition = false
    var pauseStartedAt: Date?
    var accumulatedPausedDuration: TimeInterval = 0
    convenience init() {
        self.init(
            workspace: ProjectWorkspace(),
            captureSetup: CaptureSetupController(configuration: AppPreferences.newRecordingConfiguration)
        )
        project = EditorStylePresetStore.applyingLastUsedStyle(to: project)
        if EditorStylePresetStore.defaultPresetID == nil,
           let currentDesktop = SystemWallpaperLibrary.currentBackgroundSource() {
            project.canvas.backgroundSource = currentDesktop
        }
        applySavedSystemAudioPreference()
    }

    init(
        workspace: ProjectWorkspace,
        captureSetup: CaptureSetupController? = nil,
        purpose: AppModelPurpose = .recording
    ) {
        self.purpose = purpose
        self.workspace = workspace
        self.captureSetup = captureSetup ?? CaptureSetupController()
        workspace.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &workspaceSubscriptions)
        projectDocument.$project
            .dropFirst()
            .sink { [weak self] _ in
                guard let self,
                      self.phase == .editor,
                      self.offersDiscardForUntouchedRecording else { return }
                self.currentRecordingHasEditorChanges = true
            }
            .store(in: &workspaceSubscriptions)
        self.captureSetup.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &workspaceSubscriptions)
        workspace.onFailure = { [weak self] message in
            self?.errorMessage = message
        }
        // A saved-project editor owns persistence and file playback only. It
        // must never install a second set of live-input/device callbacks.
        guard purpose == .recording else { return }
        recorder.onUnexpectedStop = { [weak self] runID, error in
            self?.handleUnexpectedCaptureStop(runID: runID, error: error)
        }
        recorder.onNativeStreamWillPause = { [weak self] runID in
            guard let self, let run = recordingRuns.active, run.id == runID else { return }
            pauseAuxiliaryTracks(for: run)
            beginPauseAccounting()
        }
        recorder.onNativeStreamDidResume = { [weak self] runID, timing in
            guard let self, let run = recordingRuns.active, run.id == runID else { return }
            resumeAuxiliaryTracks(for: run, at: timing)
            resumePauseAccounting()
        }
        deviceRecorder.onUnexpectedStop = { [weak self] error in
            guard let self, let runID = self.recordingRuns.active?.id else { return }
            self.handleUnexpectedCaptureStop(runID: runID, error: error)
        }
        cameraRecorder.onUnexpectedStop = { [weak self] error in
            guard let self, let runID = self.recordingRuns.active?.id else { return }
            self.handleUnexpectedCaptureStop(runID: runID, error: error)
        }
        microphoneRecorder.onUnexpectedStop = { [weak self] error in
            // 麦克风中途断连只丢失一条音轨：提示但不终止整段录制。
            guard let self,
                  self.recordingRuns.active?.startedTracks.contains(.microphone) == true
            else { return }
            if let id = self.recordingRuns.active?.id {
                self.noteMicrophoneInterruption(runID: id, detail: appErrorDescription(error))
            }
        }
        // REC-PRE-001: present the newest capture sample immediately. The sink
        // is thread-safe and intentionally receives samples on the capture
        // queue, avoiding a per-frame MainActor task that could itself backlog.
        let cameraPreviewProcessor = cameraBeautyPreviewProcessor
        cameraRecorder.onPreviewSampleBuffer = { sampleBuffer in
            cameraPreviewProcessor.enqueue(sampleBuffer)
        }
        self.captureSetup.onError = { [weak self] message in self?.errorMessage = message }
        self.captureSetup.onStartRequested = { [weak self] in self?.startRecording() }
        self.captureSetup.onWindowSoundCheck = { [weak self] in self?.applySavedSystemAudioPreference() }
        self.captureSetup.onSelectionPresentationStarted = { source in
            WindowCoordinator.beginCaptureSourceSelection(source: source)
        }
        self.captureSetup.onSelectionPresentationEnded = {
            WindowCoordinator.endCaptureSourceSelection(restoringRecorder: false)
        }
        self.captureSetup.onFocusRestorationRequested = { [weak self] in
            guard let self, phase == .setup else { return }
            WindowCoordinator.restoreCaptureSourceSelectionFocus()
        }
        self.captureSetup.recorderDisplayID = {
            WindowCoordinator.recorderDisplayID()
        }
        captureDeviceLifecycle.start()
        refreshRecentProjects()
    }
    var selectedCaptureSource: CaptureSource? {
        captureSetup.selectedSource
    }

    var cameraReadiness: RecorderCameraReadiness {
        RecorderCameraReadiness(
            recordsCamera: configuration.recordsCamera,
            runtimeFormat: cameraRuntimeFormat
        )
    }

    var recorderStartAvailability: RecorderStartAvailability {
        RecorderStartAvailability(
            hasCaptureTarget: captureSetup.canStartRecording,
            cameraReadiness: cameraReadiness
        )
    }

    let soundCheckSession = WindowSoundCheckSession()
    @Published private(set) var isStartingAfterSoundCheck = false

    func startAfterWindowSoundCheck(windowID: UInt32) {
        guard phase == .setup, !isStartingAfterSoundCheck,
              captureSetup.windowForSoundCheck?.id == windowID, let token = captureSetup.selectionToken else { return }
        isStartingAfterSoundCheck = true
        Task { @MainActor in
            await soundCheckSession.stopAndWait(waitForTeardown: configuration.recordsSystemAudio)
            defer { isStartingAfterSoundCheck = false }
            guard phase == .setup, captureSetup.selectionToken == token else { return }
            captureSetup.startConfirmedWindow(windowID: windowID)
        }
    }

    func cancelRecordingPreparation() {
        guard phase == .preparing else { return }
        preparationTask?.cancel()
    }

    func startRecording() {
        guard purpose == .recording, phase == .setup else { return }
        cancelPendingRecordingRestart()
        defer {
            if phase == .setup { captureSetup.recordingStartDidNotProceed() }
        }
        switch recorderStartAvailability {
        case .needsCaptureTarget:
            errorMessage = "请先选择显示器、窗口、区域或设备。"
            return
        case .preparingCamera:
            errorMessage = "摄像头正在建立实时画面并确认分辨率与帧率，请稍候再开始录制。"
            return
        case .ready:
            break
        }
        guard let selectedTarget = captureSetup.target else {
            errorMessage = "请先选择显示器、窗口、区域或设备。"
            return
        }
        if selectedTarget.source == .device { refreshCaptureDevices() }
        if let error = MicrophoneRecorderError.setupError(
            requested: AppPreferences.isDefaultMicrophoneRecordingEnabled,
            hasInput: configuration.recordsMicrophone && configuration.microphoneDeviceID != nil,
            permission: AVCaptureDevice.authorizationStatus(for: .audio)
        ) {
            errorMessage = error.localizedDescription
            return
        }
        refreshCaptureReadiness()
        let plan: RecordingPlan
        do {
            let candidate = try captureSetup.makeRecordingPlan(
                pointerCaptureFrame: try pointerCaptureFrame(
                    for: configuration,
                    availableWindows: availableWindows
                )
            )
            try candidate.validateAvailability(
                displayIDs: Set(availableDisplays.map(\.id)),
                windowIDs: currentCaptureWindowIDs(),
                deviceIDs: Set(availableScreenDevices.map(\.id))
            )
            plan = candidate
        } catch {
            errorMessage = appErrorDescription(error)
            return
        }
        if plan.configuration.source == .device, let message = captureReadiness.insufficientDiskMessage {
            errorMessage = message
            return
        }
        guard !plan.configuration.source.requiresScreenCapturePermission || hasRequiredRecordingPermissions else {
            pendingPermissionSource = plan.configuration.source
            // The permission gate owns authorization. Recording preparation
            // must never prompt after an area/window overlay is already live.
            captureSetup.stopPresentation()
            errorMessage = nil
            refreshRequiredRecordingPermissions()
            return
        }
        resumeLiveInputIndicatorsForRecording(plan: plan)
        var recordingMicrophoneOperation: CaptureDeviceOperationToken?
        if plan.configuration.recordsMicrophone {
            // Atomically hand the shared microphone sample stream from the
            // setup meter to the recording writer. Cancelling only the UI task
            // leaves its AVCaptureSession alive; stopping it here would also
            // stop the exact session that the writer is about to reuse.
            recordingMicrophoneOperation = captureDeviceLifecycle.begin(.microphone)
            microphoneMeterTask?.cancel()
            microphoneMeterTask = nil
            microphoneInputLevel.update(0)
        }
        captureSetup.beginRecordingPresentation(for: plan)
        recorderTransitionStage = .checkingPermissions
        phase = .preparing
        errorMessage = nil
        isRecordingPaused = false
        pauseStartedAt = nil
        accumulatedPausedDuration = 0
        clearMicrophoneInterruption()
        let run = recordingRuns.begin(plan)
        // Capture the run before starting any track. Recorder callbacks copy
        // these handlers before dispatching to MainActor, so a queued failure
        // from an old run keeps its original identity after a restart.
        deviceRecorder.onUnexpectedStop = { [weak self, runID = run.id] error in
            self?.handleUnexpectedCaptureStop(runID: runID, error: error)
        }
        cameraRecorder.onUnexpectedStop = { [weak self, runID = run.id] error in
            self?.handleUnexpectedCaptureStop(runID: runID, error: error)
        }
        microphoneRecorder.onUnexpectedStop = { [weak self, runID = run.id] error in
            // 麦克风中途断连只丢失一条音轨：提示但不终止整段录制。
            guard let self,
                  self.recordingRuns.isCurrent(runID),
                  self.recordingRuns.active?.startedTracks.contains(.microphone) == true
            else { return }
            self.noteMicrophoneInterruption(runID: runID, detail: appErrorDescription(error))
        }
        if let operation = recordingMicrophoneOperation,
           let microphoneID = plan.configuration.microphoneDeviceID {
            startRecordingMicrophoneLevelObservation(
                runID: run.id,
                deviceUniqueID: microphoneID,
                operation: operation
            )
        }

        preparationTask?.cancel()
        preparationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try Task.checkCancellation()
                preparationLogger.notice("prepare: begin")
                if plan.configuration.source == .device {
                    let permitted = await deviceRecorder.requestPermission()
                    guard recordingRuns.isCurrent(run.id) else { return }
                    guard permitted else {
                        throw CameraRecorderError.permissionDenied("iPhone/iPad 屏幕")
                    }
                } else if !hasRequiredRecordingPermissions {
                    throw ScreenRecorderError.permissionDenied
                }
                preparationLogger.notice("prepare: screen permission ok")
                if plan.configuration.recordsCamera {
                    let permitted = await cameraRecorder.requestPermission()
                    guard recordingRuns.isCurrent(run.id) else { return }
                    guard permitted else {
                        throw CameraRecorderError.permissionDenied("摄像头")
                    }
                    preparationLogger.notice("prepare: camera permission ok")
                }
                if plan.configuration.recordsMicrophone {
                    let permitted = await microphoneRecorder.requestPermission()
                    guard recordingRuns.isCurrent(run.id) else { return }
                    guard permitted else { throw MicrophoneRecorderError.permissionDenied }
                    preparationLogger.notice("prepare: microphone permission ok")
                }
                // REC-001 / REC-004: 正常录制不能先暗中启动一条完整的三秒
                // SCK + VideoToolbox 试录。那会连续创建两套高负载采集链路，
                // 让 WindowServer 和编码器刚释放资源就立刻再次抢占，用户按下
                // 录制后也会白等三秒。真实试录保留为显式诊断入口；正常入口
                // 只做上面的权限/设备预检，运行期错误由录制状态机即时上报。
                try Task.checkCancellation()
                recorderTransitionStage = .creatingProject
                let recordingCreatedAt = Date()
                project.createdAt = recordingCreatedAt
                project.recordingMarkers = []
                project.capture = plan.configuration
                project.exportSettings.resolution = AppPreferences.newProjectExportResolution
                project.exportSettings.frameRate = plan.configuration.captureFrameRate
                project.title = RecordingProjectNaming.title(
                    for: plan.configuration,
                    createdAt: recordingCreatedAt
                )
                let customTitle = recordingTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !customTitle.isEmpty { project.title = String(customTitle.prefix(120)) }
                project.camera.isMirrored = recordingCameraMirrored
                // Snapshot the explicit capture choice into the project. The
                // sliders remain reusable, while this take records whether
                // the camera was intended to be original or beautified.
                CameraBeautyStudioWindowController.shared.close()
                let captureBeauty = recordingCameraBeauty
                    .withCaptureMode(plan.configuration.cameraBeautyMode)
                    .withBakedDuringCapture(false)
                project.camera.beauty = captureBeauty.isEnabled
                    ? captureBeauty.withBakedDuringCapture(true)
                    : captureBeauty
                let session = try ProjectStore.createSession(
                    preferredTitle: project.title,
                    createdAt: recordingCreatedAt
                )
                workspace.activate(session: session, isSaved: false)
                capturePackageLease = try RecordingPackageLease(at: session.packageURL)
                recordingPerformanceMonitor = RecordingPerformanceMonitor(
                    volumeURL: session.packageURL
                )
                if plan.configuration.source == .device {
                    project.canvas.crop = .full
                    project.canvas.applyScreenFrameStyle(.devicePhone)
                }
                project.media = plan.initialMediaManifest
                _ = try await workspace.flush(project)
                preparationLogger.notice("prepare: session created and flushed")
                guard recordingRuns.isCurrent(run.id) else { return }
                try await recordingRecoveryJournal.persist(
                    RecordingRecoverySnapshot(
                        state: "recording",
                        session: session,
                        frameRate: plan.configuration.captureFrameRate,
                        performanceMonitor: recordingPerformanceMonitor,
                        appendsPerformanceSample: true,
                        screenRelativePath: plan.primaryRecordingRelativePath
                    )
                )
                preparationLogger.notice("prepare: recovery manifest written")
                // CUR-001/PTR-001: begin the independent host-clock pointer
                // track before starting camera/microphone/screen writers. The
                // primary ScreenCaptureKit stream may need several hundred
                // milliseconds to publish its first frame; starting the event
                // tap afterwards created a real hole at the beginning of the
                // saved pointer track. PointerTimelineAlignment trims this
                // pre-roll against the exact first video PTS and converts its
                // last position into a non-clicking t=0 seed.
                let pointerStartedAt: PointerRecordingStart?
                if plan.configuration.source != .device && hasAccessibilityPermission {
                    pointerStartedAt = await pointerRecorder.start(
                        frameSource: captureSetup.pointerFrameSource(for: plan)
                    )
                    if pointerStartedAt != nil {
                        recordingRuns.markStarted(.pointer, for: run.id)
                    }
                    KeystrokeSidecarRecorder.shared.start()
                } else {
                    pointerStartedAt = nil
                    if plan.configuration.source != .device {
                        KeystrokeSidecarRecorder.shared.start()
                    }
                }
                guard recordingRuns.isCurrent(run.id) else { return }
                do {
                    try Task.checkCancellation()
                    if plan.configuration.recordsCamera {
                        recorderTransitionStage = .startingCamera
                        try await cameraRecorder.start(
                            to: session.cameraRecordingURL,
                            deviceUniqueID: plan.configuration.cameraDeviceID,
                            captureResolution: plan.configuration.cameraCaptureResolution,
                            beautySettings: project.camera.beauty.withBakedDuringCapture(false),
                            beautyProvider: CameraBeautyFaceProviderFactory.make()
                        )
                        guard recordingRuns.isCurrent(run.id) else { return }
                        recordingRuns.markStarted(.camera, for: run.id)
                        cameraRecordingURL = session.cameraRecordingURL
                        preparationLogger.notice("prepare: camera track started")
                    }
                    try Task.checkCancellation()
                    if plan.configuration.recordsMicrophone {
                        recorderTransitionStage = .startingMicrophone
                        // A track is owned as soon as start is requested, not
                        // only after the first sample. Failed preparation must
                        // therefore stop/cancel a half-started writer too.
                        recordingRuns.markStarted(.microphone, for: run.id)
                        try await microphoneRecorder.start(
                            to: session.microphoneRecordingURL,
                            deviceUniqueID: plan.configuration.microphoneDeviceID
                        )
                        guard recordingRuns.isCurrent(run.id) else { return }
                        microphoneRecordingURL = session.microphoneRecordingURL
                        preparationLogger.notice("prepare: microphone track started")
                    }
                    try Task.checkCancellation()
                    recorderTransitionStage = .startingPrimaryCapture
                    if plan.configuration.source == .device {
                        try await deviceRecorder.start(
                            to: session.deviceRecordingURL,
                            deviceUniqueID: plan.configuration.deviceID,
                            capturesDeviceAudio: plan.configuration.recordsSystemAudio,
                            captureCodec: plan.configuration.captureCodec
                        )
                        guard recordingRuns.isCurrent(run.id) else { return }
                        recordingRuns.markStarted(.device, for: run.id)
                        project.canvas.applyScreenFrameStyle(.devicePhone)
                    } else {
                        try await recorder.start(
                            runID: run.id, configuration: plan.configuration,
                            showsSystemCursor: pointerStartedAt == nil,
                            outputURL: session.recordingURL(relativePath: plan.primaryRecordingRelativePath)
                        )
                        guard recordingRuns.isCurrent(run.id) else { return }
                        recordingRuns.markStarted(.screen, for: run.id)
                        if let error = recorder.terminalError(for: run.id) { throw error }
                    }
                    try Task.checkCancellation()
                    preparationLogger.notice("prepare: screen track started")
                } catch {
                    guard recordingRuns.isCurrent(run.id) else { return }
                    let startError = error
                    surfaceVisibilityTask?.cancel()
                    surfaceVisibilityTask = nil
                    recoveryHeartbeatTask?.cancel()
                    recoveryHeartbeatTask = nil
                    captureSetup.stopPresentation()
                    let tracks = recordingRuns.active?.startedTracks ?? []
                    let stopResult = try await trackFinalizer.finalize(
                        RecordingTrackFinalizationRequest(
                            runID: run.id,
                            startedTracks: tracks,
                            intent: .rollbackFailedPreparation
                        ),
                        currentRunID: recordingRuns.active?.id
                    )
                    guard recordingRuns.isCurrent(run.id) else { return }
                    guard !stopResult.failures.isEmpty else { throw startError }
                    throw RecordingPreparationRollbackError(
                        startError: startError,
                        stopFailures: stopResult.failures
                    )
                }
                recorderTransitionStage = .aligningTimeline
                let mediaTimelineOrigin = plan.configuration.source == .device
                    ? (deviceRecorder.recordingStartedAt ?? Date())
                    : (recorder.firstFrameStartedAt ?? Date())
                if var media = project.media {
                    if var camera = media.camera {
                        if plan.configuration.source != .device,
                           let videoHostTime = recorder.firstFrameStartedAtHostTime,
                           let sourceTime = cameraRecorder.recordedSourceTime(
                            atHostTime: videoHostTime
                           ) {
                            camera.startOffset = 0
                            camera.sourceStartTime = sourceTime
                        } else {
                            let delta = cameraRecorder.recordingStartedAt?
                                .timeIntervalSince(mediaTimelineOrigin) ?? 0
                            camera.startOffset = max(delta, 0)
                            camera.sourceStartTime = max(-delta, 0)
                        }
                        media.camera = camera
                    }
                    if var microphone = media.microphone {
                        if plan.configuration.source != .device,
                           let videoHostTime = recorder.firstFrameStartedAtHostTime,
                           let sourceTime = microphoneRecorder.recordedSourceTime(
                            atHostTime: videoHostTime
                           ) {
                            microphone.startOffset = 0
                            microphone.sourceStartTime = sourceTime
                        } else {
                            let delta = microphoneRecorder.recordingStartedAt?
                                .timeIntervalSince(mediaTimelineOrigin) ?? 0
                            microphone.startOffset = max(delta, 0)
                            microphone.sourceStartTime = max(-delta, 0)
                        }
                        media.microphone = microphone
                    }
                    if pointerStartedAt == nil { media.pointerEvents = nil }
                    if var pointer = media.pointerEvents {
                        let pointerDelta: TimeInterval
                        if let pointerStartedAt,
                           let videoHostTime = recorder.firstFrameStartedAtHostTime {
                            pointerDelta = pointerStartedAt.hostTime - videoHostTime
                        } else {
                            pointerDelta = pointerStartedAt?.wallTime
                                .timeIntervalSince(mediaTimelineOrigin) ?? 0
                        }
                        pointer.startOffset = max(pointerDelta, 0)
                        pointer.sourceStartTime = max(-pointerDelta, 0)
                        media.pointerEvents = pointer
                    }
                    project.media = media
                }
                if let preparingInterruptedError {
                    // 流已在准备期间死亡：走 catch 的 rollback，而不是进入 .recording。
                    self.preparingInterruptedError = nil
                    throw preparingInterruptedError
                }
                startedAt = mediaTimelineOrigin
                recorderTransitionStage = .idle
                phase = .recording
                preparationTask = nil
                startRecoveryHeartbeat(session: session, runID: run.id, plan: plan)
            } catch {
                guard recordingRuns.isCurrent(run.id) else { return }
                let message = appErrorDescription(error)
                captureSetup.stopPresentation()
                recoveryHeartbeatTask?.cancel()
                recoveryHeartbeatTask = nil
                guard await discardFailedPreparationSessionIfNeeded(
                    runID: run.id,
                    plan: plan
                ) else { return }
                preparationTask = nil
                errorMessage = error is CancellationError ? nil : message
                recorderTransitionStage = .idle
                microphoneMeterTask?.cancel()
                microphoneMeterTask = nil
                microphoneInputLevel.update(0)
                resumeLiveInputIndicatorsForSetup()
                phase = .setup
            }
        }
    }
    func stopRecording() {
        guard phase == .recording, let run = recordingRuns.active else { return }
        guard !isPauseTransitioning else {
            stopRequestedDuringPauseTransition = true
            return
        }
        stopRequestedDuringPauseTransition = false
        // Freeze one common stop epoch before any writer receives its async
        // stop request. Camera/microphone may flush later, but their project
        // references end at this exact host-clock boundary.
        let sharedStopHostTime = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        if var media = project.media {
            if var camera = media.camera,
               let sourceEnd = cameraRecorder.recordedSourceTime(
                atHostTime: sharedStopHostTime
               ) {
                camera.sourceEndTime = sourceEnd
                media.camera = camera
            }
            if var microphone = media.microphone,
               let sourceEnd = microphoneRecorder.recordedSourceTime(
                atHostTime: sharedStopHostTime
               ) {
                microphone.sourceEndTime = sourceEnd
                media.microphone = microphone
            }
            project.media = media
        }
        suspendLiveInputIndicators()
        captureSetup.stopPresentation()
        surfaceVisibilityTask?.cancel()
        surfaceVisibilityTask = nil
        finishPauseAccounting()
        isRecordingPaused = false
        recorderTransitionStage = .finalizingTracks
        phase = .finishing
        recoveryHeartbeatTask?.cancel()
        recoveryHeartbeatTask = nil

        finishingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let stopResult: RecordingTrackFinalizationResult
            do {
                stopResult = try await trackFinalizer.finalize(
                    RecordingTrackFinalizationRequest(
                        runID: run.id,
                        startedTracks: run.startedTracks,
                        intent: .commit
                    ),
                    currentRunID: recordingRuns.active?.id
                )
            } catch {
                guard recordingRuns.isCurrent(run.id) else { return }
                await recoverFromFinalizeFailure(
                    run: run,
                    error: error,
                    resetCapture: false,
                    restart: false
                )
                return
            }
            guard recordingRuns.isCurrent(run.id) else { return }
            var finalizationErrors = stopResult.failures.compactMap(\.errorDescription)
            if run.startedTracks.contains(.device) {
                if let candidate = currentSession?.deviceRecordingURL,
                   isNonemptyFile(candidate) {
                    recordingURL = candidate
                }
            } else if run.startedTracks.contains(.screen) {
                recordingURL = stopResult.outputURL(for: .screen)
                if recordingURL == nil {
                    if let candidate = currentSession?.recordingURL(relativePath: run.plan.primaryRecordingRelativePath),
                       isNonemptyFile(candidate) {
                        recordingURL = candidate
                    }
                }
            }
            let pointerReference = self.project.media?.pointerEvents
            let rawPointerEvents = stopResult.pointerEvents
            let pointerStartOffset = pointerReference?.startOffset ?? 0
            let pointerSourceStartTime = pointerReference?.sourceStartTime ?? 0
            let zoomEasing = project.motion.defaultZoomEasing
            let zoomTransitionDuration = project.motion.defaultZoomTransitionDuration
            let pointerWorker = Task.detached(priority: .userInitiated) {
                try RecordingPointerFinalization.prepare(
                    events: rawPointerEvents,
                    startOffset: pointerStartOffset,
                    sourceStartTime: pointerSourceStartTime,
                    easing: zoomEasing,
                    transitionDuration: zoomTransitionDuration
                )
            }
            let pointerFinalization: RecordingPointerFinalizationResult
            do {
                pointerFinalization = try await withTaskCancellationHandler {
                    try await pointerWorker.value
                } onCancel: {
                    pointerWorker.cancel()
                }
            } catch is CancellationError {
                return
            } catch {
                guard recordingRuns.isCurrent(run.id) else { return }
                await recoverFromFinalizeFailure(
                    run: run,
                    error: error,
                    resetCapture: false,
                    restart: false
                )
                return
            }
            guard recordingRuns.isCurrent(run.id) else { return }
            let pointerEvents = pointerFinalization.events
            self.pointerEvents = pointerEvents
            recorderTransitionStage = .validatingRecording
            project.capture = run.plan.configuration
            if var media = project.media, var pointer = media.pointerEvents {
                // Event timestamps now use the primary video clock. Keeping
                // the old placement metadata would apply the offset twice if
                // pointer references become first-class timeline media later.
                pointer.startOffset = 0
                pointer.sourceStartTime = 0
                media.pointerEvents = pointer
                project.media = media
            }
            let clippedZoom = await zoomAnimationsClippedToRecording(
                pointerFinalization.automaticZoomAnimations,
                recordingURL: recordingURL
            )
            guard recordingRuns.isCurrent(run.id) else { return }
            project.zoomAnimations = clippedZoom
            let recordingIsUsable: Bool
            if let recordingURL {
                recordingIsUsable = await MediaAnalyzer.hasUsableVideo(recordingURL)
                guard recordingRuns.isCurrent(run.id) else { return }
            } else {
                recordingIsUsable = false
            }
            if !recordingIsUsable {
                recordingURL = nil
            }
            if recordingIsUsable, run.plan.configuration.source == .device {
                project.canvas.applyScreenFrameStyle(.devicePhone)
            }
            if var media = project.media {
                if cameraRecordingURL.map(isNonemptyFile) != true {
                    media.camera = nil
                }
                if microphoneRecordingURL.map(isNonemptyFile) != true {
                    media.microphone = nil
                }
                project.media = recordingIsUsable ? media : nil
            }
            if let currentSession {
                let capturedShortcuts = KeystrokeSidecarRecorder.shared.stopAndDrain()
                do {
                    recorderTransitionStage = .savingProject
                    let pointerSaveWorker = Task.detached(priority: .userInitiated) {
                        try RecordingPointerFinalization.persist(
                            pointerEvents,
                            session: currentSession
                        )
                        try? KeystrokeSidecarRecorder.save(capturedShortcuts, in: currentSession.packageURL)
                    }
                    try await withTaskCancellationHandler {
                        try await pointerSaveWorker.value
                    } onCancel: {
                        pointerSaveWorker.cancel()
                    }
                    _ = try await workspace.flush(project)
                    guard recordingRuns.isCurrent(run.id) else { return }
                    if recordingIsUsable {
                        let systemAudioDiagnostics = run.plan.configuration.recordsSystemAudio
                            ? await recorder.systemAudioDiagnostics() : nil
                        let cameraDiagnostics = run.plan.configuration.recordsCamera
                            ? await cameraRecorder.captureDiagnosticsSnapshot() : nil
                        let microphoneDiagnostics = run.plan.configuration.recordsMicrophone
                            ? await microphoneRecorder.captureDiagnosticsSnapshot() : nil
                        try await recordingRecoveryJournal.persist(
                            RecordingRecoverySnapshot(
                                state: "complete",
                                session: currentSession,
                                frameRate: run.plan.configuration.captureFrameRate,
                                measurement: run.plan.configuration.source == .device
                                    ? nil : recorder.lastMeasurement,
                                cameraDiagnostics: cameraDiagnostics,
                                systemAudioDiagnostics: systemAudioDiagnostics,
                                microphoneDiagnostics: microphoneDiagnostics,
                                performanceMonitor: recordingPerformanceMonitor,
                                appendsPerformanceSample: true,
                                screenRelativePath: run.plan.primaryRecordingRelativePath
                            )
                        )
                    }

                    // A completed recording is a durable project before the
                    // editor appears. Keep the private working folder only as
                    // a crash-recovery staging area; normal recordings move to
                    // the configured project folder without another save
                    // panel. The first editor session can still explicitly
                    // delete an untouched take.
                    var completedProjectURL = currentSession.packageURL
                    if recordingIsUsable,
                       ProjectStore.isWorkingProject(currentSession.packageURL) {
                        let planned = try ProjectStore.recordingSaveDestination(
                            for: project,
                            session: currentSession
                        )
                        var usedLocalRecovery = planned.usesLocalRecovery
                        let moved: ProjectMoveReceipt
                        do {
                            guard let result = try await workspace.move(
                                project,
                                to: planned.url,
                                allowsReplacement: false
                            ) else {
                                throw CocoaError(.fileWriteUnknown)
                            }
                            moved = result
                        } catch {
                            // A share may disappear between the preflight and
                            // the package rename. Retry in local recovery only
                            // after the destination is observed offline.
                            guard !planned.usesLocalRecovery,
                                  ProjectStore.destinationAvailability(ProjectStore.savedProjectsFolder).shouldUseLocalRecovery else {
                                throw error
                            }
                            let fallback = try ProjectStore.automaticSaveDestination(
                                for: project,
                                session: currentSession,
                                in: ProjectStore.localRecoveryProjectsFolder
                            )
                            guard let result = try await workspace.move(
                                project,
                                to: fallback,
                                allowsReplacement: false
                            ) else {
                                throw CocoaError(.fileWriteUnknown)
                            }
                            moved = result
                            usedLocalRecovery = true
                        }
                        recordingURL = ProjectStore.resolve(
                            relativePath: project.media?.screen.relativePath,
                            session: moved.session
                        )
                        cameraRecordingURL = ProjectStore.resolve(
                            relativePath: project.media?.camera?.relativePath,
                            session: moved.session
                        )
                        microphoneRecordingURL = ProjectStore.resolve(
                            relativePath: project.media?.microphone?.relativePath,
                            session: moved.session
                        )
                        completedProjectURL = moved.session.packageURL
                        if usedLocalRecovery {
                            finalizationErrors.append(
                                appLocalized("保存位置暂时不可用，项目已保存到本机恢复项目。重新连接后可在项目管理中移动。")
                            )
                        }
                    }
                    if recordingIsUsable {
                        ProjectStore.registerRecentProject(completedProjectURL)
                        refreshRecentProjects()
                    }
                } catch {
                    finalizationErrors.append(detailedErrorDescription(error))
                }
            }
            var missingTracks: [String] = []
            if run.startedTracks.contains(.camera),
               cameraRecordingURL.map(isNonemptyFile) != true {
                missingTracks.append("摄像头")
            }
            if run.startedTracks.contains(.microphone),
               microphoneRecordingURL.map(isNonemptyFile) != true {
                missingTracks.append("麦克风")
            }
            if let microphoneInterruptionWarning {
                finalizationErrors.append(microphoneInterruptionWarning)
                clearMicrophoneInterruption()
            }
            if recordingStorageStopRunID == run.id {
                finalizationErrors.insert(
                    appLocalized("录制因磁盘空间不足安全结束，已保留已写入内容。请释放空间后再试。"),
                    at: 0
                )
            }
            if recordingIsUsable {
                if !missingTracks.isEmpty {
                    finalizationErrors.insert(
                        String(format: appLocalized("屏幕录制已保存，但%@轨道未成功写入。"),
                               missingTracks.map(appLocalized).joined(separator: appLocalized("和"))),
                        at: 0
                    )
                }
                errorMessage = finalizationErrors.isEmpty
                    ? nil : finalizationErrors.joined(separator: appLocalized("；"))
            } else if !finalizationErrors.isEmpty {
                errorMessage = finalizationErrors.joined(separator: appLocalized("；"))
            } else {
                errorMessage = "录制文件没有可播放的视频轨道，已保留临时项目供恢复。"
            }
            guard recordingRuns.end(run.id) != nil else { return }
            finishingTask = nil
            if recordingURL != nil {
                // REC-005: finalization normally stops the recording session;
                // run the idle-preview stop again at the phase boundary so no
                // fallback/stale preview can keep the privacy light active.
                suspendLiveInputIndicators()
                offersDiscardForUntouchedRecording = true
                currentRecordingHasEditorChanges = false
                completionExportError = nil
                exporter.resetResultForNewEditorSession()
                editorSessionID = UUID()
                recorderTransitionStage = .idle
                phase = .recordingComplete
            } else {
                refreshRecentProjects()
                resumeLiveInputIndicatorsForSetup()
                recorderTransitionStage = .idle
                phase = .setup
            }
        }
    }

    func toggleRecordingPause() {
        guard phase == .recording,
              !isPauseTransitioning,
              let run = recordingRuns.active else { return }

        isPauseTransitioning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if recordingRuns.isCurrent(run.id) {
                    isPauseTransitioning = false
                    if stopRequestedDuringPauseTransition {
                        stopRequestedDuringPauseTransition = false
                        stopRecording()
                    }
                }
            }
            guard phase == .recording, recordingRuns.isCurrent(run.id) else { return }
            let renewsNativeStream = !run.startedTracks.contains(.device)
                && recorder.usesNativePauseSessions
            if isRecordingPaused {
                if renewsNativeStream {
                    // A replacement SCK stream has a real startup interval.
                    // Keep auxiliary tracks paused until its first frame, then
                    // use the video media clock rather than callback wall time.
                    guard await recorder.resume(runID: run.id) != nil,
                          recordingRuns.isCurrent(run.id), recorder.isCapturing,
                          !recorder.isPaused else { return }
                } else {
                    resumeAuxiliaryTracks(for: run)
                    if run.startedTracks.contains(.device) {
                        deviceRecorder.resume()
                    } else {
                        await recorder.resume(runID: run.id)
                        guard recordingRuns.isCurrent(run.id), !recorder.isPaused else { return }
                    }
                }
                resumePauseAccounting()
                KeystrokeSidecarRecorder.shared.setPaused(false)
                isRecordingPaused = false
            } else {
                if run.startedTracks.contains(.device) {
                    deviceRecorder.pause()
                } else {
                    await recorder.pause(runID: run.id)
                    guard recordingRuns.isCurrent(run.id), recorder.isPaused else { return }
                }
                if !renewsNativeStream { pauseAuxiliaryTracks(for: run) }
                beginPauseAccounting()
                KeystrokeSidecarRecorder.shared.setPaused(true)
                isRecordingPaused = true
            }
        }
    }

    func setHidesDesktopFiles(_ hidden: Bool) {
        if phase == .setup { UserDefaults.standard.set(hidden, forKey: AppPreferences.recordingHidesDesktopIconsKey) }
        updateSurfaceVisibility(hidesDesktopFiles: hidden)
    }

    func setHidesDock(_ hidden: Bool) {
        if phase == .setup { UserDefaults.standard.set(hidden, forKey: AppPreferences.recordingHidesDockKey) }
        updateSurfaceVisibility(hidesDock: hidden)
    }
}
