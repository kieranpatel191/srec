import AVFoundation
import RecorderCore
import Speech
import SwiftUI

struct LocalCaptionDraft {
    let cues: [SubtitleCue]
    let pauses: [MediaTimeRange]

    init(cues: [SubtitleCue], pauses: [MediaTimeRange]) {
        self.cues = cues
        self.pauses = pauses
    }

    init(_ analysis: SpeechEditAnalysis) {
        // Keep the recognizer's literal output, including punctuation and numbers.
        // Its segment clock is already the edited programme's clock.
        var result: [SubtitleCue] = []
        let words = analysis.transcript.words
        for segment in analysis.transcript.segments {
            var first = segment.firstWord
            var remaining = segment.text[...]
            for index in segment.firstWord...segment.lastWord {
                let isLast = index == segment.lastWord
                let next = isLast ? nil : words[index + 1]
                let sentenceEnds = SpeechEditAnalysis.endsSentence(words[index].text, next: next?.text)
                let quietGap = next.map { $0.start - words[index].end >= 0.65 } ?? false
                let longLine = words[index].end - words[first].start >= 5
                guard isLast || sentenceEnds || quietGap || longLine else { continue }

                // Match the next boundary in the original ASR string. Searching
                // forward token by token also handles repetitions ("go go go").
                var boundary = remaining.endIndex
                if !isLast {
                    var cursor = remaining.startIndex
                    var matched = true
                    for word in words[first...index] {
                        guard let found = remaining.range(of: word.text, range: cursor..<remaining.endIndex) else {
                            matched = false
                            break
                        }
                        cursor = found.upperBound
                    }
                    guard matched, let next,
                          let nextRange = remaining.range(of: next.text, range: cursor..<remaining.endIndex) else { continue }
                    boundary = nextRange.lowerBound
                }
                let text = remaining[..<boundary].trimmingCharacters(in: .whitespacesAndNewlines)
                let bounds = analysis.subtitleAlignment.bounds(from: first, to: index)
                let start = max(bounds.start, result.last?.timing.endTime ?? 0)
                let end = min(bounds.end, analysis.duration)
                guard !text.isEmpty, end > start, start.isFinite, end.isFinite else { continue }
                result.append(SubtitleCue(timing: OverlayTiming(startTime: start, duration: end - start), text: text))
                remaining = remaining[boundary...]
                first = index + 1
            }
        }
        cues = result
        pauses = analysis.acoustics.pauseGroups.compactMap { group in
            guard group.regions.count == 1, group.quietSeconds >= 1,
                  group.briefActivitySeconds < 0.03 else { return nil }
            return MediaTimeRange(start: group.start, duration: group.end - group.start)
        }
    }
}

/// Capture enough identity to reject the result after an edit, a project switch,
/// or the replacement of a referenced media file outside the editor.
@MainActor
struct CaptionInput {
    let request: EditorMediaRequest
    let revision: UInt64
    let existing: [SubtitleCue]
    let audio: AudioStyle
    let overrides: [UUID: PrimarySegmentAudioOverrides]

    init(store: EditorStore, request: EditorMediaRequest) {
        self.request = request
        revision = store.revision
        existing = store.project.timeline.subtitleCues
        audio = store.project.audio
        overrides = store.project.timeline.primarySegmentAudioOverrides
    }

    func isCurrent(_ store: EditorStore, _ current: EditorMediaRequest?) -> Bool {
        guard store.sessionID == request.editorSessionID, store.revision == revision,
              store.previewProject.timeline.subtitleCues == existing,
              store.previewProject.audio == audio, store.previewProject.timeline.primarySegmentAudioOverrides == overrides,
              request.sourceSequence.withoutSceneStyles == store.previewProject.timeline.sourceSequence.withoutSceneStyles,
              request.matchesPreparationManifests(store.project),
              let current else { return false }
        return current.canReuseSourceTracks(from: request)
    }
}

