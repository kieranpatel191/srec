import AppKit
import AVFoundation
import Speech
import SwiftUI

// MARK: - Deterministic Fuzzy Script Matcher (Stage-Cue Aware + Improvisation Safe)

enum TeleprompterScriptMatcher {
    /// Given the full script text, current character cursor `currentIndex`, and the
    /// latest partial speech recognition string `spokenTail`, advances `currentIndex`
    /// smoothly within a forward lookahead window while ignoring off-script improvisation
    /// and automatically skipping over `[👉 屏幕演示提示]` stage cues!
    static func advanceCursor(
        script: String,
        currentIndex: Int,
        spokenTail: String,
        lookaheadChars: Int = 180
    ) -> Int {
        let scriptChars = Array(script)
        guard !scriptChars.isEmpty else { return 0 }
        let clampedCurrent = min(max(currentIndex, 0), scriptChars.count - 1)

        let cleanSpoken = Array(spokenTail.lowercased().filter { $0.isLetter || $0.isNumber })
        guard cleanSpoken.count >= 2 else { return clampedCurrent }
        let probeLen = min(cleanSpoken.count, 7)
        let probe = Array(cleanSpoken.suffix(probeLen))

        let (spokenOnly, rawIndexMap) = TeleprompterRichTokenizer.spokenIndexMap(for: script)
        let spokenChars = Array(spokenOnly)
        guard !spokenChars.isEmpty, spokenChars.count == rawIndexMap.count else { return clampedCurrent }

        // Locate current spoken-array anchor corresponding to `clampedCurrent`
        let spokenAnchor = rawIndexMap.firstIndex(where: { $0 >= clampedCurrent }) ?? (spokenChars.count - 1)
        let winStart = max(0, spokenAnchor - 8)
        let winEnd = min(spokenChars.count, spokenAnchor + lookaheadChars)
        guard winStart < winEnd else { return clampedCurrent }

        var normChars: [Character] = []
        var rawIndices: [Int] = []
        for idx in winStart..<winEnd {
            let ch = spokenChars[idx]
            if ch.isLetter || ch.isNumber {
                normChars.append(Character(ch.lowercased()))
                rawIndices.append(rawIndexMap[idx])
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
                let jumpPenalty = Double(abs(candidateEndRaw - clampedCurrent)) * 0.0014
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

// MARK: - Teleprompter Snapshot & Store (Verbatim + Structured + Mind-Map + AI Studio)

struct TeleprompterHistorySnapshot: Equatable {
    let label: String
    let script: String
    let outlineSections: [TeleprompterOutlineSection]
    let mindMapRoot: TeleprompterMindMapNode
    let displayMode: TeleprompterDisplayMode
}

@MainActor
final class NotchTeleprompterStore: ObservableObject {
    private enum Key {
        static let script = "srec.teleprompter.script"
        static let displayMode = "srec.teleprompter.displayMode"
        static let outlineData = "srec.teleprompter.outlineJSON"
        static let mindMapData = "srec.teleprompter.mindMapJSON"
        static let fontSize = "srec.teleprompter.fontSize"
        static let cruiseSpeed = "srec.teleprompter.cruiseSpeed"
        static let voiceSync = "srec.teleprompter.voiceSync"
        static let opacity = "srec.teleprompter.backgroundOpacity"
        static let mirrored = "srec.teleprompter.mirrored"
        static let autoSnapOnRecord = "srec.teleprompter.autoSnapOnRecord"
        static let minimalistMode = "srec.teleprompter.minimalistMode"
    }

    @Published var script: String {
        didSet { schedulePersist() }
    }
    @Published var displayMode: TeleprompterDisplayMode {
        didSet { UserDefaults.standard.set(displayMode.rawValue, forKey: Key.displayMode) }
    }
    @Published var outlineSections: [TeleprompterOutlineSection] {
        didSet { schedulePersist() }
    }
    @Published var mindMapRoot: TeleprompterMindMapNode {
        didSet { schedulePersist() }
    }
    @Published var fontSize: Double {
        didSet { UserDefaults.standard.set(fontSize, forKey: Key.fontSize) }
    }
    @Published var cruisePixelsPerSecond: Double {
        didSet { UserDefaults.standard.set(cruisePixelsPerSecond, forKey: Key.cruiseSpeed) }
    }
    @Published var voiceSyncEnabled: Bool {
        didSet {
            UserDefaults.standard.set(voiceSyncEnabled, forKey: Key.voiceSync)
            if isPlaying { startTracking() }
        }
    }
    @Published var backgroundOpacity: Double {
        didSet {
            let clamped = min(max(backgroundOpacity, 0.10), 0.96)
            if abs(clamped - backgroundOpacity) > 0.0001 {
                backgroundOpacity = clamped
                return
            }
            UserDefaults.standard.set(backgroundOpacity, forKey: Key.opacity)
        }
    }
    @Published var isMirrored: Bool {
        didSet { UserDefaults.standard.set(isMirrored, forKey: Key.mirrored) }
    }
    @Published var autoSnapOnRecord: Bool {
        didSet { UserDefaults.standard.set(autoSnapOnRecord, forKey: Key.autoSnapOnRecord) }
    }
    @Published var isMinimalistMode: Bool {
        didSet { UserDefaults.standard.set(isMinimalistMode, forKey: Key.minimalistMode) }
    }

    @Published var activeCharIndex: Int = 0
    @Published var selectedMindMapNodeID: UUID?
    @Published var isPlaying: Bool = false
    @Published var voiceTrackingActive: Bool = false
    @Published var isStudioExpanded: Bool = false
    @Published var isAIRunning: Bool = false
    @Published var statusNote: String = ""
    @Published var showMissingKeyBanner: Bool = false
    @Published private(set) var historyStack: [TeleprompterHistorySnapshot] = []

    private var persistTask: Task<Void, Never>?
    private var aiTask: Task<Void, Never>?
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var cruiseTimer: Timer?

    init(defaults: UserDefaults = .standard) {
        let initialScript: String
        if let saved = defaults.string(forKey: Key.script),
           !saved.isEmpty,
           !saved.hasPrefix("【🎯 开场钩子】**30秒**带你看清这套高效录屏工作流") {
            initialScript = saved
        } else {
            let memoText = RecorderMemoController.shared.store.text.trimmingCharacters(in: .whitespacesAndNewlines)
            initialScript = memoText.isEmpty
                ? """
                【开场】大家好 / 今天用最短时间，带大家看清这套高效工作流。

                【核心演示】看着镜头也能自然脱稿
                [👉 切换到演示画面]
                第一 / 鼠标移开自动进入 **极简无框模式**，视线正对摄像头；
                第二 / 点顶部 **改稿** 可随时粘贴台词，或一键切 **提纲** 与 **导图**。
                """
                : memoText
        }
        self.script = initialScript

        let savedMode = defaults.string(forKey: Key.displayMode).flatMap(TeleprompterDisplayMode.init(rawValue:)) ?? .verbatim
        self.displayMode = savedMode

        if let data = defaults.data(forKey: Key.outlineData),
           let decoded = try? JSONDecoder().decode([TeleprompterOutlineSection].self, from: data),
           !decoded.isEmpty {
            self.outlineSections = decoded
        } else {
            self.outlineSections = TeleprompterStructureConverter.parseOutline(from: initialScript)
        }

        if let data = defaults.data(forKey: Key.mindMapData),
           let decoded = try? JSONDecoder().decode(TeleprompterMindMapNode.self, from: data) {
            self.mindMapRoot = decoded
        } else {
            self.mindMapRoot = TeleprompterStructureConverter.parseMindMap(from: initialScript)
        }

        let savedFont = defaults.object(forKey: Key.fontSize) as? Double ?? 22
        self.fontSize = min(max(savedFont, 16), 38)
        let savedSpeed = defaults.object(forKey: Key.cruiseSpeed) as? Double ?? 30
        self.cruisePixelsPerSecond = min(max(savedSpeed, 10), 95)
        self.voiceSyncEnabled = defaults.object(forKey: Key.voiceSync) as? Bool ?? true
        let savedOpacity = defaults.object(forKey: Key.opacity) as? Double ?? 0.72
        self.backgroundOpacity = min(max(savedOpacity, 0.10), 0.96)
        self.isMirrored = defaults.object(forKey: Key.mirrored) as? Bool ?? false
        self.autoSnapOnRecord = defaults.object(forKey: Key.autoSnapOnRecord) as? Bool ?? true
        self.isMinimalistMode = defaults.object(forKey: Key.minimalistMode) as? Bool ?? true
    }

    // MARK: Persistence & History

    private func schedulePersist() {
        persistTask?.cancel()
        persistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(260))
            self?.flushPersist()
        }
    }

    func flushPersist(defaults: UserDefaults = .standard) {
        persistTask?.cancel()
        persistTask = nil
        defaults.set(script, forKey: Key.script)
        if let outlineData = try? JSONEncoder().encode(outlineSections) {
            defaults.set(outlineData, forKey: Key.outlineData)
        }
        if let mmData = try? JSONEncoder().encode(mindMapRoot) {
            defaults.set(mmData, forKey: Key.mindMapData)
        }
    }

    func pushSnapshot(label: String) {
        let snap = TeleprompterHistorySnapshot(
            label: label,
            script: script,
            outlineSections: outlineSections,
            mindMapRoot: mindMapRoot,
            displayMode: displayMode
        )
        if historyStack.last != snap {
            historyStack.append(snap)
            if historyStack.count > 15 {
                historyStack.removeFirst(historyStack.count - 15)
            }
        }
    }

    func restorePreviousSnapshot() {
        guard let prev = historyStack.popLast() else { return }
        script = prev.script
        outlineSections = prev.outlineSections
        mindMapRoot = prev.mindMapRoot
        displayMode = prev.displayMode
        statusNote = appLocalized("已恢复到修改前一版文稿")
    }

    // MARK: Computed Metrics & Active Positions

    var spokenCharacterCount: Int {
        TeleprompterRichTokenizer.spokenIndexMap(for: script).spokenText.filter { !$0.isWhitespace }.count
    }

    var estimatedDurationString: String {
        let totalSecs = max(5, Int((Double(spokenCharacterCount) / 3.8).rounded()))
        let mins = totalSecs / 60
        let secs = totalSecs % 60
        return mins > 0 ? String(format: "%d分%02d秒", mins, secs) : "\(secs)秒"
    }

    var progressPercentage: Int {
        guard !script.isEmpty else { return 0 }
        return min(100, max(0, Int((Double(activeCharIndex) / Double(max(script.count, 1)) * 100).rounded())))
    }

    var activeSectionIndex: Int {
        TeleprompterStructureConverter.activeSectionIndex(forCharIndex: activeCharIndex, in: outlineSections)
    }

    var activePlayableMindMapNodeID: UUID {
        TeleprompterStructureConverter.activeMindMapNodeID(
            forCharIndex: activeCharIndex,
            in: mindMapRoot,
            totalScriptChars: script.count
        )
    }

    // MARK: Mode Switching & Bidirectional Structure Sync

    func switchMode(to target: TeleprompterDisplayMode, regenerateFromScript: Bool = false) {
        if regenerateFromScript {
            syncStructuresFromScript()
        } else if target == .structured, outlineSections.isEmpty {
            outlineSections = TeleprompterStructureConverter.parseOutline(from: script)
        } else if target == .mindMap, mindMapRoot.children.isEmpty {
            mindMapRoot = TeleprompterStructureConverter.parseMindMap(from: script)
        }
        displayMode = target
    }

    func syncStructuresFromScript() {
        outlineSections = TeleprompterStructureConverter.parseOutline(from: script)
        mindMapRoot = TeleprompterStructureConverter.parseMindMap(from: script, fallbackTitle: mindMapRoot.title.isEmpty ? nil : nil)
    }

    func applyOutlineToScript() {
        pushSnapshot(label: "应用结构化卡片")
        let rendered = TeleprompterStructureConverter.renderScript(from: outlineSections)
        script = rendered
        outlineSections = TeleprompterStructureConverter.parseOutline(from: rendered)
        mindMapRoot = TeleprompterStructureConverter.parseMindMap(from: rendered)
        statusNote = appLocalized("已将结构化提纲同步至逐字稿与思维导图")
    }

    func applyMindMapToScript() {
        pushSnapshot(label: "应用思维导图")
        let rendered = TeleprompterStructureConverter.renderScript(from: mindMapRoot)
        script = rendered
        outlineSections = TeleprompterStructureConverter.parseOutline(from: rendered)
        statusNote = appLocalized("已由思维导图同步生成结构化提纲与提词稿")
    }

    func importFromMemo() {
        let memo = RecorderMemoController.shared.store.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !memo.isEmpty else {
            statusNote = appLocalized("备忘录当前为空")
            return
        }
        pushSnapshot(label: "导入备忘录")
        script = memo
        syncStructuresFromScript()
        activeCharIndex = 0
        statusNote = appLocalized("已从备忘录导入并生成提纲与导图")
    }

    func exportToMemo() {
        RecorderMemoController.shared.store.text = script
        RecorderMemoController.shared.store.save()
        statusNote = appLocalized("已同步保存至录制备忘录")
    }

    // MARK: Quick Script Helpers

    func appendSnippet(_ snippet: String) {
        pushSnapshot(label: "快捷插入")
        if script.hasSuffix("\n") || script.isEmpty {
            script += snippet
        } else {
            script += "\n" + snippet
        }
        syncStructuresFromScript()
    }

    func clearScript() {
        guard !script.isEmpty else { return }
        pushSnapshot(label: "清空文稿")
        script = ""
        activeCharIndex = 0
        outlineSections = [
            TeleprompterOutlineSection(badge: "第 1 段", title: appLocalized("输入核心观点"), bullets: [])
        ]
        mindMapRoot = TeleprompterMindMapNode(title: appLocalized("核心主题"), children: [])
        statusNote = appLocalized("已清空（点上方「撤回」可随时恢复）")
    }

    func pasteFromClipboard() {
        guard let pasted = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pasted.isEmpty else { return }
        pushSnapshot(label: "粘贴文稿")
        script = pasted
        activeCharIndex = 0
        syncStructuresFromScript()
        statusNote = appLocalized("已粘贴并自动同步提纲与导图")
    }

    // MARK: Mind-Map Interactive Node Editing

    func updateMindMapNode(id: UUID, title: String, cue: String?) {
        func mutate(_ node: inout TeleprompterMindMapNode) -> Bool {
            if node.id == id {
                node.title = title
                let cleanCue = cue?.trimmingCharacters(in: .whitespacesAndNewlines)
                node.cue = (cleanCue?.isEmpty == false) ? cleanCue : nil
                return true
            }
            for i in node.children.indices {
                if mutate(&node.children[i]) { return true }
            }
            return false
        }
        var copy = mindMapRoot
        if mutate(&copy) {
            mindMapRoot = copy
        }
    }

    func addMindMapChild(parentID: UUID) {
        pushSnapshot(label: "新增子节点")
        let newNode = TeleprompterMindMapNode(title: appLocalized("新关键词"))
        func mutate(_ node: inout TeleprompterMindMapNode) -> Bool {
            if node.id == parentID {
                node.isCollapsed = false
                node.children.append(newNode)
                return true
            }
            for i in node.children.indices {
                if mutate(&node.children[i]) { return true }
            }
            return false
        }
        var copy = mindMapRoot
        if mutate(&copy) {
            mindMapRoot = copy
            selectedMindMapNodeID = newNode.id
        }
    }

    func addMindMapSibling(near nodeID: UUID) {
        if nodeID == mindMapRoot.id {
            addMindMapChild(parentID: mindMapRoot.id)
            return
        }
        pushSnapshot(label: "新增同级分支")
        let newNode = TeleprompterMindMapNode(title: appLocalized("新分支要点"))
        func mutate(_ parent: inout TeleprompterMindMapNode) -> Bool {
            if let idx = parent.children.firstIndex(where: { $0.id == nodeID }) {
                parent.children.insert(newNode, at: idx + 1)
                return true
            }
            for i in parent.children.indices {
                if mutate(&parent.children[i]) { return true }
            }
            return false
        }
        var copy = mindMapRoot
        if mutate(&copy) {
            mindMapRoot = copy
            selectedMindMapNodeID = newNode.id
        }
    }

    func deleteMindMapNode(id: UUID) {
        guard id != mindMapRoot.id else { return }
        pushSnapshot(label: "删除导图节点")
        func mutate(_ parent: inout TeleprompterMindMapNode) -> Bool {
            if let idx = parent.children.firstIndex(where: { $0.id == id }) {
                parent.children.remove(at: idx)
                return true
            }
            for i in parent.children.indices {
                if mutate(&parent.children[i]) { return true }
            }
            return false
        }
        var copy = mindMapRoot
        if mutate(&copy) {
            mindMapRoot = copy
            if selectedMindMapNodeID == id { selectedMindMapNodeID = nil }
        }
    }

    func toggleMindMapCollapse(id: UUID) {
        func mutate(_ node: inout TeleprompterMindMapNode) -> Bool {
            if node.id == id {
                node.isCollapsed.toggle()
                return true
            }
            for i in node.children.indices {
                if mutate(&node.children[i]) { return true }
            }
            return false
        }
        var copy = mindMapRoot
        if mutate(&copy) {
            mindMapRoot = copy
        }
    }

    func findMindMapNode(id: UUID) -> TeleprompterMindMapNode? {
        func search(_ node: TeleprompterMindMapNode) -> TeleprompterMindMapNode? {
            if node.id == id { return node }
            for child in node.children {
                if let hit = search(child) { return hit }
            }
            return nil
        }
        return search(mindMapRoot)
    }

    // MARK: 1-Click AI Rewriting & Generation

    func triggerAI(_ action: TeleprompterAIAction) {
        guard !isAIRunning else { return }
        let input = script.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .expandFromTopic = action {
            // Topic expansion works even if current script is empty
        } else if input.isEmpty {
            statusNote = appLocalized("请先输入或粘贴需要处理的文稿内容")
            return
        }

        isAIRunning = true
        showMissingKeyBanner = false
        statusNote = String(format: appLocalized("正在执行「%@」…"), action.displayTitle)
        let currentScript = script

        aiTask?.cancel()
        aiTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isAIRunning = false }
            do {
                let output = try await TeleprompterAIService.transform(script: currentScript, action: action)
                try Task.checkCancellation()
                self.pushSnapshot(label: action.displayTitle)
                self.script = output.script
                self.outlineSections = output.sections
                self.mindMapRoot = output.mindMap
                self.displayMode = output.preferredMode
                self.activeCharIndex = 0
                self.showMissingKeyBanner = output.usedLocalFallback
                self.statusNote = output.statusSummary
                self.flushPersist()
            } catch is CancellationError {
                self.statusNote = appLocalized("已取消 AI 处理")
            } catch {
                self.statusNote = error.localizedDescription
            }
        }
    }

