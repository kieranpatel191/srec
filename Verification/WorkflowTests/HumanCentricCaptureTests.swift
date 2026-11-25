import AppKit
import Carbon.HIToolbox
import CoreImage
import Foundation
import Testing
@testable import SRECApp
import RecorderCore

@Suite("Director 0.18 Human-Centric Capture Suite Tests")
struct HumanCentricCaptureTests {

    @Test("TeleprompterScriptMatcher tracks live speech smoothly and ignores off-script improvisation")
    func teleprompterFuzzyScriptTracking() {
        let script = "大家好，今天带大家体验全新的自动编排工作台。第一步我们先设置录制画幅，第二步点击一键应用生成高清成片。"
        var cursor = 0
        cursor = TeleprompterScriptMatcher.advanceCursor(script: script, currentIndex: cursor, spokenTail: "今天带大家体验全新")
        #expect(cursor >= 10 && cursor <= 18)

        let beforeImprov = cursor
        // Speaker pauses reading to improvise off-script commentary
        cursor = TeleprompterScriptMatcher.advanceCursor(script: script, currentIndex: cursor, spokenTail: "顺便提一句这里窗户外面在下雨")
        #expect(cursor == beforeImprov)

        // Speaker returns to script
        cursor = TeleprompterScriptMatcher.advanceCursor(script: script, currentIndex: cursor, spokenTail: "第一步我们先设置录制画幅")
        #expect(cursor > beforeImprov + 8)
    }

    @Test("NotchTeleprompterController configures window sharingType = .none so recordings never capture it")
    @MainActor
    func notchTeleprompterWindowIsCaptureInvisible() {
        let controller = NotchTeleprompterController.shared
        controller.show()
        #expect(controller.isVisible)
        let mirror = Mirror(reflecting: controller)
        let panel = mirror.children.first(where: { $0.label == "panel" })?.value as? NSPanel
        #expect(panel?.sharingType == NSWindow.SharingType.none)
        controller.hide()
        #expect(!controller.isVisible)
    }

    @Test("SonicMicrophoneAuraEvaluator distinguishes healthy voice, >8s dead-mic silence, and clipping")
    func sonicMicrophoneAuraEvaluation() {
        #expect(SonicMicrophoneAuraEvaluator.evaluate(enabled: false, isPaused: false, level: 0, elapsedRecordingSeconds: 20) == .idle)
        #expect(SonicMicrophoneAuraEvaluator.evaluate(enabled: true, isPaused: true, level: 0, elapsedRecordingSeconds: 20) == .idle)
        #expect(SonicMicrophoneAuraEvaluator.evaluate(enabled: true, isPaused: false, level: 0.42, elapsedRecordingSeconds: 5) == .healthy(level: 0.42))
        #expect(SonicMicrophoneAuraEvaluator.evaluate(enabled: true, isPaused: false, level: 0.001, elapsedRecordingSeconds: 10.5) == .silentWarning)
        #expect(SonicMicrophoneAuraEvaluator.evaluate(enabled: true, isPaused: false, level: 0.96, elapsedRecordingSeconds: 3.0) == .clippingWarning)
    }

    @Test("KeystrokeSidecarRecorder strictly blocks plain typing for privacy while capturing modifier shortcuts")
    @MainActor
    func keystrokePrivacyAnd3DKeycapGeneration() throws {
        // Plain typing and Shift-only typing MUST return nil (never log passwords or prose)
        #expect(KeystrokeSidecarRecorder.formatShortcutIfEligible(modifiers: [], keyCode: UInt16(kVK_ANSI_A), charactersIgnoringModifiers: "a") == nil)
        #expect(KeystrokeSidecarRecorder.formatShortcutIfEligible(modifiers: [.shift], keyCode: UInt16(kVK_ANSI_P), charactersIgnoringModifiers: "p") == nil)

        // Genuine shortcuts format cleanly
        let cmdK = KeystrokeSidecarRecorder.formatShortcutIfEligible(modifiers: [.command], keyCode: UInt16(kVK_ANSI_K), charactersIgnoringModifiers: "k")
        #expect(cmdK == "⌘ K")

        let cmdShiftP = KeystrokeSidecarRecorder.formatShortcutIfEligible(modifiers: [.command, .shift], keyCode: UInt16(kVK_ANSI_P), charactersIgnoringModifiers: "p")
        #expect(cmdShiftP == "⇧ ⌘ P")

        let fn5 = KeystrokeSidecarRecorder.formatShortcutIfEligible(modifiers: [], keyCode: UInt16(kVK_F5), charactersIgnoringModifiers: nil)
        #expect(fn5 == "F5")

        // Sidecar save + load + 3D tactile keycap timeline batch generation
        let pkg = FileManager.default.temporaryDirectory.appendingPathComponent("srec-keysidecar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pkg) }

        let sampleShortcuts: [RecordedKeystrokeShortcut] = [
            .init(time: 1.2, displayShortcut: "⌘ K", keyCode: UInt16(kVK_ANSI_K)),
            .init(time: 4.5, displayShortcut: "⇧ ⌘ P", keyCode: UInt16(kVK_ANSI_P)),
        ]
        try KeystrokeSidecarRecorder.save(sampleShortcuts, in: pkg)
        let loaded = KeystrokeSidecarRecorder.load(in: pkg)
        #expect(loaded.count == 2)

        let store = EditorStore(document: .init(project: RecorderProject()))
        let count = try KeystrokeSidecarRecorder.applyAsTactileKeycaps(
            shortcuts: loaded,
            artStyle: .linearNoir,
            enableMicroSFX: true,
            in: store,
            package: pkg,
            outputDuration: 10.0
        )
        #expect(count == 2)
        #expect(store.project.timeline.animationClips.count == 2)
    }
}
