import AppKit
import AVFoundation
import RecorderCore
import SwiftUI

/// A sheet on the existing editor. Entering the editor, viewing a cached
/// card or exporting never requires launching a packaging process.
struct SOPCPackagingPanel: View {
    @ObservedObject var store: EditorStore
    @ObservedObject var media: EditorMediaSession
    let playback: EditorPlaybackController
    let hostActions: EditorHostActions
    let package: URL

    @Environment(\.dismiss) private var dismiss
    @AppStorage("srec.packaging.enabled") private var enabled = false
    @State private var recipes: [SOPCComparisonRecipe] = []
    @State private var design = SOPCComparisonRecipe.standard
    @State private var savedID: UUID?
    @State private var cards: [VideoClip] = []
    @State private var selectedID: UUID?
    @State private var leftTime = 0.0
    @State private var rightTime = 0.0
    @State private var anchor = 0.0
    @State private var positionsReady = false
    @State private var studio: SOPCStudioSession?
    @State private var work: Task<Void, Never>?
    @State private var stage = ""
    @State private var message = ""
    @State private var showSave = false
    @State private var recipeName = ""
    @State private var recipePrompt = ""

    private var card: VideoClip? { cards.first { $0.id == selectedID } }
    private var duration: Double { media.outputDuration }
    private var busy: Bool { work != nil }
    private var active: Bool { hostActions.projectPackageURL()?.standardizedFileURL == package.standardizedFileURL }
    private var canRender: Bool {
        active && duration > 0.25 && anchor >= 0 && anchor <= duration - 0.25 &&
        [leftTime, rightTime].allSatisfy { $0 >= 0 && $0 <= duration && $0.isFinite } &&
        ![design.leftTitle, design.rightTitle].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(appLocalized("剪辑与包装")).font(.title2.bold())
                Spacer()
                Button(appLocalized("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
                    .disabled(busy).accessibilityIdentifier("packaging.close")
            }
            Toggle(appLocalized("启用教程包装"), isOn: $enabled)
                .toggleStyle(.switch).disabled(busy).accessibilityIdentifier("packaging.enabled")
            if enabled {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        if !cards.isEmpty {
                            Picker(appLocalized("时间线"), selection: $selectedID) {
                                Text(appLocalized("新建对照卡")).tag(UUID?.none)
                                ForEach(cards) { clip in
                                    Text("\(appLocalized("对照卡")) · \(Self.clock(clip.timing.startTime))")
                                        .tag(Optional(clip.id))
                                }
                            }.accessibilityIdentifier("packaging.cards")
                        }
                        if let card { existingCard(card) } else { newCard }
                    }.padding(2)
                }
                .frame(maxHeight: 440).disabled(busy)
            } else {
                Text(appLocalized("可继续剪辑或直接导出。启用后，可把两张录屏画面做成对照卡。"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            if busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(appLocalized(stage)).font(.callout)
                    Spacer()
                    if stage != "正在保存配方…" {
                        Button(appLocalized("取消操作")) { work?.cancel() }
                    }
                }
            }
            if !message.isEmpty {
                Text(message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    .accessibilityIdentifier("packaging.status")
            }
        }
        .padding(22).frame(width: 630)
        .interactiveDismissDisabled(busy)
        .onAppear {
            playback.pause()
            loadLibrary()
            reloadCards()
            if case let .videoClip(id) = store.selection, cards.contains(where: { $0.id == id }) {
                selectedID = id
            } else {
                selectedID = cards.last?.id
            }
            positionControls()
        }
        .onChange(of: duration) { _, _ in positionControls() }
        .onChange(of: store.revision) { _, _ in reloadCards() }
        .onChange(of: selectedID) { _, _ in
            showSave = false
            message = ""
            studio = card.flatMap { SOPCComparisonEngine.studioSession(clip: $0, package: package) }
        }
        .onDisappear { work?.cancel() }
    }

