import Foundation
import XCTest
@testable import RecorderCore
@testable import SRECApp

final class ImplicitStateMachineAuditTests: XCTestCase {
    @MainActor
    func testAppStateSnapshotEliminatesAmbiguousFlagsAndExposesAXContract() async throws {
        let model = AppModel(workspace: ProjectWorkspace(), purpose: .editing)
        model.phase = .setup
        let setupSnap = SRECAppStateSnapshot.capture(
            appModel: model,
            editorStore: nil,
            playback: nil
        )
        XCTAssertEqual(setupSnap.workspace.phaseCode, "setup")
        XCTAssertFalse(setupSnap.editorAttached)
        XCTAssertEqual(setupSnap.cameraInput, .off)
        XCTAssertTrue(setupSnap.validActions.contains("app.state"))
        XCTAssertFalse(setupSnap.validActions.contains("timeline.cut"))

        // Verify pause/resume/queued-stop explicit projection:
        model.phase = .recording
        model.isRecordingPaused = false
        model.isPauseTransitioning = true
        model.stopRequestedDuringPauseTransition = true
        let pausingSnap = SRECAppStateSnapshot.capture(
            appModel: model,
            editorStore: nil,
            playback: nil
        )
        XCTAssertEqual(pausingSnap.workspace, .recording(.pausing(stopQueued: true)))
        XCTAssertEqual(pausingSnap.workspace.visualSpec.tone, SRECVisualTone.warning)

        // Verify AgentBridgeServer serves `app.state` even when no editor is attached:
        AgentBridgeServer.shared.bindAppModel(model)
        let axPayload = try await AgentBridgeServer.shared.perform("app.state", [:]) as? [String: Any]
        XCTAssertEqual(axPayload?["phase"] as? String, "recording")
        XCTAssertEqual(axPayload?["editorAttached"] as? Bool, false)
    }

    @MainActor
    func testEditorMediaSessionDoesNotLeakStalePreparedMediaOnEmptyOrFailure() async throws {
        let session = EditorMediaSession()
        XCTAssertEqual(session.explicitState, .empty)
        XCTAssertNil(session.prepared)
        XCTAssertNil(session.verifiedPrepared)

        let missingRequest = EditorMediaRequest(
            editorSessionID: EditorSessionID(),
            source: EditorMediaInput(URL(fileURLWithPath: "/tmp/nonexistent-srec-\(UUID().uuidString).mp4")),
            camera: nil,
            microphone: nil,
            sourceSequence: .fullRecording,
            mediaManifest: ProjectMediaManifest(screen: ProjectMediaReference(relativePath: "missing.mp4")),
            pointerEvents: []
        )
        await session.prepare(missingRequest)
        if case .failed = session.explicitState {
            XCTAssertNil(session.prepared, "Failed media generation must never expose stale prepared media")
            XCTAssertNil(session.verifiedPrepared)
        } else {
            XCTFail("Expected failed explicit media state for nonexistent video file")
        }
    }

    func testAutoOrganizePlanSynchronizesOrchestrationVisualsOnSelectionToggle() {
        let zoomItem = AutoOrganizePlanItem(
            id: UUID(),
            section: .motion,
            start: 1.0,
            title: "镜头推进",
            detail: "聚焦按钮",
            evidence: "点击坐标",
            selected: true,
            duration: 2.0
        )
        let brief = SRECContentBrief(
            mode: .tutorial,
            prompt: "",
            language: "zh-Hans",
            preserveNaturalPauses: true,
            maximumMotionCount: 0
        )
        let orchestration = SRECContentOrchestrationPlan(
            brief: brief,
            evidence: [SRECEvidence(id: "p1", kind: .pointer, start: 1.0, duration: 0.1)],
            beats: [],
            visuals: [
                SRECVisualPlanItem(
                    intent: .zoom,
                    start: 1.0,
                    duration: 2.0,
                    title: "镜头推进",
                    evidenceIDs: ["p1"],
                    confidence: 0.9,
                    selected: true
                ),
            ],
            render: .init(engine: "native", outputs: []),
            source: "test"
        )
        var plan = AutoOrganizePlan(
            style: .sopcWalkthrough,
            contentMode: .tutorial,
            prompt: "",
            duration: 10.0,
            narration: [],
            items: [zoomItem],
            captions: [],
            basis: "b1",
            semanticSource: "test",
            orchestration: orchestration
        )

        // Initially 1 selected item -> ready to apply (no empty-selection blocking issue):
        let beforeReport = SRECOrchestrationQualityAudit.inspect(plan.orchestration!)
        XCTAssertTrue(beforeReport.isReadyToApply)
        XCTAssertEqual(beforeReport.selectedVisualCount, 1)

        // Unchecking the item and synchronizing orchestration visuals immediately updates preflight audit!
        plan.items[0].selected = false
        plan.synchronizeOrchestrationVisuals()
        let afterReport = SRECOrchestrationQualityAudit.inspect(plan.orchestration!)
        XCTAssertFalse(afterReport.isReadyToApply)
        XCTAssertEqual(afterReport.selectedVisualCount, 0)
        XCTAssertTrue(afterReport.issues.contains(where: { $0.id == "empty-selection" }))
    }

    func testRecordingRecoveryLifecycleStateRawValuesMatchOnDiskContract() throws {
        XCTAssertEqual(RecordingRecoveryLifecycleState.recording.rawValue, "recording")
        XCTAssertEqual(RecordingRecoveryLifecycleState.paused.rawValue, "paused")
        XCTAssertEqual(RecordingRecoveryLifecycleState.complete.rawValue, "complete")
        XCTAssertEqual(RecordingRecoveryLifecycleState.failed.rawValue, "failed")
        XCTAssertEqual(RecordingRecoveryLifecycleState.discarded.rawValue, "discarded")
        XCTAssertEqual(RecordingRecoveryLifecycleState.failedToStart.rawValue, "failed-to-start")
        XCTAssertEqual(RecordingRecoveryLifecycleState.recovered.rawValue, "recovered")
    }
}