    func cancelAI() {
        aiTask?.cancel()
        aiTask = nil
        isAIRunning = false
    }

    // MARK: Stepping, Voice Recognition & Smooth Cruise Playback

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

    func stepProgress(forward: Bool) {
        switch displayMode {
        case .verbatim:
            let step = 36
            if forward {
                activeCharIndex = min(script.count, activeCharIndex + step)
            } else {
                activeCharIndex = max(0, activeCharIndex - step)
            }
        case .structured:
            guard !outlineSections.isEmpty else { return }
            let cur = activeSectionIndex
            let next = forward ? min(outlineSections.count - 1, cur + 1) : max(0, cur - 1)
            activeCharIndex = outlineSections[next].charRangeStart
        case .mindMap:
            let flat = TeleprompterStructureConverter.flattenedPlayableNodes(root: mindMapRoot, totalScriptChars: script.count)
            guard !flat.isEmpty else { return }
            let currentID = activePlayableMindMapNodeID
            let idx = flat.firstIndex(where: { $0.id == currentID }) ?? 0
            let next = forward ? min(flat.count - 1, idx + 1) : max(0, idx - 1)
            activeCharIndex = flat[next].approxCharOffset
        }
    }

    func jumpToMindMapNode(_ nodeID: UUID) {
        selectedMindMapNodeID = nodeID
        let flat = TeleprompterStructureConverter.flattenedPlayableNodes(root: mindMapRoot, totalScriptChars: script.count)
        if let hit = flat.first(where: { $0.id == nodeID }) {
            activeCharIndex = hit.approxCharOffset
        }
    }

