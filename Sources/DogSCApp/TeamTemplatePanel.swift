import RecorderCore
import SwiftUI

struct TeamTemplatePanel: View {
    @ObservedObject var store: EditorStore
    let package: URL
    let mode: TeamTemplateMode
    let outputDuration: Double
    let onInsert: (UUID) -> Void
    let onCancel: () -> Void
    @AppStorage("srec.plugins.remotion") private var enabled = false
    @State private var templates: [TeamTemplate] = []
    @State private var picked: UUID?
    @State private var props: [String:String] = [:]
    @State private var saved: [String:String] = [:]
    @State private var message = ""
    @State private var task: Task<Void, Never>?

    private var selected: TeamTemplate? { templates.first { $0.id == picked } }
    private var clip: VideoClip? {
        if case .edit(let id) = mode { return store.project.timeline.videoClips.first { $0.id == id } }
        return nil
    }
    private var isEditing: Bool { if case .edit = mode { return true }; return false }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(appLocalized("团队模板")).font(.headline)
                if case .create(let anchor) = mode {
                    Text(String(format: appLocalized("从 %@ 开始"), SOPCPackagingPanel.clock(anchor)))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    if !templates.isEmpty {
                        Picker(appLocalized("选择模板"), selection: $picked) {
                            ForEach(templates) { item in Text(item.name).tag(Optional(item.id)) }
                        }.accessibilityIdentifier("team.template.picker")
                    }
                    Button(appLocalized("导入团队模板…"), action: importTemplate)
                        .disabled(!enabled || task != nil)
                } else if let selected {
                    Text(selected.name).font(.subheadline)
                }
                if let selected {
                    ForEach(selected.fields) { field in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(field.label).font(.caption).foregroundStyle(.secondary)
                            if field.type == .color {
                                EditorColorWell(title: field.label, value: HexColor(props[field.key] ?? field.defaultValue) ?? .white) {
                                    props[field.key] = $0.hexString
                                }
                            } else {
                                TextField(field.label, text: Binding(get: { props[field.key] ?? field.defaultValue },
                                                                     set: { props[field.key] = $0 }), axis: .vertical)
                                    .textFieldStyle(.roundedBorder).lineLimit(1...5)
                            }
                        }.accessibilityIdentifier("team.template.field." + field.key)
                    }.disabled(!enabled || task != nil)
                }
                if let task {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(appLocalized("正在渲染…")).font(.caption)
                        Spacer()
                        Button(appLocalized("取消操作")) { task.cancel() }
                    }
                } else {
                    HStack {
                        if !isEditing { Button(appLocalized("取消"), action: onCancel) }
                        Spacer()
                        Button(appLocalized(isEditing ? "应用修改" : "插入片段"), action: apply)
                            .buttonStyle(.borderedProminent)
                            .disabled(selected == nil || !enabled || (isEditing && saved == props))
                            .accessibilityIdentifier("team.template.apply")
                    }
                }
                if !enabled { Text(appLocalized("在设置中启用 Remotion 后可编辑团队模板。")).font(.caption).foregroundStyle(.secondary) }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            }.padding(14)
        }
        .accessibilityIdentifier("team.template.inspector")
        .onAppear { load() }
        .onChange(of: mode) { _,_ in task?.cancel(); load() }
        .onChange(of: clip?.sourcePath) { _,_ in load() }
        .onChange(of: picked) { _,_ in if !isEditing { props = selected?.defaults ?? [:] } }
        .onChange(of: enabled) { _, active in if !active { task?.cancel() } }
        .onDisappear { task?.cancel() }
    }

    private func load(preferred: UUID? = nil) {
        message = ""
        do {
            if isEditing {
                guard let clip else { throw SOPCComparisonError(appLocalized("无法读取团队模板片段。")) }
                let state = try TeamTemplateLibrary.details(clip: clip, package: package)
                templates = [state.template]
                picked = state.template.id
                props = state.props
                saved = state.props
            } else {
                templates = try TeamTemplateLibrary.templates()
                picked = preferred ?? templates.first?.id
                props = selected?.defaults ?? [:]
            }
        } catch {
            templates = []; picked = nil; props = [:]
            message = appErrorDescription(error)
        }
    }

    private func importTemplate() {
        TeamTemplateLibrary.importFromFinder { result in
            switch result {
            case .success(let item): load(preferred: item.id)
            case .failure(let error): message = appErrorDescription(error)
            }
        }
    }

    private func apply() {
        guard enabled, let template = selected, task == nil else { return }
        let appliedMode = mode, values = props
        message = ""
        task = Task { @MainActor in
            defer { task = nil }
            do {
                let id = try await TeamTemplateLibrary.apply(appliedMode, template: template, props: values, store: store,
                                                             package: package, outputDuration: outputDuration) {
                    try Task.checkCancellation()
                    guard enabled else { throw CancellationError() }
                    if case .edit(let id) = appliedMode, store.selection != .videoClip(id) { throw CancellationError() }
                }
                if case .create = appliedMode { onInsert(id) } else { load() }
            } catch is CancellationError { message = appLocalized("操作已取消。") }
            catch { message = appErrorDescription(error) }
        }
    }
}