    @ViewBuilder private var newCard: some View {
        Picker(appLocalized("配方"), selection: Binding(get: { savedID }, set: { id in
            savedID = id
            design = recipes.first { $0.id == id } ?? .standard
        })) {
            Text(appLocalized("SOPC 教程对照卡")).tag(UUID?.none)
            if !recipes.isEmpty {
                Section(appLocalized("我的配方")) {
                    ForEach(recipes) { Text($0.name).tag(Optional($0.id)) }
                }
            }
        }.accessibilityIdentifier("packaging.recipes")
        HStack(spacing: 16) {
            framePicker("左侧画面", title: $design.leftTitle, time: $leftTime, id: "left")
            framePicker("右侧画面", title: $design.rightTitle, time: $rightTime, id: "right")
        }
        VStack(alignment: .leading, spacing: 4) {
            Text(appLocalized("对应讲解的开始位置")).font(.headline)
            timePicker($anchor, id: "anchor")
        }
        VStack(alignment: .leading, spacing: 4) {
            Text(appLocalized("包装提示词")).font(.headline)
            TextField(appLocalized("随配方保存的设计说明"), text: $design.prompt, axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.roundedBorder).accessibilityIdentifier("packaging.prompt")
        }
        if duration <= 0 {
            Text(media.errorMessage ?? appLocalized("正在准备录屏素材…")).font(.callout).foregroundStyle(.secondary)
        }
        HStack {
            if duration > 0, anchor > duration - 0.25 {
                Text(appLocalized("请在片尾前至少留出 0.25 秒。")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(appLocalized("生成并加入时间线"), action: render)
                .buttonStyle(.borderedProminent).disabled(!canRender)
                .accessibilityIdentifier("packaging.apply")
        }
    }

    private func framePicker(_ label: String, title: Binding<String>, time: Binding<Double>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(appLocalized(label)).font(.headline)
            ComparisonFrame(media: media, time: time.wrappedValue)
            timePicker(time, id: id)
            TextField(appLocalized("画面标题"), text: title)
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("packaging.\(id).title")
        }
    }

    private func timePicker(_ value: Binding<Double>, id: String) -> some View {
        HStack(spacing: 6) {
            Slider(value: value, in: 0...max(0.001, duration))
                .accessibilityLabel(appLocalized("选择时间"))
                .accessibilityIdentifier("packaging.\(id).slider")
            TextField(appLocalized("秒"), value: value, format: .number.precision(.fractionLength(0...2)))
                .frame(width: 61).textFieldStyle(.roundedBorder).monospacedDigit()
                .accessibilityIdentifier("packaging.\(id).seconds")
            Text(appLocalized("秒")).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func existingCard(_ clip: VideoClip) -> some View {
        ComparisonRenderedFrame(url: package.appendingPathComponent(clip.sourcePath))
        Toggle(appLocalized("在成片中显示这张卡"), isOn: Binding(get: { clip.opacity > 0 }, set: { visible in
            var timeline = store.project.timeline
            guard let index = timeline.videoClips.firstIndex(where: { $0.id == clip.id }) else { return }
            timeline.videoClips[index].opacity = visible ? 1 : 0
            do { try store.replaceTimeline(with: timeline, actionName: appLocalized("切换对照卡显示")) }
            catch { message = appErrorDescription(error) }
        })).accessibilityIdentifier("packaging.card.enabled")
        HStack {
            Button(appLocalized("在 OpenMotion 中编辑")) {
                run("正在打开 OpenMotion…") {
                    let session = try await SOPCComparisonEngine.openInStudio(clip: clip, package: package)
                    try checkCurrent()
                    studio = session
                    guard NSWorkspace.shared.open(session.url) else {
                        throw SOPCComparisonError(appLocalized("无法打开 OpenMotion 编辑页面。"))
                    }
                    message = appLocalized("在 OpenMotion 保存修改后，回到这里取回。")
                }
            }.accessibilityIdentifier("packaging.studio.open")
            Button(appLocalized("取回已保存的修改")) {
                guard let session = studio else { return }
                run("正在渲染修改后的对照卡…") {
                    try await SOPCComparisonEngine.acceptStudio(session, store: store, package: package,
                                                                validateSession: checkCurrent)
                    try checkCurrent()
                    reloadCards()
                    studio = nil
                    message = appLocalized("已更新时间线中的对照卡。")
                }
            }.disabled(studio == nil).accessibilityIdentifier("packaging.studio.accept")
        }
        if showSave {
            TextField(appLocalized("配方名称"), text: $recipeName)
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("packaging.save.name")
            TextField(appLocalized("提示词"), text: $recipePrompt, axis: .vertical)
                .lineLimit(2...3).textFieldStyle(.roundedBorder).accessibilityIdentifier("packaging.save.prompt")
            HStack {
                Button(appLocalized("取消")) { showSave = false }
                Button(appLocalized("保存配方")) { save(clip) }
                    .disabled(recipeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("packaging.save.confirm")
            }
        } else {
            Button(appLocalized("存为我的配方")) {
                let metadata = SOPCComparisonEngine.metadata(clip: clip, package: package)
                recipeName = metadata?.name ?? design.name
                recipePrompt = metadata?.prompt ?? design.prompt
                showSave = true
            }.accessibilityIdentifier("packaging.save")
        }
    }

    private func render() {
        run("正在渲染对照卡…") {
            let id = try await SOPCComparisonEngine.apply(recipe: design, savedRecipe: savedID,
                                                          leftTime: leftTime, rightTime: rightTime, anchorTime: anchor,
                                                          store: store, package: package, durations: media.sourceDurations,
                                                          validateSession: checkCurrent)
            try checkCurrent()
            reloadCards()
            selectedID = id
            playback.seek(to: anchor)
        }
    }

    private func save(_ clip: VideoClip) {
        run("正在保存配方…") {
            let name = recipeName
            let prompt = recipePrompt
            let source = package
            let saved = try await Task.detached(priority: .userInitiated) {
                try SOPCComparisonEngine.saveRecipe(clip: clip, package: source, name: name, prompt: prompt)
            }.value
            try checkCurrent()
            loadLibrary()
            showSave = false
            message = String(format: appLocalized("已存入我的配方：%@"), saved.name)
        }
    }

    private func run(_ label: String, _ operation: @escaping @MainActor () async throws -> Void) {
        guard work == nil else { return }
        message = ""
        stage = label
        work = Task { @MainActor in
            defer { work = nil }
            do { try checkCurrent(); try await operation() }
            catch is CancellationError { message = appLocalized("操作已取消。") }
            catch { message = appErrorDescription(error) }
        }
    }

    private func checkCurrent() throws {
        try Task.checkCancellation()
        guard active else { throw SOPCComparisonError(appLocalized("工程已切换，请重新打开剪辑与包装。")) }
    }

    private func loadLibrary() {
        do { recipes = try SOPCComparisonEngine.recipes() }
        catch { message = appErrorDescription(error) }
    }

    private func reloadCards() {
        cards = store.project.timeline.videoClips.filter { SOPCComparisonEngine.metadata(clip: $0, package: package) != nil }
        if let selectedID, !cards.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
    }

    private func positionControls() {
        guard !positionsReady, duration > 0 else { return }
        positionsReady = true
        // Each recipe application selects fresh frames from the current programme.
        anchor = min(max(0, playback.outputTime), max(0, duration - 1))
        leftTime = anchor
        rightTime = min(duration - min(0.04, duration), anchor + 2)
    }
    private static func clock(_ seconds: Double) -> String {
        String(format: "%02d:%05.2f", Int(seconds) / 60, seconds.truncatingRemainder(dividingBy: 60))
    }
}

private struct ComparisonFrame: View {
    private struct PreviewKey: Equatable { let time: Double; let generation: UInt64? }
    @ObservedObject var media: EditorMediaSession
    let time: Double
    @State private var image: CGImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12))
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
        }
        .frame(height: 112).clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: PreviewKey(time: time, generation: media.prepared?.generation)) {
            image = nil
            guard let frame = await media.thumbnail(atOutputTime: min(max(0, time), max(0, media.outputDuration - 0.001))),
                  !Task.isCancelled else { return }
            image = frame
        }

    }
}

private struct ComparisonRenderedFrame: View {
    let url: URL
    @State private var image: CGImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12))
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
        }
        .frame(maxWidth: .infinity).frame(height: 164).clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: url) {
            image = nil
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.maximumSize = CGSize(width: 650, height: 360)
            generator.appliesPreferredTrackTransform = true
            if let sample = try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)), !Task.isCancelled {
                image = sample.image
            }
        }
    }
}
