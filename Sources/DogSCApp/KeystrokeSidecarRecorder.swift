import AppKit
import Carbon.HIToolbox
import Foundation
import RecorderCore
import os

/// One privacy-screened keyboard shortcut event captured during recording.
/// Plain typing characters are NEVER recorded — only shortcuts with Command,
/// Control, Option, or Function keys, and never while macOS Secure Event Input is active.
struct RecordedKeystrokeShortcut: Codable, Equatable, Identifiable, Sendable {
    var id: UUID = UUID()
    var time: Double
    var displayShortcut: String
    var keyCode: UInt16
}

final class KeystrokeSidecarRecorder: @unchecked Sendable {
    static let shared = KeystrokeSidecarRecorder()
    static let relativeSidecarPath = "events/keystrokes.jsonl"

    private struct State {
        var isRecording = false
        var isPaused = false
        var startUptime: TimeInterval = 0
        var accumulatedPauseSeconds: TimeInterval = 0
        var pauseBeganUptime: TimeInterval?
        var events: [RecordedKeystrokeShortcut] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private var globalMonitor: Any?
    private var localMonitor: Any?

    @MainActor
    func start() {
        stopAndDrain()
        let now = ProcessInfo.processInfo.systemUptime
        state.withLock { s in
            s = State(isRecording: true, isPaused: false, startUptime: now)
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.consume(event: event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.consume(event: event)
            return event
        }
    }

    func setPaused(_ paused: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        state.withLock { s in
            guard s.isRecording, s.isPaused != paused else { return }
            s.isPaused = paused
            if paused {
                s.pauseBeganUptime = now
            } else if let began = s.pauseBeganUptime {
                s.accumulatedPauseSeconds += max(0, now - began)
                s.pauseBeganUptime = nil
            }
        }
    }

    @MainActor
    @discardableResult
    func stopAndDrain() -> [RecordedKeystrokeShortcut] {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        return state.withLock { s in
            let captured = s.events
            s = State()
            return captured
        }
    }

    private func consume(event: NSEvent) {
        // Privacy guardrail 1: never record key repeats or while Secure Event Input (password fields) is active
        guard !event.isARepeat, !IsSecureEventInputEnabled() else { return }
        guard let formatted = Self.formatShortcutIfEligible(
            modifiers: event.modifierFlags,
            keyCode: event.keyCode,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers
        ) else {
            return
        }
        let keyCode = event.keyCode
        let now = ProcessInfo.processInfo.systemUptime
        state.withLock { s in
            guard s.isRecording, !s.isPaused else { return }
            let elapsed = max(0, now - s.startUptime - s.accumulatedPauseSeconds)
            // Deduplicate identical shortcut within 0.35s
            if let last = s.events.last,
               last.displayShortcut == formatted,
               elapsed - last.time < 0.35 {
                return
            }
            s.events.append(
                RecordedKeystrokeShortcut(
                    time: elapsed,
                    displayShortcut: formatted,
                    keyCode: keyCode
                )
            )
        }
    }

    /// Pure privacy-preserving formatter (directly unit-testable without hardware event taps).
    /// Returns `nil` for plain text / Shift-only typing so passwords or prose can NEVER be captured.
    static func formatShortcutIfEligible(
        modifiers: NSEvent.ModifierFlags,
        keyCode: UInt16,
        charactersIgnoringModifiers: String?
    ) -> String? {
        let flags = modifiers.intersection(.deviceIndependentFlagsMask)
        let hasCommand = flags.contains(.command)
        let hasControl = flags.contains(.control)
        let hasOption = flags.contains(.option)
        let functionLabel = functionKeyName(for: keyCode)

        // Privacy guardrail 2: require at least ⌘, ⌃, ⌥, or F1..F12!
        guard hasCommand || hasControl || hasOption || functionLabel != nil else {
            return nil
        }

        let keyLabel: String
        if let functionLabel {
            keyLabel = functionLabel
        } else if let special = specialKeyName(for: keyCode) {
            keyLabel = special
        } else if let chars = charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines),
                  chars.count == 1,
                  let scalar = chars.unicodeScalars.first,
                  scalar.isASCII,
                  (CharacterSet.alphanumerics.contains(scalar) || "[]\\;',./`-=".unicodeScalars.contains(scalar)) {
            keyLabel = chars.uppercased()
        } else {
            return nil
        }

        var parts: [String] = []
        if hasControl { parts.append("⌃") }
        if hasOption { parts.append("⌥") }
        if flags.contains(.shift) { parts.append("⇧") }
        if hasCommand { parts.append("⌘") }
        parts.append(keyLabel)
        return parts.joined(separator: " ")
    }

