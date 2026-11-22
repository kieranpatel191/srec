import AppKit
import RecorderCore
import SwiftUI

struct ProductionWorkspacePane: View {
    @ObservedObject var store: EditorStore
    @ObservedObject var media: EditorMediaSession
    let package: URL?
    let allowsEditing: Bool
    let openAutoOrganize: () -> Void
    let openRecipe: () -> Void
    let openExport: () -> Void
    let navigate: (ProductionOutlineItem) -> Void

    @AppStorage("srec.captions.language") private var language = Locale.preferredLanguages.first ?? "zh-CN"
    @AppStorage("srec.plugins.whisper") private var offline = false
    @State private var hasDraft = false
    @State private var catalog: [ProductionOutlineItem] = []
    @State private var query = ""
    @State private var speechTab = false
    @State private var searchingSpeech = false
    @State private var indexVersion = 0
    @State private var loaded: Input?
    @State private var progress = ""
    @State private var error = ""
    @State private var temporaryNarration: (basis: String, language: String, offline: Bool, cues: [SOPCCardNarration])?

    private struct Input: Hashable {
        let package: URL?
        let revision: UInt64
        let generation: UInt64?
        let language: String
        let offline: Bool
        let indexVersion: Int
    }

    private var input: Input { .init(package: package, revision: store.revision, generation: media.prepared?.generation,
                                     language: language, offline: offline, indexVersion: indexVersion) }
    private var ready: Bool { loaded == input }
    private var rows: [ProductionOutlineItem] {
        guard ready else { return [] }
        let terms = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return catalog.filter { terms.isEmpty ? $0.spoken == speechTab : $0.matches(terms) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Button(action: openAutoOrganize) {
                    Label(appLocalized("自动整理这段教程"), systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(!allowsEditing || package == nil || media.prepared == nil)
                .accessibilityIdentifier("production.auto-organize")
                Button(action: openRecipe) {
                    Label(appLocalized(hasDraft ? "继续教程草稿" : "编排教程"), systemImage: "list.bullet.rectangle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .controlSize(.large)
                .disabled(!allowsEditing || package == nil)
                .accessibilityIdentifier("production.recipe")
                if let package { ProjectDeliveryHistoryView(packageURL: package) }
                HStack {
                    Text(appLocalized("成片目录")).font(.headline)
                    Spacer()
                    Button(action: openExport) { Image(systemName: "square.and.arrow.up") }
                        .buttonStyle(.borderless).help(appLocalized("导出成片"))
                        .accessibilityLabel(appLocalized("导出成片")).accessibilityIdentifier("production.export")
                        .disabled(!allowsEditing)
                }
                TextField(appLocalized("搜索标题或讲解"), text: $query)
                    .textFieldStyle(.roundedBorder).accessibilityIdentifier("production.search")
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Picker(appLocalized("成片目录"), selection: $speechTab) {
                        Text(appLocalized("片段")).tag(false)
                        Text(appLocalized("讲解")).tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                }
                if !ready {
                    ProgressView().controlSize(.small)
                } else if rows.isEmpty {
                    Text(appLocalized(!query.isEmpty ? "没有找到匹配的内容" :
                        speechTab ? "提取原声讲解后，可按文字定位画面。" : "应用的教程片段和录制标记会出现在这里。"))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if speechTab || !query.isEmpty {
                    if searchingSpeech {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(progress).font(.caption)
                            Spacer()
                            Button(appLocalized("取消")) { searchingSpeech = false }
                        }
                    } else if ready, !hasCompleteIndex, media.prepared != nil {
                        Button(appLocalized("提取原声讲解")) { error = ""; searchingSpeech = true }
                            .accessibilityIdentifier("production.transcribe")
                    }
                    if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                LazyVStack(spacing: 0) {
                    ForEach(rows) { item in
                        Button { navigate(item) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(item.timestamp).monospacedDigit().foregroundStyle(.secondary).font(.caption)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                                    if !item.spoken { Text(item.kind).font(.caption2).foregroundStyle(.secondary) }
                                }
                            }.contentShape(Rectangle()).padding(.vertical, 6)
                        }
                        .buttonStyle(.plain).disabled(!allowsEditing || media.prepared == nil)
                        .accessibilityLabel(item.timestamp + " · " + item.title)
                        .accessibilityIdentifier("production.entry." + item.id)
                        Divider()
                    }
                }
            }.padding(12)
        }
        .task(id: input) { await reload() }
        .task(id: searchingSpeech) {
            guard searchingSpeech, let prepared = media.prepared else { return }
            defer { if !Task.isCancelled { searchingSpeech = false } }
            let identity = input
            do {
                let project = store.project
                let evidence = try await TutorialRecipeNarration.read(project: project, media: prepared, language: language,
                    recovery: appLocalized("可以在字幕面板导入 SRT，再生成教程草案。"), onProgress: { progress = $0 })
                try Task.checkCancellation()
                guard identity.revision == store.revision, let package = identity.package else { return }
                if evidence.includesRecognition {
                    let duration = prepared.outputDuration
                    let basis = try await Task.detached(priority: .utility) {
                        try TutorialRecipeWorkspace.basis(project: project, package: package,
                            duration: duration, includeOccupied: false)
                    }.value
                    try Task.checkCancellation()
                    temporaryNarration = (basis, identity.language, identity.offline, evidence.cues)
                } else if TutorialRecipeNarration.needsRecognition(cues: evidence.cues, duration: prepared.outputDuration) {
                    error = appLocalized("本次只找到了已有字幕。可检查录音语言和声音设置后重试。")
                }
                indexVersion += 1
            } catch is CancellationError {} catch { self.error = appErrorDescription(error) }
        }
        .onChange(of: store.revision) { searchingSpeech = false; error = "" }
        .onChange(of: media.prepared?.generation) { searchingSpeech = false }
        .onChange(of: language) { searchingSpeech = false; error = "" }
        .onChange(of: offline) { searchingSpeech = false; error = "" }
        .onReceive(NotificationCenter.default.publisher(for: ProductionNarrationIndex.changed)) { note in
            if let url = note.object as? URL, url == package { indexVersion += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .tutorialRecipeDraftDidChange)) { note in
            if let url = note.object as? URL, url == package { hasDraft = TutorialRecipeWorkspace.hasDraft(in: url) }
        }
    }

    @State private var hasCompleteIndex = false

    private func reload() async {
        let identity = input
        guard let package else { catalog = []; hasDraft = false; loaded = identity; return }
        let project = store.project, map = media.prepared?.plan.timelineMap
        let temporary = temporaryNarration
        let result = await Task.detached(priority: .utility) {
            let basis = map.flatMap { try? TutorialRecipeWorkspace.basis(project: project, package: package,
                duration: $0.outputDuration, includeOccupied: false) }
            let index = basis.flatMap { ProductionNarrationIndex.read(in: package, basis: $0, language: identity.language, offline: identity.offline) }
            let recent = temporary.flatMap { entry in
                entry.basis == basis && entry.language == identity.language && entry.offline == identity.offline ? entry.cues : nil
            }
            let rows = ProductionOutlineItem.build(project: project, package: package, map: map, narration: index?.cues ?? recent ?? [])
            let existing = project.timeline.subtitleCues.map { SOPCCardNarration(start: $0.timing.startTime,
                end: $0.timing.endTime, text: $0.text) }.sorted { $0.start < $1.start }
            let complete = index != nil || recent != nil || (map.map { !TutorialRecipeNarration.needsRecognition(cues: existing, duration: $0.outputDuration) } ?? false)
            return (rows, TutorialRecipeWorkspace.hasDraft(in: package), complete)
        }.value
        guard !Task.isCancelled, identity == input else { return }
        (catalog, hasDraft, hasCompleteIndex) = result
        loaded = identity
    }
}