    func startTracking() {
        stopTracking()
        isPlaying = true
        if activeCharIndex >= max(1, script.count - 2) {
            activeCharIndex = 0
        }
        if voiceSyncEnabled {
            startVoiceRecognitionOrFallback()
        } else {
            statusNote = appLocalized("匀速滚屏中 · 空格可随时暂停")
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
    }

    private func startVoiceRecognitionOrFallback() {
        let auth = SFSpeechRecognizer.authorizationStatus()
        if auth == .notDetermined {
            Self.requestSpeechAuthorization { [weak self] granted in
                Task { @MainActor [weak self] in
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
            statusNote = appLocalized("语音跟读未授权，已自动切换匀速滚屏")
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
        Self.installAudioTap(on: inputNode, format: format, request: request)
        do {
            engine.prepare()
            try engine.start()
            self.audioEngine = engine
            self.recognitionRequest = request
            self.voiceTrackingActive = true
            self.statusNote = appLocalized("AI 语音实时跟读中 · 请自然看上方镜头，脱稿即兴发挥会自动等你")

            recognitionTask = Self.startRecognitionTask(
                recognizer: recognizer,
                request: request,
                onTranscriptTail: { [weak self] tail in
                    Task { @MainActor [weak self] in
                        guard let self, self.isPlaying else { return }
                        self.activeCharIndex = TeleprompterScriptMatcher.advanceCursor(
                            script: self.script,
                            currentIndex: self.activeCharIndex,
                            spokenTail: tail
                        )
                    }
                },
                onError: { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, self.isPlaying else { return }
                        self.voiceTrackingActive = false
                        self.startCruiseTimer()
                    }
                }
            )
        } catch {
            inputNode.removeTap(onBus: 0)
            engine.stop()
            startCruiseTimer()
        }
    }

    /// Objective-C callbacks below are invoked on background TCC / CoreAudio / Speech queues.
    /// Declaring them `nonisolated static` ensures Swift 6 does not synthesize `@MainActor`
    /// isolation assertions (`_swift_task_checkIsolatedSwift`) inside the Obj-C blocks.
    nonisolated private static func requestSpeechAuthorization(
        _ completion: @escaping @Sendable (SFSpeechRecognizerAuthorizationStatus) -> Void
    ) {
        SFSpeechRecognizer.requestAuthorization { status in
            completion(status)
        }
    }

    nonisolated private static func installAudioTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        request: SFSpeechAudioBufferRecognitionRequest
    ) {
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }

    nonisolated private static func startRecognitionTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        onTranscriptTail: @escaping @Sendable (String) -> Void,
        onError: @escaping @Sendable () -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            if let result {
                let tail = String(result.bestTranscription.formattedString.suffix(20))
                onTranscriptTail(tail)
            }
            if error != nil {
                onError()
            }
        }
    }

    private func startCruiseTimer() {
        cruiseTimer?.invalidate()
        cruiseTimer = Timer.scheduledTimer(withTimeInterval: 0.24, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                let step = max(1, Int((self.cruisePixelsPerSecond / 22.0).rounded()))
                let total = self.script.count
                if self.activeCharIndex < total {
                    self.activeCharIndex = min(total, self.activeCharIndex + step)
                } else {
                    self.stopTracking()
                }
            }
        }
    }
}

// MARK: - Key-Capable Capture-Invisible Panel & Window Controller

private final class TeleprompterFloatingPanel: NSPanel {
    var onEscapeOrClose: (() -> Void)?
    var onStepForward: (() -> Void)?
    var onStepBackward: (() -> Void)?
    var onTogglePlay: (() -> Void)?

    // Borderless NSPanel defaults `canBecomeKey` to false, which breaks NSTextView/IME/⌘V!
    // Returning `true` paired with `becomesKeyOnlyIfNeeded = true` lets text fields edit
    // smoothly with full Chinese IME & shortcuts while non-text buttons never steal app focus!
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        if firstResponder is NSTextView {
            makeFirstResponder(nil)
            return
        }
        onEscapeOrClose?()
    }

    override func keyDown(with event: NSEvent) {
        if firstResponder is NSTextView {
            super.keyDown(with: event)
            return
        }
        switch Int(event.keyCode) {
        case 49: // Space
            onTogglePlay?()
        case 125, 124: // Down / Right
            onStepForward?()
        case 126, 123: // Up / Left
            onStepBackward?()
        default:
            super.keyDown(with: event)
        }
    }
}

@MainActor
final class NotchTeleprompterController: NSObject, ObservableObject {
    static let shared = NotchTeleprompterController()

    @Published private(set) var isVisible = false
    let store = NotchTeleprompterStore()
    private var panel: NSPanel?

    static let compactDefaultSize = NSSize(width: 540, height: 188)
    static let studioDefaultSize = NSSize(width: 680, height: 470)

    func toggle(on screen: NSScreen? = NSScreen.main, openInStudio: Bool = false) {
        if isVisible {
            hide()
        } else {
            show(on: screen, openInStudio: openInStudio)
        }
    }

    func show(on preferredScreen: NSScreen? = NSScreen.main, openInStudio: Bool = false) {
        let targetScreen = preferredScreen ?? panel?.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen = targetScreen else { return }
        if openInStudio {
            store.isStudioExpanded = true
        }
        let panel = self.panel ?? makePanel()
        applyPostureFrame(on: screen, animated: false)
        panel.level = .statusBar
        panel.sharingType = .none
        panel.orderFrontRegardless()
        if store.isStudioExpanded {
            panel.makeKey()
        }
        isVisible = true
    }

    func setStudioExpanded(_ expanded: Bool) {
        guard store.isStudioExpanded != expanded else { return }
        if expanded {
            store.stopTracking()
            store.syncStructuresFromScript()
        } else {
            store.flushPersist()
            panel?.makeFirstResponder(nil)
        }
        store.isStudioExpanded = expanded
        if let screen = panel?.screen ?? NSScreen.main ?? NSScreen.screens.first {
            applyPostureFrame(on: screen, animated: true)
        }
        if expanded {
            panel?.makeKey()
        }
    }

    func snapToCameraLens(animated: Bool = true) {
        guard let screen = panel?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        if store.isStudioExpanded {
            store.isStudioExpanded = false
        }
        applyPostureFrame(on: screen, animated: animated)
    }

    /// Called when SREC transitions phases: if the creator prepared their script in Studio mode
    /// during `.setup`, hitting Record automatically tucks the teleprompter up under the camera lens!
    func handlePhaseTransition(to phase: AppPhase) {
        guard isVisible, phase == .recording, store.autoSnapOnRecord else { return }
        if store.isStudioExpanded {
            setStudioExpanded(false)
        }
    }

    func hide() {
        guard isVisible else { return }
        store.stopTracking()
        store.flushPersist()
        panel?.orderOut(nil)
        isVisible = false
    }

    func shutdown() {
        hide()
        store.cancelAI()
        panel?.close()
        panel = nil
    }