    private static func functionKeyName(for keyCode: UInt16) -> String? {
        switch Int(keyCode) {
        case kVK_F1: "F1"
        case kVK_F2: "F2"
        case kVK_F3: "F3"
        case kVK_F4: "F4"
        case kVK_F5: "F5"
        case kVK_F6: "F6"
        case kVK_F7: "F7"
        case kVK_F8: "F8"
        case kVK_F9: "F9"
        case kVK_F10: "F10"
        case kVK_F11: "F11"
        case kVK_F12: "F12"
        default: nil
        }
    }

    private static func specialKeyName(for keyCode: UInt16) -> String? {
        switch Int(keyCode) {
        case kVK_Space: "Space"
        case kVK_Return: "↩"
        case kVK_Tab: "⇥"
        case kVK_Delete: "⌫"
        case kVK_Escape: "Esc"
        case kVK_LeftArrow: "←"
        case kVK_RightArrow: "→"
        case kVK_UpArrow: "↑"
        case kVK_DownArrow: "↓"
        default: nil
        }
    }

    // MARK: - Package Sidecar Persistence & Timeline Generation

    static func save(_ shortcuts: [RecordedKeystrokeShortcut], in packageURL: URL) throws {
        guard !shortcuts.isEmpty else { return }
        let fileURL = packageURL.appendingPathComponent(relativeSidecarPath)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let lines = try shortcuts.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
            .joined(separator: "\n") + "\n"
        try Data(lines.utf8).write(to: fileURL, options: .atomic)
    }

    static func load(in packageURL: URL) -> [RecordedKeystrokeShortcut] {
        let fileURL = packageURL.appendingPathComponent(relativeSidecarPath)
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        return content.split(whereSeparator: \.isNewline).compactMap { line in
            try? decoder.decode(RecordedKeystrokeShortcut.self, from: Data(line.utf8))
        }.sorted { $0.time < $1.time }
    }

    /// Batch-converts recorded shortcuts into non-overlapping 3D Tactile Keycap components on the timeline.
    @MainActor
    static func applyAsTactileKeycaps(
        shortcuts: [RecordedKeystrokeShortcut],
        artStyle: SRECMotionArtStyle,
        enableMicroSFX: Bool,
        in store: EditorStore,
        package: URL,
        outputDuration: Double
    ) throws -> Int {
        guard !shortcuts.isEmpty, outputDuration > 0.5 else { return 0 }
        var inserted = 0
        var lastEnd = -10.0
        store.beginUndoBatch()
        defer { store.endUndoBatch(actionName: appLocalized("生成快捷键 3D 键帽")) }
        for item in shortcuts {
            guard item.time >= 0, item.time < outputDuration - 0.4 else { continue }
            // Keep keycap toasts clean without overlapping rapid bursts
            guard item.time >= lastEnd + 0.15 else { continue }
            let dur = min(2.2, max(1.0, outputDuration - item.time))
            let payload = SRECMotionComponentPayload(
                kind: .tactileKeycap,
                artStyle: artStyle,
                badge: item.displayShortcut,
                title: appLocalized("快捷键操作"),
                duration: dur
            )
            _ = try MotionDesignSystem.insert(
                payload: payload,
                in: store,
                package: package,
                at: item.time,
                outputDuration: outputDuration,
                enableMicroSFX: enableMicroSFX,
                actionName: appLocalized("生成快捷键 3D 键帽")
            )
            lastEnd = item.time + dur
            inserted += 1
        }
        return inserted
    }
}
