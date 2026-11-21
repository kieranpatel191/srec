import Foundation
import RecorderCore

/// Read the edited programme's narration without adding captions to the project.
enum TutorialRecipeNarration {
    struct Evidence {
        let cues: [SOPCCardNarration]
        let includesCaptions: Bool
        let includesRecognition: Bool
    }

    @MainActor
    static func collect(project: RecorderProject, media: EditorPreparedMedia, language: String,
                        onProgress: @escaping SOPCCardAnalysis.Progress = { _ in }) async throws -> [SOPCCardNarration] {
        try await read(project: project, media: media, language: language,
                       recovery: appLocalized("可以在字幕面板导入 SRT，再生成教程草案。"),
                       onProgress: onProgress).cues
    }

    @MainActor
    static func read(project: RecorderProject, media: EditorPreparedMedia, language: String,
                     recovery: String, onProgress: @escaping SOPCCardAnalysis.Progress) async throws -> Evidence {
        try Task.checkCancellation()
        let map = media.plan.timelineMap
        func timedCues(_ cues: [SubtitleCue]) -> [SOPCCardNarration] {
            cues.compactMap { cue in
                let start = max(0, cue.timing.startTime), end = min(map.outputDuration, cue.timing.endTime)
                let text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard start < end, map.sourcePosition(atOutputTime: start) != nil,
                      text.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
                return SOPCCardNarration(start: start, end: end, text: text)
            }.sorted { $0.start < $1.start }
        }

        let existing = timedCues(project.timeline.subtitleCues)
        let authored = Evidence(cues: existing, includesCaptions: !existing.isEmpty, includesRecognition: false)
        guard needsRecognition(cues: existing, duration: map.outputDuration) else { return authored }
        let offline = UserDefaults.standard.bool(forKey: "srec.plugins.whisper")
        let package = media.request.packageURL
        let basis: String? = await Task.detached(priority: .utility) {
            try? package.map { try TutorialRecipeWorkspace.basis(project: project, package: $0,
                duration: map.outputDuration, includeOccupied: false) }
        }.value
        if let package, let basis, let record = await Task.detached(priority: .utility, operation: {
            ProductionNarrationIndex.read(in: package, basis: basis, language: language, offline: offline)
        }).value {
            try Task.checkCancellation()
            return Evidence(cues: record.cues, includesCaptions: record.includesCaptions, includesRecognition: true)
        }
        do {
            guard !media.composition.recordingAudioTracks.isEmpty else { throw VideoExporterError.noAudioToExport }
            let draft: LocalCaptionDraft
            if offline {
                onProgress(appLocalized("正在使用离线模型识别…"))
                draft = try await WhisperCaptionPlugin.draft(media: media, project: project, language: language)
            } else if #available(macOS 26, *) {
                onProgress(appLocalized("正在分析讲解…"))
                let speech = try await SpeechEditAnalysis.analyze(media: media.composition, project: project,
                                                                  language: language) { stage in
                    await onProgress(appLocalized(stage == .downloadingLanguage
                        ? "正在下载系统语音包，首次使用需要联网…" : "正在本机识别语音…"))
                }
                draft = LocalCaptionDraft(speech)
            } else {
                throw SOPCComparisonError(appLocalized("可在「设置 → 扩展」中启用离线字幕来识别讲解。"))
            }
            try Task.checkCancellation()
            let additions = timedCues(draft.cues).filter { recognized in
                !existing.contains { $0.end > recognized.start && $0.start < recognized.end }
            }
            guard !existing.isEmpty || !additions.isEmpty else {
                throw SOPCComparisonError(appLocalized("未识别到讲解，请检查字幕设置中的录音语言和原声音量。"))
            }
            let cues = (existing + additions).sorted { $0.start < $1.start }
            if let package, let basis, !additions.isEmpty {
                let record = ProductionNarrationIndex.Record(version: 1, basis: basis, language: language,
                    offline: offline, cues: cues, includesCaptions: !existing.isEmpty, includesRecognition: true)
                let stored = await Task.detached(priority: .utility) {
                    (try? ProductionNarrationIndex.write(record, in: package)) != nil
                }.value
                if stored { NotificationCenter.default.post(name: ProductionNarrationIndex.changed, object: package) }
            }
            try Task.checkCancellation()
            return Evidence(cues: cues,
                            includesCaptions: !existing.isEmpty, includesRecognition: !additions.isEmpty)
        } catch {
            try Task.checkCancellation()
            if !existing.isEmpty { return authored }
            let reason: String
            if case VideoExporterError.noAudioToExport = error {
                reason = appLocalized("目前没有可听的讲解，请检查录音轨道的音量和静音设置。")
            } else {
                reason = appErrorDescription(error)
            }
            throw SOPCComparisonError(reason + " " + recovery)
        }
    }

    static func needsRecognition(cues: [SOPCCardNarration], duration: Double) -> Bool {
        guard !cues.isEmpty else { return true }
        let gapLimit = min(16, max(5, duration * 0.22))
        var coveredUntil = 0.0
        for cue in cues {
            if cue.start - coveredUntil > gapLimit { return true }
            coveredUntil = max(coveredUntil, cue.end)
        }
        return duration - coveredUntil > gapLimit
    }
}
