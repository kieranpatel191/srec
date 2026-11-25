import AppKit
import AVFoundation
import Speech
import SwiftUI

// MARK: - Deterministic Fuzzy Script Matcher (Testable Pure Core)

enum TeleprompterScriptMatcher {
    /// Given the full script text, current character cursor `currentIndex`, and the
    /// latest partial speech recognition string `spokenTail`, advances `currentIndex`
    /// smoothly within a forward lookahead window while ignoring off-script improvisation.
    static func advanceCursor(
        script: String,
        currentIndex: Int,
        spokenTail: String,
        lookaheadChars: Int = 140
    ) -> Int {
        let scriptChars = Array(script)
        guard !scriptChars.isEmpty else { return 0 }
        let clampedCurrent = min(max(currentIndex, 0), scriptChars.count - 1)

        let cleanSpoken = Array(spokenTail.lowercased().filter { $0.isLetter || $0.isNumber })
        guard cleanSpoken.count >= 2 else { return clampedCurrent }
        let probeLen = min(cleanSpoken.count, 7)
        let probe = Array(cleanSpoken.suffix(probeLen))

        // Build normalized character map in [clampedCurrent - 8 ... clampedCurrent + lookaheadChars]
        let winStart = max(0, clampedCurrent - 8)
        let winEnd = min(scriptChars.count, clampedCurrent + lookaheadChars)
        guard winStart < winEnd else { return clampedCurrent }

        var normChars: [Character] = []
        var rawIndices: [Int] = []
        for idx in winStart..<winEnd {
            let ch = scriptChars[idx]
            if ch.isLetter || ch.isNumber {
                normChars.append(Character(ch.lowercased()))
                rawIndices.append(idx)
            }
        }
        guard normChars.count >= probe.count else { return clampedCurrent }

        var bestRawIndex: Int?
        var bestScore = 0.0
        for i in 0...(normChars.count - probe.count) {
            var matches = 0
            for j in 0..<probe.count where normChars[i + j] == probe[j] {
                matches += 1
            }
            let ratio = Double(matches) / Double(probe.count)
            // Require >= 70% character match so improvisation never jumps ahead wildly
            if ratio >= 0.70 {
                let candidateEndRaw = rawIndices[i + probe.count - 1]
                // Slight preference for forward continuity near current cursor
                let jumpPenalty = Double(abs(candidateEndRaw - clampedCurrent)) * 0.0015
                let score = ratio - jumpPenalty
                if score > bestScore {
                    bestScore = score
                    bestRawIndex = candidateEndRaw
                }
            }
        }
        if let bestRawIndex, bestRawIndex >= clampedCurrent - 2 {
            return min(bestRawIndex + 1, scriptChars.count)
        }
        return clampedCurrent
    }
}

// MARK: - Sonic Microphone Aura Monitor (Anti-Muted / Anti-Clip Guard)

enum SonicAuraHealth: Equatable, Sendable {
    case idle
    case healthy(level: Double)
    case silentWarning
    case clippingWarning
}

struct SonicMicrophoneAuraEvaluator {
    static func evaluate(
        enabled: Bool,
        isPaused: Bool,
        level: Double?,
        elapsedRecordingSeconds: Double
    ) -> SonicAuraHealth {
        guard enabled, !isPaused else { return .idle }
        let safeLevel = min(max(level ?? 0, 0), 1)
        if safeLevel >= 0.93 {
            return .clippingWarning
        }
        if elapsedRecordingSeconds >= 8.0, safeLevel < 0.005 {
            return .silentWarning
        }
        return .healthy(level: safeLevel)
    }
}

struct SonicMicrophoneAuraBadge: View {
    let health: SonicAuraHealth