    private func applyPostureFrame(on screen: NSScreen, animated: Bool) {
        guard let panel else { return }
        let targetSize = store.isStudioExpanded ? Self.studioDefaultSize : Self.compactDefaultSize
        panel.contentMinSize = store.isStudioExpanded ? NSSize(width: 540, height: 370) : NSSize(width: 360, height: 128)
        panel.contentMaxSize = NSSize(width: min(1140, screen.visibleFrame.width - 20), height: min(860, screen.visibleFrame.height - 20))

        let width = min(targetSize.width, screen.visibleFrame.width - 24)
        let height = min(targetSize.height, screen.visibleFrame.height - 24)
        let originX = screen.frame.midX - width / 2
        // Anchor directly below the top camera notch so the speaker's eyes look straight into the lens!
        let originY = screen.visibleFrame.maxY - height - (store.isStudioExpanded ? 14 : 3)
        let rect = NSRect(x: originX, y: originY, width: width, height: height)
        panel.setFrame(rect, display: true, animate: animated)
    }

    private func makePanel() -> NSPanel {
        let p = TeleprompterFloatingPanel(
            contentRect: NSRect(origin: .zero, size: Self.compactDefaultSize),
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
        p.isMovableByWindowBackground = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // CRITICAL PRIVACY & UX GUARANTEE: `.none` instructs macOS WindowServer to omit this
        // window from ALL screen / display / area captures (0 pixels in output video!).
        p.sharingType = .none
        p.identifier = NSUserInterfaceItemIdentifier("srec.notch.teleprompter")
        p.onEscapeOrClose = { [weak self] in
            guard let self else { return }
            if self.store.isStudioExpanded {
                self.setStudioExpanded(false)
            } else {
                self.hide()
            }
        }
        p.onTogglePlay = { [weak self] in self?.store.togglePlay() }
        p.onStepForward = { [weak self] in self?.store.stepProgress(forward: true) }
        p.onStepBackward = { [weak self] in self?.store.stepProgress(forward: false) }

        p.contentViewController = NSHostingController(
            rootView: NotchTeleprompterRootView(
                store: store,
                onToggleStudio: { [weak self] expanded in self?.setStudioExpanded(expanded) },
                onSnapToLens: { [weak self] in self?.snapToCameraLens() },
                onOpenAISettings: { promptKey in
                    AppSettingsWindowController.shared.openAIConfiguration(openAPIKeySheet: promptKey)
                },
                onClose: { [weak self] in self?.hide() }
            )
        )
        self.panel = p
        return p
    }
}

// MARK: - Root Teleprompter View (Minimalist Zen Lens HUD + Calm Obsidian Studio)

private struct NotchTeleprompterRootView: View {
    @ObservedObject var store: NotchTeleprompterStore
    @ObservedObject private var chatModel = AgentChatModel.shared
    let onToggleStudio: (Bool) -> Void
    let onSnapToLens: () -> Void
    let onOpenAISettings: (Bool) -> Void
    let onClose: () -> Void

    @State private var showTopicGenerator = false
    @State private var topicPrompt = ""
    @State private var targetTopicSeconds = 60
    @State private var isHoveringWindow = false
    @State private var showAppearancePopover = false
    @State private var isScrubbingOpacity = false

    private var activeBackend: TeleprompterActiveBackend {
        let _ = chatModel.provider
        let _ = chatModel.codexModel
        let _ = chatModel.claudeModel
        let _ = chatModel.otherModel
        let _ = chatModel.apiBaseURL
        let _ = chatModel.apiModel
        return TeleprompterAIService.resolveActiveBackend(chat: chatModel)
    }

    /// In compact Minimalist Zen mode, all chrome hides completely when the pointer leaves!
    private var showsCompactChrome: Bool {
        !store.isMinimalistMode || isHoveringWindow || showAppearancePopover || isScrubbingOpacity
    }

