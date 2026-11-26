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

    @Test("NotchTeleprompterController configures window sharingType = .none and key capability across Studio & Compact modes")
    @MainActor
    func notchTeleprompterWindowIsCaptureInvisible() {
        let controller = NotchTeleprompterController.shared
        controller.show(openInStudio: true)
        #expect(controller.isVisible)
        #expect(controller.store.isStudioExpanded)
        let mirror = Mirror(reflecting: controller)
        let panel = mirror.children.first(where: { $0.label == "panel" })?.value as? NSPanel
        #expect(panel?.sharingType == NSWindow.SharingType.none)
        #expect(panel?.canBecomeKey == true)

        // Transitioning into recording automatically snaps Studio posture to Compact Camera-Lens HUD while keeping sharingType = .none
        controller.handlePhaseTransition(to: .recording)
        #expect(!controller.store.isStudioExpanded)
        #expect(panel?.sharingType == NSWindow.SharingType.none)

        controller.hide()
        #expect(!controller.isVisible)
    }

    @Test("Teleprompter 2.0 supports stage-cue skipping, bidirectional Outline & Mind-Map editing, and AI/offline transformations")
    @MainActor
    func teleprompterMindMapStructuredAndAIWorkflow() {
        let rawDraft = """
        【🎯 开场钩子】今天用 **3分钟** 带大家上手自动剪辑。
        此外，在这个过程当中，我们可以看到这套流程非常高效。

        【🛠️ 实操演示】核心两步操作
        [👉 切到终端演示快捷键]
        第一步 / 先打开提词器备稿；
        第二步 / 点击开始录制直接成片。
        """

        // 1. Rich tokenizer extracts stage cues, emphasis, and breath marks cleanly
        let tokens = TeleprompterRichTokenizer.tokenize(rawDraft)
        let hasStageCue = tokens.contains {
            if case let .stageCue(cue, _) = $0 { return cue.contains("切到终端") }
            return false
        }
        let hasEmphasis = tokens.contains {
            if case let .emphasis(text, _) = $0 { return text == "3分钟" }
            return false
        }
        #expect(hasStageCue)
        #expect(hasEmphasis)

        // 2. Voice matcher advances across `[👉 切到终端演示快捷键]` without requiring speaker to read stage cues aloud!
        let cuePos = (rawDraft as NSString).range(of: "[👉").location
        let advanced = TeleprompterScriptMatcher.advanceCursor(
            script: rawDraft,
            currentIndex: max(0, cuePos - 4),
            spokenTail: "第一步先打开提词器备稿"
        )
        #expect(advanced > cuePos + 12)

        // 3. Structured outline & Mind-Map bidirectional round-trip + node editing
        let sections = TeleprompterStructureConverter.parseOutline(from: rawDraft)
        #expect(sections.count >= 2)
        #expect(sections.contains { $0.screenAction?.contains("切到终端") == true })

        let store = NotchTeleprompterStore(defaults: UserDefaults(suiteName: "test.teleprompter.\(UUID().uuidString)")!)
        store.script = rawDraft
        store.syncStructuresFromScript()
        #expect(!store.mindMapRoot.children.isEmpty)

        let firstBranchID = store.mindMapRoot.children[0].id
        store.addMindMapChild(parentID: firstBranchID)
        if let addedID = store.selectedMindMapNodeID {
            store.updateMindMapNode(id: addedID, title: "脱稿眼神自然", cue: "演示镜头锚点")
        }
        store.applyMindMapToScript()
        #expect(store.script.contains("脱稿眼神自然"))
        #expect(!store.historyStack.isEmpty)
        store.restorePreviousSnapshot()

        // 4. AI service URL normalization, reasoning tag stripping & offline colloquial fallback
        #expect(TeleprompterAIService.resolveChatCompletionsURL(from: "https://api.deepseek.com/v1/")?.absoluteString == "https://api.deepseek.com/v1/chat/completions")
        #expect(TeleprompterAIService.resolveChatCompletionsURL(from: "https://api.openai.com/v1/chat/completions")?.absoluteString == "https://api.openai.com/v1/chat/completions")

        let thinkWrapped = "<think>先分析逻辑结构</think>\n```json\n{\"title\":\"录屏提词\",\"children\":[{\"title\":\"眼神防飘\",\"children\":[{\"title\":\"镜头正下方\"}]}]}\n```"
        let stripped = TeleprompterAIService.stripReasoningAndFences(thinkWrapped)
        let parsedMM = TeleprompterAIService.parseMindMapJSONOrFallback(stripped, originalScript: rawDraft)
        #expect(parsedMM.title == "录屏提词")
        #expect(parsedMM.children.first?.title == "眼神防飘")

        let localColloquial = TeleprompterAIService.performLocalFallback(script: rawDraft, action: .colloquial)
        #expect(localColloquial.usedLocalFallback)
        #expect(localColloquial.script.contains("另外 / "))
        #expect(localColloquial.script.contains("大家看屏幕上 / "))
    }

    @Test("Batch 1 UX loops: Edit menu remains visible in non-editor phases for ⌘V paste, File menu exposes ⌘N/⌘W, and EscapeDismissibleWindow drops text focus first")
    @MainActor
    func batchOneEntryExitAndMenuInvariants() {
        EditorMenuBridge.shared.installMainMenuItems()
        EditorMenuBridge.shared.setEditorMenuItemsVisible(false)

        if let mainMenu = NSApplication.shared.mainMenu {
            let editRoot = mainMenu.items.first { $0.identifier?.rawValue == "local.srec.app.edit-menu" }
            #expect(editRoot?.isHidden == false)
            if let fileMenu = mainMenu.items.first(where: { $0.identifier?.rawValue == "local.srec.app.file-menu" })?.submenu {
                #expect(fileMenu.items.contains { $0.keyEquivalent == "n" })
                #expect(fileMenu.items.contains { $0.keyEquivalent == "w" })
            }
        }

        let escWindow = EscapeDismissibleWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
        textView.isEditable = true
        escWindow.contentView?.addSubview(textView)
        escWindow.makeFirstResponder(textView)
        #expect(escWindow.firstResponder === textView)

        // First Escape drops typing focus without closing the window
        escWindow.cancelOperation(nil)
        #expect(escWindow.firstResponder !== textView)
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

    @Test("Camera defaults to OFF on fresh install, persists ON/OFF across launches, and double-click dismisses preview + disables camera in setup")
    @MainActor
    func cameraPersistenceDoubleClickDismissAndIconSemantics() {
        let suiteName = "test.camera.persistence.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: suiteName)!
        defer { suite.removePersistentDomain(forName: suiteName) }

        let cameras = [
            CaptureDeviceInfo(id: "cam-builtin", name: "FaceTime HD Camera"),
            CaptureDeviceInfo(id: "cam-usb", name: "Sony ZV-E10")
        ]

        // 1. Fresh install: cameraEnabled unset -> strictly OFF (returns nil)
        #expect(AppModel.preferredSavedCamera(in: cameras, defaults: suite) == nil)

        // 2. Last session had camera ON with Sony ZV-E10 -> restores Sony ZV-E10
        suite.set(true, forKey: CaptureDevicePreferenceKey.cameraEnabled)
        suite.set("cam-usb", forKey: CaptureDevicePreferenceKey.cameraID)
        suite.set("Sony ZV-E10", forKey: CaptureDevicePreferenceKey.cameraName)
        #expect(AppModel.preferredSavedCamera(in: cameras, defaults: suite)?.id == "cam-usb")

        // 3. External USB camera unplugged on next launch, but cameraEnabled was ON -> falls back to built-in camera
        let builtinOnly = [CaptureDeviceInfo(id: "cam-builtin", name: "FaceTime HD Camera")]
        #expect(AppModel.preferredSavedCamera(in: builtinOnly, defaults: suite)?.id == "cam-builtin")

        // 4. Turning camera OFF sets cameraEnabled = false -> next launch stays OFF
        suite.set(false, forKey: CaptureDevicePreferenceKey.cameraEnabled)
        #expect(AppModel.preferredSavedCamera(in: cameras, defaults: suite) == nil)

        // 5. Double-clicking camera preview bubble in setup disables camera & hides preview
        let previewController = CameraPreviewWindowController()
        var doubleClicked = false
        previewController.onDoubleClick = {
            doubleClicked = true
            previewController.hide()
        }
        previewController.showPreview()
        #expect(previewController.isVisible)
        previewController.simulateDoubleClickForTesting()
        #expect(doubleClicked)
        #expect(!previewController.isVisible)
        previewController.releaseResources()

        // 6. Setup bar icon semantics: muted mic has distinct slash, teleprompter uses minimal line art, and minimize uses minus
        #expect(EditorSymbolCatalog.kind(for: "mic.slash.fill") == .microphoneOff)
        #expect(EditorSymbolCatalog.kind(for: "text.viewfinder") == .teleprompter)
        #expect(EditorSymbolCatalog.kind(for: "minus") == .minus)

        // 7. Camera hover lens HUD cycles shape cleanly (.circle -> .roundedSquare -> .sourceAspect -> .circle)
        let originalShape = AppPreferences.recordingCameraPreviewShape
        defer {
            UserDefaults.standard.set(originalShape.rawValue, forKey: "recording.camera-preview-shape")
        }
        UserDefaults.standard.set(RecordingCameraPreviewShape.circle.rawValue, forKey: "recording.camera-preview-shape")
        #expect(AppPreferences.cycleRecordingCameraPreviewShape() == .roundedSquare)
        #expect(AppPreferences.cycleRecordingCameraPreviewShape() == .sourceAspect)
        #expect(AppPreferences.cycleRecordingCameraPreviewShape() == .circle)

        // 8. Teleprompter defaults to Minimalist Zen mode, supports 10%-96% ghost glass opacity, and undoable clear
        let tpSuiteName = "test.tp.zen.\(UUID().uuidString)"
        let tpSuite = UserDefaults(suiteName: tpSuiteName)!
        defer { tpSuite.removePersistentDomain(forName: tpSuiteName) }
        let tpStore = NotchTeleprompterStore(defaults: tpSuite)
        #expect(tpStore.isMinimalistMode == true)
        tpStore.backgroundOpacity = 0.16
        #expect(abs(tpStore.backgroundOpacity - 0.16) < 0.001)
        let originalScript = tpStore.script
        tpStore.clearScript()
        #expect(tpStore.script.isEmpty)
        tpStore.restorePreviousSnapshot()
        #expect(tpStore.script == originalScript)
    }
}