    var body: some View {
        switch health {
        case .idle:
            EmptyView()
        case let .healthy(level):
            ZStack {
                Circle()
                    .strokeBorder(
                        Color(red: 0.20, green: 0.84, blue: 0.60).opacity(0.28 + level * 0.55),
                        lineWidth: 1.6
                    )
                    .frame(width: 18 + CGFloat(level) * 7, height: 18 + CGFloat(level) * 7)
                Circle()
                    .fill(Color(red: 0.20, green: 0.84, blue: 0.60))
                    .frame(width: 6, height: 6)
            }
            .frame(width: 24, height: 24)
            .animation(.easeOut(duration: 0.14), value: Int((level * 20).rounded()))
            .help(appLocalized("人声输入正常"))
        case .silentWarning:
            HStack(spacing: 4) {
                Image(systemName: "mic.slash.fill")
                    .font(.system(size: 10, weight: .bold))
                Text(appLocalized("无声"))
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(.orange)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.orange.opacity(0.15), in: Capsule())
            .help(appLocalized("麦克风已开启但持续未检测到输入电平，请确认未硬件静音或选错设备"))
        case .clippingWarning:
            HStack(spacing: 4) {
                Image(systemName: "waveform.badge.exclamationmark")
                    .font(.system(size: 10, weight: .bold))
                Text(appLocalized("过载"))
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(.red)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.red.opacity(0.15), in: Capsule())
            .help(appLocalized("麦克风电平接近削波，建议稍微远离麦克风或调低输入增益"))
        }
    }
}

// MARK: - Voice-Synced Invisible Notch Teleprompter

@MainActor
final class NotchTeleprompterStore: ObservableObject {
    private enum Key {
        static let script = "srec.teleprompter.script"
        static let fontSize = "srec.teleprompter.fontSize"
        static let cruiseSpeed = "srec.teleprompter.cruiseSpeed"
        static let voiceSync = "srec.teleprompter.voiceSync"
    }

    @Published var script: String {
        didSet { UserDefaults.standard.set(script, forKey: Key.script) }
    }
    @Published var fontSize: Double {
        didSet { UserDefaults.standard.set(fontSize, forKey: Key.fontSize) }
    }
    @Published var cruisePixelsPerSecond: Double {
        didSet { UserDefaults.standard.set(cruisePixelsPerSecond, forKey: Key.cruiseSpeed) }
    }
    @Published var voiceSyncEnabled: Bool {
        didSet { UserDefaults.standard.set(voiceSyncEnabled, forKey: Key.voiceSync) }
    }
    @Published var activeCharIndex: Int = 0
    @Published var isPlaying: Bool = false
    @Published var voiceTrackingActive: Bool = false
    @Published var statusNote: String = ""

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var cruiseTimer: Timer?

    init() {
        let savedScript = UserDefaults.standard.string(forKey: Key.script)
        if let savedScript, !savedScript.isEmpty {
            script = savedScript
        } else {
            let memoText = RecorderMemoController.shared.store.text
            script = memoText.isEmpty
                ? "大家好，今天用几分钟带大家快速看清这套核心流程。\n第一步，我们先打开工作台确认输入配置；\n第二步，重点演示一键自动成片与局部精修；\n最后总结三个可直接复用的实战要点。"
                : memoText
        }
        let savedFont = UserDefaults.standard.object(forKey: Key.fontSize) as? Double ?? 22
        fontSize = min(max(savedFont, 16), 36)
        let savedSpeed = UserDefaults.standard.object(forKey: Key.cruiseSpeed) as? Double ?? 28
        cruisePixelsPerSecond = min(max(savedSpeed, 10), 90)
        voiceSyncEnabled = UserDefaults.standard.object(forKey: Key.voiceSync) as? Bool ?? true
    }

    func togglePlay() {
        if isPlaying {
            stopTracking()
        } else {
            startTracking()
        }
    }

    func resetToTop() {
        activeCharIndex = 0
    }

    func syncFromMemo() {
        let memo = RecorderMemoController.shared.store.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !memo.isEmpty else { return }
        script = memo
        activeCharIndex = 0
    }

    func startTracking() {
        stopTracking()
        isPlaying = true
        if voiceSyncEnabled {
            startVoiceRecognitionOrFallback()
        } else {
            startCruiseTimer()
        }
    }