struct LocalCaptionPanel: View {
    @ObservedObject var store: EditorStore
    let playback: EditorPlaybackController
    let isVisible: Bool
    @AppStorage("srec.captions.language") private var language = Locale.preferredLanguages.first ?? "zh-CN"
    @AppStorage("srec.plugins.whisper") private var whisper = false
    @State private var languages: [Locale] = []
    @State private var work: Task<Void, Never>?
    @State private var generation = UUID()
    @State private var status = ""
    @State private var review: (draft: LocalCaptionDraft, input: CaptionInput)?
    @State private var pauses: [MediaTimeRange] = []
    @State private var audition: AVPlayer?
    @State private var showsPauses = false
    @State private var pauseRevision: UInt64?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                if work != nil {
                    ProgressView().controlSize(.small)
                    Button(appLocalized("取消识别")) { reset(); status = appLocalized("已取消识别。") }
                } else {
                    Button(appLocalized("从原声生成字幕")) { start() }
                        .accessibilityIdentifier("srec.captions.generate")
                }
                Spacer(minLength: 0)
                Menu {
                    ForEach(languages, id: \.identifier) { locale in
                        Button { language = locale.identifier } label: {
                            if language == locale.identifier {
                                Label(languageName(locale.identifier), systemImage: "checkmark")
                            } else { Text(languageName(locale.identifier)) }
                        }
                    }
                } label: { Text(languageName(language)).lineLimit(1) }
                .fixedSize().disabled(work != nil || languages.isEmpty)
                .accessibilityLabel(appLocalized("录音语言"))
            }
            if !status.isEmpty {
                Text(status).font(EditorTypography.helper).foregroundStyle(EditorTheme.secondaryText)
            }
            if let review {
                Text(String(format: appLocalized("现有 %d 条字幕，新识别 %d 条。替换前可以预览。"),
                            review.input.existing.count, review.draft.cues.count)).font(EditorTypography.helper)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(review.draft.cues) { cue in
                            Text(SubtitleSRTDisplay.time(cue.timing.startTime) + "  " + cue.text)
                                .font(EditorTypography.helper).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.frame(maxHeight: 120)
                HStack {
                    Button(appLocalized("替换字幕")) { apply(review.draft, input: review.input) }
                    Button(appLocalized("保留原字幕")) { reset(); status = appLocalized("已保留原字幕。") }
                }
            }
            if !pauses.isEmpty {
                if audition != nil {
                    Button(appLocalized("停止试听")) { stopAudition() }
                }
                DisclosureGroup(String(format: appLocalized("可试听的停顿（%d）"), pauses.count), isExpanded: $showsPauses) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(pauses, id: \.start) { pause in
                                Button {
                                    auditionPause(pause)
                                } label: {
                                    Label(SubtitleSRTDisplay.time(pause.start) + " – " + SubtitleSRTDisplay.time(pause.end),
                                          systemImage: "speaker.wave.2")
                                }.buttonStyle(.borderless)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 100)
                }.font(EditorTypography.helper)
            }
        }
        .task(id: whisper) {
            if whisper {
                languages = ["zh-CN", "zh-TW", "en", "ja", "ko", "fr", "de", "es", "it", "pt", "ru", "ar", "hi", "id", "vi"].map { Locale(identifier: $0) }
            } else if #available(macOS 26, *) {
                languages = await SpeechTranscriber.supportedLocales.sorted {
                    languageName($0.identifier).localizedStandardCompare(languageName($1.identifier)) == .orderedAscending
                }
                if let supported = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) {
                    language = supported.identifier
                }
            }
        }
        .onChange(of: whisper) { _, _ in reset(); status = "" }
        .onChange(of: store.revision) { _, newValue in
            if let review, review.input.revision != newValue { reset(); status = appLocalized("剪辑已更改，请重新识别。") }
            if newValue != pauseRevision { pauses = []; stopAudition() }
        }
        .onChange(of: isVisible) { _, visible in if !visible { stopAudition() } }
        .onReceive(playback.$isPlaying) { if $0 { stopAudition() } }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { event in
            if let item = event.object as? AVPlayerItem, item === audition?.currentItem { stopAudition() }
        }
        .onDisappear { reset() }
    }

    private func languageName(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }

    private func start() {
        reset()
        guard let prepared = playback.preparedMedia else {
            status = appLocalized("录制素材尚在准备，请稍后重试。")
            return
        }
        let input = CaptionInput(store: store, request: prepared.request)
        guard input.isCurrent(store, playback.preparedMedia?.request) else {
            status = appLocalized("录制素材尚在准备，请稍后重试。")
            return
        }
        let id = generation
        let selectedLanguage = language
        let useWhisper = whisper
        status = appLocalized("正在准备原声…")
        work = Task { @MainActor in
            defer { if generation == id { work = nil } }
            do {
                let draft: LocalCaptionDraft
                if useWhisper {
                    status = appLocalized("正在使用离线模型识别…")
                    draft = try await WhisperCaptionPlugin.draft(media: prepared, project: store.project, language: selectedLanguage)
                } else {
                    let analysis = try await SpeechEditAnalysis.analyze(
                        media: prepared.composition, project: store.project, language: selectedLanguage
                    ) { stage in
                        await MainActor.run {
                            guard generation == id else { return }
                            status = appLocalized(stage == .downloadingLanguage
                                ? "正在下载系统语音包，首次使用需要联网…" : "正在本机识别语音…")
                        }
                    }
                    draft = LocalCaptionDraft(analysis)
                }
                try Task.checkCancellation()
                guard generation == id else { return }
                guard input.isCurrent(store, playback.preparedMedia?.request) else {
                    status = appLocalized("剪辑已更改，请重新识别。")
                    return
                }
                guard !draft.cues.isEmpty else {
                    status = appLocalized("没有识别到语音。请检查录音语言和原声音量。")
                    return
                }
                if input.existing.isEmpty { apply(draft, input: input) }
                else { review = (draft, input); status = "" }
            } catch {
                guard generation == id, !Task.isCancelled else { return }
                if case VideoExporterError.noAudioToExport = error {
                    status = appLocalized("没有可识别的原声。请检查麦克风或系统声音轨道是否已录入并取消静音。")
                } else { status = appErrorDescription(error) }
            }
        }
    }

    private func apply(_ draft: LocalCaptionDraft, input: CaptionInput) {
        guard input.isCurrent(store, playback.preparedMedia?.request) else {
            reset()
            status = appLocalized("剪辑已更改，请重新识别。")
            return
        }
        do {
            try store.replaceSubtitles(draft.cues, actionName: "从原声生成字幕")
            review = nil
            pauses = draft.pauses
            pauseRevision = store.revision
            status = String(format: appLocalized("已生成 %d 条字幕，可撤销。"), draft.cues.count)
        } catch { status = appErrorDescription(error) }
    }

    private func auditionPause(_ range: MediaTimeRange) {
        stopAudition()
        guard pauseRevision == store.revision, let media = playback.preparedMedia,
              media.request.editorSessionID == store.sessionID else { return }
        playback.pause()
        let item = AVPlayerItem(asset: media.composition.primaryComposition)
        item.audioMix = media.composition.resolvedAudioMix(audio: store.project.audio,
            overrides: store.project.timeline.primarySegmentAudioOverrides, externalClips: store.project.timeline.audioClips,
            speech: store.project.timeline.subtitleCues.map(\.timing))
        let end = min(media.outputDuration, range.end + 0.65)
        item.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
        let player = AVPlayer(playerItem: item)
        audition = player
        Task { @MainActor in
            let start = CMTime(seconds: max(range.start - 0.65, 0), preferredTimescale: 600)
            let ready = await player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
            if ready, audition === player { player.play() }
        }
    }

    private func stopAudition() {
        audition?.pause()
        audition = nil
    }

    private func reset() {
        generation = UUID()
        work?.cancel()
        work = nil
        review = nil
        pauses = []
        showsPauses = false
        pauseRevision = nil
        stopAudition()
    }
}
