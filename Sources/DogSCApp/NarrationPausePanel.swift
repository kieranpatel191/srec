import AVFoundation
import RecorderCore
import SwiftUI

struct NarrationPausePanel: View {
    @ObservedObject var store: EditorStore
    let playback: EditorPlaybackController
    let isVisible: Bool
    @AppStorage("srec.plugins.autoEditor") private var enabled = false
    @State private var confirmsEnable = false
    @State private var review: NarrationPauseReview?
    @State private var input: CaptionInput?
    @State private var selected: Set<Double> = []
    @State private var work: Task<Void, Never>?
    @State private var operation = UUID()
    @State private var message = ""
    @State private var audition: AVPlayer?
    @State private var auditionID = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !enabled {
                Button(appLocalized("启用停顿剪辑…")) { confirmsEnable = true }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("srec.pauses.enable")
            } else if work != nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(message).font(EditorTypography.helper)
                    Button(appLocalized("取消")) { reset() }
                }
            } else if let review, !review.candidates.isEmpty {
                candidateList(review)
            } else {
                Button(appLocalized("精简停顿"), action: analyze)
                    .accessibilityIdentifier("srec.pauses.analyze")
            }
            if work == nil, !message.isEmpty {
                Text(message).font(EditorTypography.helper).foregroundStyle(EditorTheme.secondaryText)
            }
        }
        .alert(appLocalized("启用停顿剪辑？"), isPresented: $confirmsEnable) {
            Button(appLocalized("取消"), role: .cancel) {}
            Button(appLocalized("启用并分析")) { enabled = true; analyze() }
        } message: {
            Text(appLocalized("Auto-Editor 在本机分析录音。你可以先看画面、试听衔接，再选择要缩短的停顿。"))
        }
        .onChange(of: enabled) { _, value in if !value { reset() } }
        .onChange(of: isVisible) { _, value in if !value { stopAudition() } }
        .onChange(of: store.revision) { _, value in
            if let input, input.revision != value {
                reset()
                message = appLocalized("时间线已修改，请重新分析停顿。")
            }
        }
        .onReceive(playback.$isPlaying) { if $0 { stopAudition() } }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { notification in
            if let item = notification.object as? AVPlayerItem, item === audition?.currentItem { stopAudition() }
        }
        .onDisappear { reset() }
    }

    private func candidateList(_ review: NarrationPauseReview) -> some View {
        let total = review.candidates.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.cut.duration }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(String(format: appLocalized("%d 处停顿"), review.candidates.count)).font(.caption.bold())
                Spacer()
                if !selected.isEmpty {
                    Button(appLocalized("清除选择")) { selected = [] }.buttonStyle(.link)
                } else if review.candidates.contains(where: { !$0.preserve }) {
                    Button(appLocalized("选择静止片段")) {
                        selected = Set(review.candidates.filter { !$0.preserve }.map(\.id))
                    }.buttonStyle(.link).accessibilityIdentifier("srec.pauses.selectStill")
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(review.candidates.enumerated()), id: \.element.id) { index, item in
                        HStack {
                            Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { value in
                                if value { selected.insert(item.id) } else { selected.remove(item.id) }
                            })) {
                                Text(SubtitleSRTDisplay.time(item.cut.start)).monospacedDigit()
                            }.toggleStyle(.checkbox).accessibilityIdentifier("srec.pauses.pick.\(index)")
                            Text(String(format: appLocalized("缩短 %.1f 秒"), item.cut.duration))
                            Spacer()
                            if item.preserve {
                                Text(appLocalized("建议保留")).foregroundStyle(EditorTheme.secondaryText)
                                    .help(appLocalized("这段有字幕、鼠标操作或画面变化，也可以手动勾选。"))
                            }
                        }
                        HStack(spacing: 10) {
                            Button(appLocalized("看画面")) {
                                stopAudition()
                                playback.seek(to: item.cut.start)
                            }
                            Button(appLocalized("原声")) { listen(to: item, shortened: false, in: review) }
                            Button(appLocalized("听剪后")) { listen(to: item, shortened: true, in: review) }
                                .accessibilityIdentifier("srec.pauses.preview.\(index)")
                        }.buttonStyle(.link)
                    }
                }
            }.frame(maxHeight: 174)
            if audition != nil {
                Button(appLocalized("停止试听")) { stopAudition() }
            }
            HStack {
                Button(appLocalized("收起")) { reset() }
                Spacer()
                Button(String(format: appLocalized("应用剪辑（%.1f 秒）"), total)) { commit(review) }
                    .disabled(selected.isEmpty)
                    .accessibilityIdentifier("srec.pauses.apply")
            }
        }
        .font(EditorTypography.helper)
    }

    private func analyze() {
        reset()
        guard let media = playback.preparedMedia else {
            message = appLocalized("录制素材尚在准备，请稍后重试。")
            return
        }
        let snapshot = CaptionInput(store: store, request: media.request)
        guard snapshot.isCurrent(store, playback.preparedMedia?.request) else {
            message = appLocalized("录制素材尚在准备，请稍后重试。")
            return
        }
        input = snapshot
        let id = operation, project = store.project
        message = appLocalized("正在本机分析停顿…")
        work = Task { @MainActor in
            defer { if operation == id { work = nil } }
            do {
                let draft = try await NarrationPauseReview.analyze(project: project, media: media)
                try Task.checkCancellation()
                guard operation == id, snapshot.isCurrent(store, playback.preparedMedia?.request) else { return }
                review = draft
                message = draft.candidates.isEmpty ? appLocalized("没有找到适合缩短的长停顿。") : ""
            } catch {
                guard operation == id else { return }
                if case VideoExporterError.noAudioToExport = error {
                    message = appLocalized("没有可分析的录音，请检查原声音轨和静音设置。")
                } else { message = appErrorDescription(error) }
            }
        }
    }

    private func commit(_ draft: NarrationPauseReview) {
        guard let input, let media = playback.preparedMedia, input.isCurrent(store, media.request) else {
            reset()
            message = appLocalized("时间线已修改，请重新分析停顿。")
            return
        }
        let cuts = draft.candidates.filter { selected.contains($0.id) }.map(\.cut)
        guard !cuts.isEmpty, work == nil else { return }
        playback.pause()
        stopAudition()
        let id = operation, project = store.project, durations = media.plan.timelineMap.sourceDurations
        message = appLocalized("正在应用剪辑…")
        work = Task { @MainActor in
            defer { if operation == id { work = nil } }
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    try TimelineRangeRemoval.apply(descending: cuts.reversed().map { ($0.start, $0.end) },
                                                   to: project, durations: durations)
                }
                let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                guard operation == id, input.isCurrent(store, playback.preparedMedia?.request) else { return }
                try store.replaceTimeline(with: result.timeline, actionName: appLocalized("精简停顿"))
                self.input = nil
                review = nil
                selected = []
                message = String(format: appLocalized("已缩短 %.1f 秒，可撤销。"), result.removed)
                playback.seek(to: cuts[0].start)
            } catch {
                if operation == id { message = appErrorDescription(error) }
            }
        }
    }

    private func listen(to item: NarrationPauseCandidate, shortened: Bool, in draft: NarrationPauseReview) {
        guard let input, input.isCurrent(store, playback.preparedMedia?.request) else { return }
        stopAudition()
        playback.pause()
        let id = auditionID
        Task { @MainActor in
            do {
                let clip = try await draft.audition(item, shortened: shortened)
                guard auditionID == id, review === draft, isVisible, !playback.isPlaying else { return }
                let player = AVPlayer(playerItem: clip)
                audition = player
                player.play()
            } catch {
                if auditionID == id { message = appErrorDescription(error) }
            }
        }
    }

    private func stopAudition() {
        auditionID = UUID()
        audition?.pause()
        audition = nil
    }

    private func reset() {
        operation = UUID()
        work?.cancel()
        work = nil
        review = nil
        selected = []
        input = nil
        message = ""
        stopAudition()
    }
}