    var body: some View {
        Group {
            if store.isStudioExpanded {
                studioLayout
            } else {
                compactZenLayout
            }
        }
        .background {
            RoundedRectangle(cornerRadius: store.isStudioExpanded ? 18 : 22, style: .continuous)
                .fill(Color(red: 0.06, green: 0.065, blue: 0.075).opacity(store.backgroundOpacity))
                .overlay(
                    RoundedRectangle(cornerRadius: store.isStudioExpanded ? 18 : 22, style: .continuous)
                        .strokeBorder(
                            Color.white.opacity(
                                store.isStudioExpanded
                                    ? 0.14
                                    : (showsCompactChrome ? 0.16 : 0.06)
                            ),
                            lineWidth: 0.85
                        )
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: store.isStudioExpanded ? 18 : 22, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if store.isStudioExpanded || showsCompactChrome {
                TeleprompterWindowDragHandle(resizes: true)
                    .frame(width: 16, height: 16)
            }
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.18)) {
                isHoveringWindow = hovering
            }
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: - 1. Minimalist Zen Lens Layout (Zero Chrome at Rest, Floating Controls on Hover)

    private var compactZenLayout: some View {
        ZStack {
            // Entire background is draggable when not clicking text/controls
            TeleprompterWindowDragHandle(resizes: false)

            // Main Reading Canvas (fills full height cleanly in Minimalist Zen state!)
            compactReadingViewport
                .scaleEffect(x: store.isMirrored ? -1 : 1, y: 1)
                .padding(.top, showsCompactChrome ? 36 : 12)
                .padding(.bottom, showsCompactChrome ? 38 : 8)

            // Whisper-quiet top lens eye-anchor dot when chrome is hidden
            if !showsCompactChrome {
                VStack(spacing: 0) {
                    Circle()
                        .fill(store.voiceTrackingActive
                              ? Color(red: 0.32, green: 0.90, blue: 0.64)
                              : Color.white.opacity(0.28))
                        .frame(width: 4.5, height: 4.5)
                        .padding(.top, 6)
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            // Hover Top Bar + Floating Bottom Capsule
            VStack(spacing: 0) {
                compactHoverTopBar
                Spacer(minLength: 0)
                compactHoverBottomCapsule
                    .padding(.bottom, 7)
            }
            .opacity(showsCompactChrome ? 1 : 0)
            .allowsHitTesting(showsCompactChrome)
        }
    }

    private var compactHoverTopBar: some View {
        ZStack {
            TeleprompterWindowDragHandle(resizes: false)

            HStack(spacing: 8) {
                Button {
                    onToggleStudio(true)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(appLocalized("改稿"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(appLocalized("展开备稿工作台：编辑台词、卡片提纲、思维导图或 AI 润色"))

                Spacer(minLength: 4)

                modeSegmentCapsule(compact: true)

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    opacityScrubAndSettingsButton
                    closeCircleButton
                }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 36)
    }

    private var compactHoverBottomCapsule: some View {
        HStack(spacing: 6) {
            Button {
                store.resetToTop()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.76))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(appLocalized("回到开头"))

            Button {
                store.togglePlay()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 9.5, weight: .bold))
                    Text(store.isPlaying ? appLocalized("暂停") : appLocalized("开始提词"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 11)
                .padding(.vertical, 4.5)
                .background(Color.white.opacity(0.94), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(appLocalized("开始 / 暂停滚词（空格键）"))

            Button {
                store.voiceSyncEnabled.toggle()
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: store.voiceSyncEnabled ? "waveform" : "timer")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(store.voiceSyncEnabled ? appLocalized("语音跟读") : appLocalized("匀速"))
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(store.voiceSyncEnabled ? Color(red: 0.42, green: 0.94, blue: 0.72) : .white.opacity(0.75))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
            .help(appLocalized("点击切换「智能语音跟读」或「匀速自动滚屏」"))

            Text("\(store.progressPercentage)%")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.45))
                .padding(.trailing, 4)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.48))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
        )
    }

    // MARK: - Shared Clean Mode Switcher & Tactile Opacity Scrubber + Appearance Popover

    private func modeSegmentCapsule(compact: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(TeleprompterDisplayMode.allCases) { mode in
                let active = store.displayMode == mode
                let shortTitle: String = {
                    switch mode {
                    case .verbatim: return compact ? appLocalized("逐字") : appLocalized("逐字稿")
                    case .structured: return compact ? appLocalized("提纲") : appLocalized("提纲卡片")
                    case .mindMap: return compact ? appLocalized("导图") : appLocalized("思维导图")
                    }
                }()
                Button {
                    store.switchMode(to: mode)
                } label: {
                    Text(shortTitle)
                        .font(.system(size: compact ? 11 : 11.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.black : Color.white.opacity(0.74))
                        .padding(.horizontal, compact ? 9 : 11)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule()
                                .fill(active ? Color.white.opacity(0.93) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .help(mode.subtitle)
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.08), in: Capsule())
    }

    /// Tactile Dual-Action Opacity Pill:
    /// - Drag horizontally right on `◐ 72%` to scrub background opacity smoothly (10%–96%)!
    /// - Click once to open the clean Appearance & Scroll Settings popover!
    private var opacityScrubAndSettingsButton: some View {
        TeleprompterOpacityScrubPill(
            opacity: $store.backgroundOpacity,
            isScrubbing: $isScrubbingOpacity,
            onTap: { showAppearancePopover.toggle() }
        )
        .popover(isPresented: $showAppearancePopover, arrowEdge: .bottom) {
            appearancePopoverContent
        }
    }

    private var appearancePopoverContent: some View {
        VStack(alignment: .leading, spacing: 13) {
            // 1. Opacity Slider + 3 Instant Presets
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(appLocalized("背景透明度"))
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text("\(Int((store.backgroundOpacity * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $store.backgroundOpacity, in: 0.10...0.96)
                    .controlSize(.small)
                HStack(spacing: 6) {
                    opacityPresetChip("通透悬浮", value: 0.22)
                    opacityPresetChip("柔和毛玻璃", value: 0.68)
                    opacityPresetChip("深邃专注", value: 0.92)
                }
            }

            Divider()

            // 2. Font Size Slider
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(appLocalized("提词字号"))
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text("\(Int(store.fontSize)) pt")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Text("A").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    Slider(value: $store.fontSize, in: 16...38, step: 1)
                        .controlSize(.small)
                    Text("A").font(.system(size: 15, weight: .semibold))
                }
            }

            Divider()

            // 3. Scroll Speed (when in uniform cruise mode) & Minimalist / Mirror Toggles
            VStack(alignment: .leading, spacing: 8) {
                Toggle(appLocalized("极简模式（鼠标移开自动隐去按钮）"), isOn: $store.isMinimalistMode)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 12))

                Toggle(appLocalized("智能语音跟读（开口自动滚词）"), isOn: $store.voiceSyncEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 12))

                if !store.voiceSyncEnabled {
                    HStack(spacing: 8) {
                        Text(appLocalized("匀速滚屏"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Slider(value: $store.cruisePixelsPerSecond, in: 12...90)
                            .controlSize(.small)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        store.isMirrored.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.left.and.right")
                                .font(.system(size: 10.5))
                            Text(appLocalized(store.isMirrored ? "已开启镜像" : "水平镜像"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(store.isMirrored ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)

                    Button {
                        showAppearancePopover = false
                        onSnapToLens()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "scope")
                                .font(.system(size: 10.5))
                            Text(appLocalized("贴回镜头正下"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(width: 264)
    }

    private func opacityPresetChip(_ title: String, value: Double) -> some View {
        let active = abs(store.backgroundOpacity - value) < 0.06
        return Button {
            withAnimation(.easeOut(duration: 0.15)) {
                store.backgroundOpacity = value
            }
        } label: {
            Text(appLocalized(title))
                .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(active ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private var closeCircleButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: 24, height: 24)
                .background(Color.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .help(appLocalized("隐藏隐形提词器（Esc）"))
    }

    // MARK: - Compact Reading Viewport (Clean Subtle Eye-Line Focus Band)

    @ViewBuilder
    private var compactReadingViewport: some View {
        ZStack(alignment: .top) {
            // Subtle soft focus band right beneath the camera lens (no loud green border!)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.045))
                .frame(height: 58)
                .padding(.horizontal, 12)
                .padding(.top, 2)
                .allowsHitTesting(false)

            switch store.displayMode {
            case .verbatim:
                TeleprompterVerbatimCompactView(store: store)
            case .structured:
                TeleprompterStructuredCompactView(store: store)
            case .mindMap:
                TeleprompterMindMapCanvasView(store: store, isEditable: false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 2. Calm Obsidian Script Studio (Clean Editing + Monochrome AI Bar)

    private var studioLayout: some View {
        VStack(spacing: 0) {
            // Studio Header
            ZStack {
                TeleprompterWindowDragHandle(resizes: false)

                HStack(spacing: 10) {
                    Button {
                        onToggleStudio(false)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .bold))
                            Text(appLocalized("极简提词"))
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(Color.white.opacity(0.09), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(appLocalized("收起编辑台，回到镜头正下方的极简提词窗"))

                    Spacer()

                    modeSegmentCapsule(compact: false)

                    Spacer()

                    HStack(spacing: 6) {
                        opacityScrubAndSettingsButton
                        closeCircleButton
                    }
                }
                .padding(.horizontal, 14)
            }
            .frame(height: 44)

            Divider().overlay(Color.white.opacity(0.07))

            studioToolbarSection

            Divider().overlay(Color.white.opacity(0.07))

            studioMainEditorArea

            Divider().overlay(Color.white.opacity(0.07))

            studioBottomActionBar
        }
    }

    private var studioToolbarSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                aiActionPill(
                    title: appLocalized("口语化"),
                    icon: "sparkles",
                    help: appLocalized("去掉书面腔，改成像跟朋友聊天一样的大白话短句，并自动标出重点词与换气停顿")
                ) {
                    store.triggerAI(.colloquial)
                }

                aiActionPill(
                    title: appLocalized("提提纲"),
                    icon: "list.bullet.indent",
                    help: appLocalized("提炼成结构化段落卡片，扫一眼标题就能自然串讲")
                ) {
                    store.triggerAI(.structured)
                }

                aiActionPill(
                    title: appLocalized("转导图"),
                    icon: "point.3.connected.trianglepath.dotted",
                    help: appLocalized("拆解为三层关键词脑图，彻底告别念稿感")
                ) {
                    store.triggerAI(.mindMap)
                }

                aiActionPill(
                    title: appLocalized("缩时长"),
                    icon: "scissors",
                    help: appLocalized("精简重复铺垫，保留高密度干货")
                ) {
                    store.triggerAI(.condense)
                }

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showTopicGenerator.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(appLocalized("AI 写稿"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(showTopicGenerator ? .black : .white.opacity(0.84))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule().fill(showTopicGenerator ? Color.white.opacity(0.92) : Color.white.opacity(0.07))
                    )
                }
                .buttonStyle(.plain)

                if !store.historyStack.isEmpty {
                    Button {
                        store.restorePreviousSnapshot()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 10, weight: .semibold))
                            Text(appLocalized("撤回"))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.78))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4.5)
                        .background(Color.white.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(appLocalized("还原上一次修改前的文稿"))
                }

                Spacer(minLength: 4)

                Button {
                    onOpenAISettings(false)
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(activeBackend.isReady ? Color(red: 0.34, green: 0.88, blue: 0.62) : Color.orange)
                            .frame(width: 5.5, height: 5.5)
                        Text(activeBackend.badgeTitle)
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white.opacity(0.58))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.05), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(appLocalized("直接共用 SREC 默认 AI 模型（点击可切换）"))
            }

            if showTopicGenerator {
                HStack(spacing: 8) {
                    TextField(appLocalized("输入一句话主题，例如：用 1 分钟介绍产品三大亮点…"), text: $topicPrompt)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white)
                        .onSubmit {
                            guard !topicPrompt.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                            store.triggerAI(.expandFromTopic(topic: topicPrompt, durationSeconds: targetTopicSeconds))
                        }

                    Picker("", selection: $targetTopicSeconds) {
                        Text("30秒").tag(30)
                        Text("1分钟").tag(60)
                        Text("3分钟").tag(180)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 144)

                    Button {
                        guard !topicPrompt.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                        store.triggerAI(.expandFromTopic(topic: topicPrompt, durationSeconds: targetTopicSeconds))
                    } label: {
                        Text(appLocalized("生成"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 4.5)
                            .background(Color.white.opacity(0.92), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(topicPrompt.trimmingCharacters(in: .whitespaces).isEmpty || store.isAIRunning)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            if store.isAIRunning || !store.statusNote.isEmpty {
                HStack(spacing: 6) {
                    if store.isAIRunning {
                        ProgressView().controlSize(.mini)
                    } else {
                        Circle()
                            .fill(store.showMissingKeyBanner ? Color.orange : Color(red: 0.36, green: 0.90, blue: 0.64))
                            .frame(width: 5.5, height: 5.5)
                    }
                    Text(store.statusNote)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                    Spacer()
                    if store.showMissingKeyBanner {
                        Button(appLocalized("前往 AI 设置 ↗")) {
                            onOpenAISettings(false)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.orange)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func aiActionPill(
        title: String,
        icon: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(Color.white.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(store.isAIRunning)
        .opacity(store.isAIRunning ? 0.45 : 1)
        .help(help)
    }

    // MARK: Studio Main Editor Area (Clean Per-Mode Direct Editing)

    @ViewBuilder
    private var studioMainEditorArea: some View {
        switch store.displayMode {
        case .verbatim:
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    TeleprompterScriptTextView(
                        text: $store.script,
                        fontSize: max(15, min(store.fontSize, 24))
                    )
                    if store.script.isEmpty {
                        Text(appLocalized("直接输入或点右下角「粘贴文稿」…\n顶部可随时一键切换为「提纲卡片」或「思维导图」，也可点「口语化」自动顺稿。"))
                            .font(.system(size: 14))
                            .lineSpacing(6)
                            .foregroundStyle(.white.opacity(0.28))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 6) {
                    quickInsertButton("+ 动作提示") {
                        store.appendSnippet("[👉 切换演示画面]")
                    }
                    quickInsertButton("+ 重点词") {
                        store.appendSnippet("**重点内容**")
                    }
                    quickInsertButton("+ 换气停顿") {
                        if !store.script.hasSuffix(" ") { store.script += " " }
                        store.script += "/ "
                    }

                    Spacer()

                    Button(appLocalized("粘贴文稿")) {
                        store.pasteFromClipboard()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                    if !store.script.isEmpty {
                        Button(appLocalized("清空")) {
                            store.clearScript()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.46))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.02))
            }

        case .structured:
            TeleprompterStructuredStudioEditor(store: store)

        case .mindMap:
            TeleprompterMindMapStudioEditor(store: store)
        }
    }

    private func quickInsertButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(appLocalized(label))
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.white.opacity(0.62))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var studioBottomActionBar: some View {
        HStack(spacing: 12) {
            Text(String(format: appLocalized("%d 字 · 预计 %@"), store.spokenCharacterCount, store.estimatedDurationString))
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(.white.opacity(0.50))

            Toggle(appLocalized("开拍自动收起至镜头下"), isOn: $store.autoSnapOnRecord)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.58))

            Spacer()

            Button {
                onToggleStudio(false)
                store.startTracking()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text(appLocalized("贴回镜头 · 开始提词"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.94), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Color.black.opacity(0.18))
    }
}

/// Tactile opacity scrubber + popover button: drag left/right to scrub glass
/// opacity immediately (10%–96%), or click once to open full display settings!
private struct TeleprompterOpacityScrubPill: View {
    @Binding var opacity: Double
    @Binding var isScrubbing: Bool
    let onTap: () -> Void
    @State private var dragStartOpacity: Double?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 10, weight: .medium))
            Text("\(Int((opacity * 100).rounded()))%")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
        }
        .foregroundStyle(.white.opacity(0.84))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.white.opacity(isScrubbing ? 0.18 : 0.09), in: Capsule())
        .contentShape(Capsule())
        .help(appLocalized("左右拖动直接调节背景透明度 · 点击展开字号与极简设置"))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if abs(value.translation.width) > 3 {
                        if dragStartOpacity == nil {
                            dragStartOpacity = opacity
                            isScrubbing = true
                        }
                        if let base = dragStartOpacity {
                            opacity = min(max(base + Double(value.translation.width) / 170.0, 0.10), 0.96)
                        }
                    }
                }
                .onEnded { value in
                    defer {
                        dragStartOpacity = nil
                        isScrubbing = false
                    }
                    if abs(value.translation.width) <= 3 && abs(value.translation.height) <= 3 {
                        onTap()
                    }
                }
        )
    }
}

// MARK: - 1. Verbatim Rich Teleprompter View (Eye-Line Sweet Spot + Stage Badges)

private struct TeleprompterVerbatimCompactView: View {
    @ObservedObject var store: NotchTeleprompterStore

    private struct LineItem: Identifiable {
        let id: Int
        let startChar: Int
        let endChar: Int
        let rawLine: String
    }

    private var lines: [LineItem] {
        let rawLines = store.script.components(separatedBy: .newlines)
        var offset = 0
        var items: [LineItem] = []
        for (idx, line) in rawLines.enumerated() {
            let start = offset
            let end = offset + line.count
            offset = end + 1
            if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                items.append(LineItem(id: idx, startChar: start, endChar: end, rawLine: line))
            }
        }
        return items
    }

    private var activeLineID: Int? {
        let cursor = store.activeCharIndex
        if let current = lines.first(where: { cursor >= $0.startChar && cursor <= $0.endChar }) {
            return current.id
        }
        return lines.last(where: { $0.startChar <= cursor })?.id ?? lines.first?.id
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(lines) { line in
                        verbatimLineView(line)
                            .id(line.id)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                store.activeCharIndex = line.startChar
                            }
                    }
                    // Bottom breathing room so even the final sentence can scroll up into the top camera eye-line band!
                    Color.clear.frame(height: 120)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
            }
            .onChange(of: activeLineID) { _, newID in
                guard let newID else { return }
                withAnimation(.easeOut(duration: 0.22)) {
                    // Anchor at y: 0.14 keeps the active line locked right inside the top camera eye-line band!
                    proxy.scrollTo(newID, anchor: UnitPoint(x: 0.5, y: 0.14))
                }
            }
        }
    }

    @ViewBuilder
    private func verbatimLineView(_ line: LineItem) -> some View {
        let tokens = TeleprompterRichTokenizer.tokenize(line.rawLine)
        let stageCues = tokens.compactMap { tok -> String? in
            if case let .stageCue(cue, _) = tok { return cue }
            return nil
        }
        let isPast = store.activeCharIndex > line.endChar
        let isCurrent = activeLineID == line.id

        VStack(alignment: .leading, spacing: 5) {
            if !stageCues.isEmpty {
                HStack(spacing: 6) {
                    ForEach(stageCues, id: \.self) { cue in
                        HStack(spacing: 4) {
                            Image(systemName: "cursorarrow.click.2")
                                .font(.system(size: 10, weight: .bold))
                            Text(cue)
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(Color(red: 0.45, green: 0.88, blue: 1.0))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.cyan.opacity(0.16), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.cyan.opacity(0.35), lineWidth: 0.8))
                    }
                }
            }

            let spokenText = buildStyledText(tokens: tokens, lineStart: line.startChar, isPast: isPast, isCurrent: isCurrent)
            if hasSpokenTokens(tokens) {
                spokenText
                    .font(.system(size: CGFloat(store.fontSize), weight: isCurrent ? .semibold : .medium))
                    .lineSpacing(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .opacity(isPast ? 0.42 : 1.0)
    }

    private func hasSpokenTokens(_ tokens: [TeleprompterRichToken]) -> Bool {
        tokens.contains {
            switch $0 {
            case .text, .emphasis: true
            case .stageCue, .breathPause, .newline: false
            }
        }
    }

    private func buildStyledText(
        tokens: [TeleprompterRichToken],
        lineStart: Int,
        isPast: Bool,
        isCurrent: Bool
    ) -> Text {
        var combined = Text("")
        for tok in tokens {
            switch tok {
            case let .text(str, localRange):
                let globalStart = lineStart + localRange.lowerBound
                let globalEnd = lineStart + localRange.upperBound
                if store.activeCharIndex >= globalEnd || isPast {
                    combined = combined + Text(str).foregroundColor(.white.opacity(0.50))
                } else if store.activeCharIndex > globalStart {
                    let rel = min(str.count, max(0, store.activeCharIndex - globalStart))
                    let chars = Array(str)
                    let donePart = String(chars[0..<rel])
                    let activeLen = min(chars.count - rel, 14)
                    let nowPart = String(chars[rel..<(rel + activeLen)])
                    let restPart = String(chars[(rel + activeLen)..<chars.count])
                    combined = combined
                        + Text(donePart).foregroundColor(.white.opacity(0.48))
                        + Text(nowPart).foregroundColor(Color(red: 0.42, green: 0.96, blue: 0.72)).bold()
                        + Text(restPart).foregroundColor(.white.opacity(0.96))
                } else if isCurrent {
                    combined = combined + Text(str).foregroundColor(Color(red: 0.86, green: 0.99, blue: 0.92))
                } else {
                    combined = combined + Text(str).foregroundColor(.white.opacity(0.86))
                }

            case let .emphasis(str, _):
                combined = combined + Text(str)
                    .foregroundColor(Color(red: 1.0, green: 0.82, blue: 0.34))
                    .bold()

            case .breathPause:
                combined = combined + Text(" ⌄ ")
                    .foregroundColor(Color(red: 0.42, green: 0.94, blue: 0.72).opacity(0.75))

            case .stageCue, .newline:
                break
            }
        }
        return combined
    }
}

// MARK: - 2. Structured Outline Cards View (Compact + Studio Editor)

private struct TeleprompterStructuredCompactView: View {
    @ObservedObject var store: NotchTeleprompterStore

    var body: some View {
        let activeIdx = store.activeSectionIndex
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(store.outlineSections.enumerated()), id: \.element.id) { idx, section in
                        let isCurrent = idx == activeIdx
                        let isDone = idx < activeIdx
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text(isDone ? "✓ \(section.badge)" : section.badge)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(isCurrent ? .black : .white.opacity(0.85))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule().fill(
                                            isCurrent
                                                ? Color(red: 0.42, green: 0.94, blue: 0.72)
                                                : Color.white.opacity(0.12)
                                        )
                                    )
                                Text(section.title)
                                    .font(.system(size: CGFloat(max(15, store.fontSize - 3)), weight: .bold))
                                    .foregroundStyle(isCurrent ? .white : .white.opacity(0.82))
                                    .lineLimit(1)
                                Spacer()
                                if let cue = section.screenAction, !cue.isEmpty {
                                    Text("🖥️ \(cue)")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(Color.cyan)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color.cyan.opacity(0.15), in: Capsule())
                                }
                                Text("~\(section.estimatedSeconds)s")
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.45))
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(section.bullets, id: \.self) { bullet in
                                    HStack(alignment: .top, spacing: 6) {
                                        Text("•")
                                            .foregroundStyle(Color(red: 0.42, green: 0.94, blue: 0.72))
                                        Text(bullet.replacingOccurrences(of: "**", with: ""))
                                            .font(.system(size: CGFloat(max(14, store.fontSize - 5)), weight: isCurrent ? .medium : .regular))
                                            .foregroundStyle(.white.opacity(isCurrent ? 0.95 : 0.72))
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isCurrent ? Color.white.opacity(0.10) : Color.white.opacity(0.04))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            isCurrent ? Color(red: 0.42, green: 0.94, blue: 0.72).opacity(0.55) : Color.white.opacity(0.07),
                                            lineWidth: isCurrent ? 1.3 : 0.8
                                        )
                                )
                        )
                        .opacity(isDone ? 0.45 : 1.0)
                        .id(section.id)
                        .onTapGesture {
                            store.activeCharIndex = section.charRangeStart
                        }
                    }
                    Color.clear.frame(height: 95)
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
            }
            .onChange(of: activeIdx) { _, newIdx in
                guard store.outlineSections.indices.contains(newIdx) else { return }
                withAnimation(.easeOut(duration: 0.22)) {
                    proxy.scrollTo(store.outlineSections[newIdx].id, anchor: UnitPoint(x: 0.5, y: 0.08))
                }
            }
        }
    }
}