    func stopTracking() {
        isPlaying = false
        voiceTrackingActive = false
        cruiseTimer?.invalidate()
        cruiseTimer = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioEngine = nil
        statusNote = ""
    }

    private func startVoiceRecognitionOrFallback() {
        let auth = SFSpeechRecognizer.authorizationStatus()
        if auth == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { [weak self] granted in
                Task { @MainActor in
                    guard let self, self.isPlaying else { return }
                    if granted == .authorized {
                        self.launchSpeechStream()
                    } else {
                        self.statusNote = appLocalized("未开启语音识别权限，已自动切换为平滑匀速滚屏")
                        self.startCruiseTimer()
                    }
                }
            }
            return
        }
        guard auth == .authorized else {
            statusNote = appLocalized("语音跟读未授权，已切换为匀速滚屏")
            startCruiseTimer()
            return
        }
        launchSpeechStream()
    }

    private func launchSpeechStream() {
        let localeID = UserDefaults.standard.string(forKey: "srec.captions.language")
            ?? Locale.preferredLanguages.first ?? "zh-CN"
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID))
            ?? SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.isAvailable else {
            statusNote = appLocalized("本机语音引擎暂不可用，已切换匀速滚屏")
            startCruiseTimer()
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            startCruiseTimer()
            return
        }
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        do {
            engine.prepare()
            try engine.start()
            self.audioEngine = engine
            self.recognitionRequest = request
            self.voiceTrackingActive = true
            self.statusNote = appLocalized("语音跟读中 · 眼神请自然直视上方镜头")

            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                guard let self else { return }
                if let result {
                    let tail = String(result.bestTranscription.formattedString.suffix(18))
                    Task { @MainActor in
                        guard self.isPlaying else { return }
                        self.activeCharIndex = TeleprompterScriptMatcher.advanceCursor(
                            script: self.script,
                            currentIndex: self.activeCharIndex,
                            spokenTail: tail
                        )
                    }
                }
                if error != nil {
                    Task { @MainActor in
                        guard self.isPlaying else { return }
                        self.voiceTrackingActive = false
                        self.startCruiseTimer()
                    }
                }
            }
        } catch {
            startCruiseTimer()
        }
    }

    private func startCruiseTimer() {
        cruiseTimer?.invalidate()
        let charsPerTick = max(1, Int((cruisePixelsPerSecond / 18.0).rounded()))
        cruiseTimer = Timer.scheduledTimer(withTimeInterval: 0.32, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                let total = self.script.count
                if self.activeCharIndex < total {
                    self.activeCharIndex = min(total, self.activeCharIndex + charsPerTick)
                } else {
                    self.stopTracking()
                }
            }
        }
    }
}

@MainActor
final class NotchTeleprompterController: NSObject, ObservableObject {
    static let shared = NotchTeleprompterController()

    @Published private(set) var isVisible = false
    let store = NotchTeleprompterStore()
    private var panel: NSPanel?

    func toggle(on screen: NSScreen? = NSScreen.main) {
        if isVisible { hide() } else { show(on: screen) }
    }

    func show(on preferredScreen: NSScreen? = NSScreen.main) {
        let targetScreen = preferredScreen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen = targetScreen else { return }
        let panel = self.panel ?? makePanel()
        let width: CGFloat = 520
        let height: CGFloat = 178
        // Anchor directly below the top camera notch so the speaker's eyes look straight into the lens!
        let originX = screen.frame.midX - width / 2
        let originY = screen.visibleFrame.maxY - height - 4
        panel.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)
        panel.level = .statusBar
        panel.orderFrontRegardless()
        isVisible = true
    }

    func hide() {
        guard isVisible else { return }
        store.stopTracking()
        panel?.orderOut(nil)
        isVisible = false
    }

    func shutdown() {
        hide()
        panel?.close()
        panel = nil
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 178),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.isReleasedWhenClosed = false
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // CRITICAL PRIVACY & UX GUARANTEE: `.none` instructs macOS WindowServer to omit this
        // window from ALL screen / display / area captures (0 pixels in output video!).
        p.sharingType = .none
        p.identifier = NSUserInterfaceItemIdentifier("srec.notch.teleprompter")
        p.contentViewController = NSHostingController(
            rootView: NotchTeleprompterView(store: store, onClose: { [weak self] in self?.hide() })
        )
        self.panel = p
        return p
    }
}