private struct TeleprompterStructuredStudioEditor: View {
    @ObservedObject var store: NotchTeleprompterStore

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach($store.outlineSections) { $section in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 8) {
                                TextField(appLocalized("阶段标签"), text: $section.badge)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Color(red: 0.42, green: 0.94, blue: 0.72))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .frame(width: 118)
                                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))

                                TextField(appLocalized("本段一句话核心标题"), text: $section.title)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))

                                Button {
                                    store.outlineSections.removeAll { $0.id == section.id }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                                .buttonStyle(.plain)
                                .disabled(store.outlineSections.count <= 1)
                            }

                            HStack(spacing: 6) {
                                Image(systemName: "display")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.cyan)
                                TextField(
                                    appLocalized("可选：录屏画面操作提示（如：切到浏览器演示导出）"),
                                    text: Binding(
                                        get: { section.screenAction ?? "" },
                                        set: { section.screenAction = $0.isEmpty ? nil : $0 }
                                    )
                                )
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.cyan.opacity(0.95))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.cyan.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))

                            TextField(
                                appLocalized("要点提示（多条用回车或分号分隔）"),
                                text: Binding(
                                    get: { section.bullets.joined(separator: "\n") },
                                    set: { raw in
                                        section.bullets = raw.components(separatedBy: .newlines)
                                            .map { $0.trimmingCharacters(in: .whitespaces) }
                                            .filter { !$0.isEmpty }
                                    }
                                ),
                                axis: .vertical
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .lineLimit(2...6)
                            .foregroundStyle(.white.opacity(0.90))
                            .padding(8)
                            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .padding(11)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(14)
            }

            HStack(spacing: 10) {
                Button {
                    store.outlineSections.append(
                        TeleprompterOutlineSection(
                            badge: "📌 新增段落",
                            title: appLocalized("补充核心观点"),
                            bullets: [appLocalized("在这里写下口语提示关键词")]
                        )
                    )
                } label: {
                    Label(appLocalized("新增提纲卡片"), systemImage: "plus.circle.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    store.syncStructuresFromScript()
                } label: {
                    Text(appLocalized("从逐字稿重新提取"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.68))
                }
                .buttonStyle(.plain)

                Button {
                    store.applyOutlineToScript()
                } label: {
                    Label(appLocalized("同步回逐字稿与导图"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.03))
        }
    }
}

// MARK: - 3. Interactive Visual Mind-Map Canvas & Node Studio Editor

private struct MindMapEdgePreferenceKey: PreferenceKey {
    static let defaultValue: [UUID: Anchor<CGRect>] = [:]
    static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct TeleprompterMindMapCanvasView: View {
    @ObservedObject var store: NotchTeleprompterStore
    let isEditable: Bool

    private static let branchPalette: [Color] = [
        Color(red: 0.38, green: 0.94, blue: 0.72),
        Color(red: 0.44, green: 0.78, blue: 1.00),
        Color(red: 0.98, green: 0.76, blue: 0.34),
        Color(red: 0.86, green: 0.58, blue: 1.00),
        Color(red: 1.00, green: 0.56, blue: 0.62)
    ]

    var body: some View {
        let activeNodeID = isEditable
            ? (store.selectedMindMapNodeID ?? store.activePlayableMindMapNodeID)
            : store.activePlayableMindMapNodeID

        ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical], showsIndicators: isEditable) {
                HStack(alignment: .center, spacing: 34) {
                    // Root Theme Capsule
                    mindMapPill(
                        node: store.mindMapRoot,
                        accent: Color(red: 0.42, green: 0.94, blue: 0.72),
                        isRoot: true,
                        isActive: activeNodeID == store.mindMapRoot.id
                    )
                    .id(store.mindMapRoot.id)

                    // First-level Branches -> Second-level Keyword Leaves
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(store.mindMapRoot.children.enumerated()), id: \.element.id) { idx, branch in
                            let color = Self.branchPalette[idx % Self.branchPalette.count]
                            HStack(alignment: .center, spacing: 28) {
                                mindMapPill(
                                    node: branch,
                                    accent: color,
                                    isRoot: false,
                                    isActive: activeNodeID == branch.id || branch.children.contains(where: { $0.id == activeNodeID })
                                )
                                .id(branch.id)

                                if !branch.isCollapsed && !branch.children.isEmpty {
                                    VStack(alignment: .leading, spacing: 7) {
                                        ForEach(branch.children) { leaf in
                                            mindMapLeafPill(
                                                node: leaf,
                                                accent: color,
                                                isActive: activeNodeID == leaf.id
                                            )
                                            .id(leaf.id)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .backgroundPreferenceValue(MindMapEdgePreferenceKey.self) { anchors in
                    GeometryReader { geo in
                        Canvas { ctx, _ in
                            drawConnections(in: &ctx, geo: geo, anchors: anchors, activeID: activeNodeID)
                        }
                    }
                }
            }
            .onChange(of: store.activePlayableMindMapNodeID) { _, targetID in
                guard !isEditable else { return }
                withAnimation(.easeOut(duration: 0.24)) {
                    proxy.scrollTo(targetID, anchor: UnitPoint(x: 0.45, y: 0.22))
                }
            }
        }
    }

    private func mindMapPill(
        node: TeleprompterMindMapNode,
        accent: Color,
        isRoot: Bool,
        isActive: Bool
    ) -> some View {
        let isSelected = isEditable && store.selectedMindMapNodeID == node.id
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(node.title)
                    .font(.system(size: isRoot ? 15 : 13.5, weight: .bold))
                    .foregroundStyle(isRoot && isActive ? .black : .white)
                if !isRoot && !node.children.isEmpty {
                    Button {
                        store.toggleMindMapCollapse(id: node.id)
                    } label: {
                        Text(node.isCollapsed ? "+\(node.children.count)" : "−")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            if let cue = node.cue, !cue.isEmpty {
                Text(cue.hasPrefix("👉") ? cue : "👉 \(cue)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isRoot && isActive ? .black.opacity(0.8) : Color.cyan)
            }
        }
        .padding(.horizontal, isRoot ? 14 : 12)
        .padding(.vertical, isRoot ? 10 : 7)
        .background(
            RoundedRectangle(cornerRadius: isRoot ? 14 : 11, style: .continuous)
                .fill(
                    isRoot && isActive
                        ? accent
                        : (isActive || isSelected ? accent.opacity(0.22) : Color.white.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: isRoot ? 14 : 11, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.white : (isActive ? accent : accent.opacity(0.38)),
                            lineWidth: (isActive || isSelected) ? 1.6 : 1.0
                        )
                )
        )
        .anchorPreference(key: MindMapEdgePreferenceKey.self, value: .bounds) { [node.id: $0] }
        .onTapGesture {
            store.jumpToMindMapNode(node.id)
        }
    }

    private func mindMapLeafPill(
        node: TeleprompterMindMapNode,
        accent: Color,
        isActive: Bool
    ) -> some View {
        let isSelected = isEditable && store.selectedMindMapNodeID == node.id
        return HStack(spacing: 5) {
            Circle()
                .fill(accent)
                .frame(width: 5.5, height: 5.5)
            Text(node.title)
                .font(.system(size: 12.5, weight: isActive ? .bold : .medium))
                .foregroundStyle(isActive ? Color(red: 0.62, green: 1.0, blue: 0.84) : .white.opacity(0.90))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(isActive || isSelected ? accent.opacity(0.20) : Color.white.opacity(0.05))
                .overlay(
                    Capsule().strokeBorder(
                        isSelected ? Color.white : (isActive ? accent : Color.white.opacity(0.12)),
                        lineWidth: (isActive || isSelected) ? 1.4 : 0.8
                    )
                )
        )
        .anchorPreference(key: MindMapEdgePreferenceKey.self, value: .bounds) { [node.id: $0] }
        .onTapGesture {
            store.jumpToMindMapNode(node.id)
        }
    }

    private func drawConnections(
        in ctx: inout GraphicsContext,
        geo: GeometryProxy,
        anchors: [UUID: Anchor<CGRect>],
        activeID: UUID
    ) {
        guard let rootAnchor = anchors[store.mindMapRoot.id] else { return }
        let rootRect = geo[rootAnchor]

        for (idx, branch) in store.mindMapRoot.children.enumerated() {
            guard let branchAnchor = anchors[branch.id] else { continue }
            let branchRect = geo[branchAnchor]
            let color = Self.branchPalette[idx % Self.branchPalette.count]
            let branchHighlighted = activeID == branch.id || branch.children.contains(where: { $0.id == activeID })

            strokeBezier(
                in: &ctx,
                from: CGPoint(x: rootRect.maxX, y: rootRect.midY),
                to: CGPoint(x: branchRect.minX, y: branchRect.midY),
                color: color.opacity(branchHighlighted ? 0.88 : 0.38),
                lineWidth: branchHighlighted ? 2.2 : 1.4
            )

            if !branch.isCollapsed {
                for leaf in branch.children {
                    guard let leafAnchor = anchors[leaf.id] else { continue }
                    let leafRect = geo[leafAnchor]
                    let leafHighlighted = activeID == leaf.id
                    strokeBezier(
                        in: &ctx,
                        from: CGPoint(x: branchRect.maxX, y: branchRect.midY),
                        to: CGPoint(x: leafRect.minX, y: leafRect.midY),
                        color: color.opacity(leafHighlighted ? 0.90 : 0.30),
                        lineWidth: leafHighlighted ? 2.0 : 1.2
                    )
                }
            }
        }
    }

    private func strokeBezier(
        in ctx: inout GraphicsContext,
        from start: CGPoint,
        to end: CGPoint,
        color: Color,
        lineWidth: CGFloat
    ) {
        var path = Path()
        path.move(to: start)
        let midX = (start.x + end.x) * 0.5
        path.addCurve(
            to: end,
            control1: CGPoint(x: midX, y: start.y),
            control2: CGPoint(x: midX, y: end.y)
        )
        ctx.stroke(path, with: .color(color), lineWidth: lineWidth)
    }
}

private struct TeleprompterMindMapStudioEditor: View {
    @ObservedObject var store: NotchTeleprompterStore

    private var activeSelectionID: UUID {
        store.selectedMindMapNodeID ?? store.mindMapRoot.id
    }

    var body: some View {
        VStack(spacing: 0) {
            TeleprompterMindMapCanvasView(store: store, isEditable: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Selected Node Inline Inspector & Tree Controls
            if let node = store.findMindMapNode(id: activeSelectionID) {
                HStack(spacing: 8) {
                    Text(activeSelectionID == store.mindMapRoot.id ? appLocalized("中心主题：") : appLocalized("选中节点："))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))

                    TextField(
                        appLocalized("节点关键词"),
                        text: Binding(
                            get: { node.title },
                            set: { store.updateMindMapNode(id: node.id, title: $0, cue: node.cue) }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: 190)
                    .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))

                    TextField(
                        appLocalized("可选操作提示（如：演示导出）"),
                        text: Binding(
                            get: { node.cue ?? "" },
                            set: { store.updateMindMapNode(id: node.id, title: node.title, cue: $0) }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.cyan)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: 185)
                    .background(Color.cyan.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))

                    Button {
                        store.addMindMapChild(parentID: node.id)
                    } label: {
                        Label(appLocalized("子节点"), systemImage: "plus.square.on.square")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.88))

                    Button {
                        store.addMindMapSibling(near: node.id)
                    } label: {
                        Label(appLocalized("同级"), systemImage: "plus")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.88))

                    if node.id != store.mindMapRoot.id {
                        Button {
                            store.deleteMindMapNode(id: node.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                                .foregroundStyle(.red.opacity(0.85))
                        }
                        .buttonStyle(.plain)
                        .help(appLocalized("删除当前分支节点"))
                    }

                    Spacer()

                    Button {
                        store.syncStructuresFromScript()
                    } label: {
                        Text(appLocalized("从逐字稿重置"))
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.62))
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.applyMindMapToScript()
                    } label: {
                        Label(appLocalized("由导图生成提词稿"), systemImage: "doc.text.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.04))
            }
        }
    }
}

// MARK: - AppKit Native NSTextView for Zero-Lag IME & ⌘A/C/X/V/Z Editing

private struct TeleprompterScriptTextView: NSViewRepresentable {
    @Binding var text: String
    let fontSize: Double

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = AutoSizingScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder

        let view = LocalShortcutTextView(frame: .zero)
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = NSSize(width: 16, height: 14)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textColor = NSColor(white: 0.95, alpha: 1.0)
        view.insertionPointColor = NSColor(calibratedRed: 0.42, green: 0.94, blue: 0.72, alpha: 1.0)
        view.selectedTextAttributes = [
            .backgroundColor: NSColor(calibratedRed: 0.24, green: 0.68, blue: 0.52, alpha: 0.45),
            .foregroundColor: NSColor.white
        ]
        view.focusRingType = .none
        view.setAccessibilityLabel(appLocalized("隐形提词器文稿编辑区"))
        view.string = text
        view.delegate = context.coordinator
        applyTypography(to: view, size: fontSize)
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let view = scroll.documentView as? NSTextView else { return }
        // Protect active Chinese IME marked-text composition from SwiftUI binding overwrites!
        if view.string != text, !view.hasMarkedText() {
            view.string = text
            applyTypography(to: view, size: fontSize)
        } else if view.font?.pointSize != CGFloat(fontSize) {
            applyTypography(to: view, size: fontSize)
        }
    }

    private func applyTypography(to view: NSTextView, size: Double) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = size * 0.36
        paragraph.paragraphSpacing = size * 0.45
        let font = NSFont.systemFont(ofSize: size, weight: .regular)
        view.font = font
        view.defaultParagraphStyle = paragraph
        view.typingAttributes = [
            .font: font,
            .foregroundColor: NSColor(white: 0.95, alpha: 1.0),
            .paragraphStyle: paragraph
        ]
        let len = (view.string as NSString).length
        if len > 0 {
            view.textStorage?.addAttributes(
                [
                    .font: font,
                    .foregroundColor: NSColor(white: 0.95, alpha: 1.0),
                    .paragraphStyle: paragraph
                ],
                range: NSRange(location: 0, length: len)
            )
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            text.wrappedValue = view.string
        }
    }