private struct NotchTeleprompterView: View {
    @ObservedObject var store: NotchTeleprompterStore
    let onClose: () -> Void
    @State private var isEditingScript = false

    private var splitScript: (spoken: String, active: String, upcoming: String) {
        let chars = Array(store.script)
        guard !chars.isEmpty else { return ("", "", "") }
        let idx = min(max(store.activeCharIndex, 0), chars.count)
        let spoken = String(chars[0..<idx])
        let activeEnd = min(chars.count, idx + 22)
        let active = String(chars[idx..<activeEnd])
        let upcoming = String(chars[activeEnd..<chars.count])
        return (spoken, active, upcoming)
    }

    var body: some View {
        VStack(spacing: 6) {
            // Top lens guide + ultra-compact controls
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(store.voiceTrackingActive ? Color.green : Color.cyan)
                        .frame(width: 7, height: 7)
                    Text(appLocalized("隐形提词 · 录屏不入画"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                }
                Spacer()
                Toggle(appLocalized("语音跟读"), isOn: $store.voiceSyncEnabled)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.82))
                Button {
                    isEditingScript.toggle()
                } label: {
                    Image(systemName: isEditingScript ? "checkmark.circle.fill" : "pencil")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.85))
                .help(appLocalized(isEditingScript ? "完成改稿" : "编辑提词文稿"))

                Button {
                    store.resetToTop()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.85))
                .help(appLocalized("回到开头"))

                Button {
                    store.togglePlay()
                } label: {
                    Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.72))
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            if isEditingScript {
                TextEditor(text: $store.script)
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        let parts = splitScript
                        (
                            Text(parts.spoken)
                                .foregroundColor(.white.opacity(0.36))
                            + Text(parts.active)
                                .foregroundColor(Color(red: 0.45, green: 0.95, blue: 0.72))
                                .fontWeight(.bold)
                            + Text(parts.upcoming)
                                .foregroundColor(.white.opacity(0.95))
                        )
                        .font(.system(size: CGFloat(store.fontSize), weight: .medium))
                        .lineSpacing(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .id("teleprompter-text")
                    }
                    .onChange(of: store.activeCharIndex) { _, newIdx in
                        let progress = Double(newIdx) / Double(max(store.script.count, 1))
                        withAnimation(.easeOut(duration: 0.20)) {
                            proxy.scrollTo("teleprompter-text", anchor: UnitPoint(x: 0.5, y: min(max(progress, 0.08), 0.92)))
                        }
                    }
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.80))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                )
        )
        .environment(\.colorScheme, .dark)
    }
}

struct NotchTeleprompterButton: View {
    var size: CGFloat = 36
    @ObservedObject private var teleprompter = NotchTeleprompterController.shared

    var body: some View {
        RecorderNativeActionButton(
            accessibilityLabel: appLocalized(teleprompter.isVisible ? "收起隐形提词器" : "打开刘海隐形提词器"),
            accessibilityIdentifier: "recorder.teleprompter.toggle",
            isEnabled: true,
            width: size,
            height: size,
            cornerRadius: RecorderStyle.controlRadius,
            highlightOpacity: 0.05,
            action: { teleprompter.toggle() }
        ) {
            ZStack {
                if teleprompter.isVisible {
                    RoundedRectangle(cornerRadius: RecorderStyle.controlRadius, style: .continuous)
                        .fill(RecorderStyle.accent.opacity(0.16))
                }
                EditorSymbol("text.viewfinder", size: 13)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(teleprompter.isVisible ? RecorderStyle.accent : RecorderStyle.ink)
            }
            .frame(width: size, height: size)
        }
        .help(appLocalized("刘海隐形提词器（语音自动跟读 · 录屏绝不入画）"))
    }
}