    final class LocalShortcutTextView: NSTextView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func cancelOperation(_ sender: Any?) {
            window?.makeFirstResponder(nil)
        }

        // Keep standard editing commands working even when SREC's main menu is hidden in Recorder mode!
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self,
                  event.type == .keyDown,
                  let key = event.charactersIgnoringModifiers?.lowercased() else {
                return super.performKeyEquivalent(with: event)
            }
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if modifiers == [.command, .shift], key == "z" {
                if let manager = undoManager, manager.canRedo {
                    manager.redo()
                    didChangeText()
                }
                return true
            }
            guard modifiers == [.command] else { return super.performKeyEquivalent(with: event) }
            switch key {
            case "a": selectAll(nil)
            case "c": copy(nil)
            case "x": cut(nil)
            case "v": pasteAsPlainText(nil)
            case "z":
                if let manager = undoManager, manager.canUndo {
                    manager.undo()
                    didChangeText()
                }
            default:
                return super.performKeyEquivalent(with: event)
            }
            return true
        }
    }

    final class AutoSizingScrollView: NSScrollView {
        override func layout() {
            super.layout()
            guard let view = documentView as? NSTextView else { return }
            let viewport = contentSize
            if view.frame.width != viewport.width || view.minSize.height != viewport.height {
                view.minSize = NSSize(width: 0, height: viewport.height)
                view.setFrameSize(NSSize(width: viewport.width, height: max(view.frame.height, viewport.height)))
            }
        }
    }
}

private struct TeleprompterWindowDragHandle: NSViewRepresentable {
    let resizes: Bool
    func makeNSView(context: Context) -> HandleView { HandleView() }
    func updateNSView(_ nsView: HandleView, context: Context) { nsView.resizes = resizes }

    final class HandleView: NSView {
        var resizes = false
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() {
            if resizes {
                addCursorRect(bounds, cursor: .crosshair)
            }
        }
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if !resizes {
                window.performDrag(with: event)
                return
            }
            let start = NSEvent.mouseLocation
            let frame = window.frame
            while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                if next.type == .leftMouseUp { break }
                let point = NSEvent.mouseLocation
                let width = min(max(frame.width + point.x - start.x, window.contentMinSize.width), window.contentMaxSize.width)
                let height = min(max(frame.height + start.y - point.y, window.contentMinSize.height), window.contentMaxSize.height)
                window.setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: width, height: height), display: true)
            }
        }
    }
}

// MARK: - Recorder Toolbar Button (Used on Setup Bar & Live Recording Bar)

struct NotchTeleprompterButton: View {
    var size: CGFloat = 36
    var openStudioWhenIdle: Bool = false
    @ObservedObject private var teleprompter = NotchTeleprompterController.shared

    var body: some View {
        let tip = appLocalized("智能隐形提词器（思维导图 · 结构化提纲 · 一键口语化 · 录屏绝不入画）")
        RecorderNativeActionButton(
            accessibilityLabel: appLocalized(teleprompter.isVisible ? "收起隐形提词器" : "打开智能隐形提词器"),
            toolTip: tip,
            accessibilityIdentifier: "recorder.teleprompter.toggle",
            isEnabled: true,
            width: size,
            height: size,
            cornerRadius: RecorderStyle.controlRadius,
            highlightOpacity: 0.05,
            action: { teleprompter.toggle(openInStudio: openStudioWhenIdle) }
        ) {
        ZStack {
            if teleprompter.isVisible {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                RecorderStyle.accent.opacity(0.20),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 2,
                            endRadius: 15
                        )
                    )
                    .frame(width: 30, height: 30)
            }
            EditorSymbol("text.viewfinder", size: size >= 36 ? 15 : 13)
                .font(.system(size: size >= 36 ? 15 : 13, weight: .medium))
                .foregroundStyle(teleprompter.isVisible ? RecorderStyle.ink : RecorderStyle.muted)
        }
        .frame(width: size, height: size)
        }
        .help(tip)
    }
}
