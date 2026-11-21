import AppKit
import SwiftUI

struct EditingExtensionsSettings: View {
    @AppStorage("srec.plugins.hyperFrames") private var motion = true
    @AppStorage("srec.plugins.openMotion") private var studio = true
    @AppStorage("srec.plugins.autoEditor") private var pauseEditing = false
    @AppStorage("srec.plugins.remotion") private var teams = false
    @AppStorage("srec.plugins.whisper") private var whisper = false
    @ObservedObject private var model = WhisperModelInstallation.shared
    @State private var message = ""

    var body: some View {
        SettingsPageHeader(title: "扩展", lead: "按需开启。已插入的片段会随工程保存。")
        SettingsGroup("包装") {
            row("动态包装", "章节过场、品牌总结和对照卡 · HyperFrames", $motion)
            row("片段深度编辑", "为动态包装片段打开 OpenMotion", $studio)
                .disabled(!motion)
            row("团队模板", "导入团队的 React 品牌模板 · Remotion", $teams, last: !teams)
            if teams {
                SettingsRow("品牌模板包", detail: "选择团队提供的已构建模板文件夹", last: true) {
                    Link(appLocalized("许可说明"), destination: URL(string: "https://www.remotion.dev/docs/license/faq")!)
                    Button(appLocalized("导入模板…")) {
                        model.message = ""
                        TeamTemplateLibrary.importFromFinder { result in
                            switch result {
                            case .success(let template): message = String(format: appLocalized("已导入「%@」"), template.name)
                            case .failure(let error): message = appErrorDescription(error)
                            }
                        }
                    }.accessibilityIdentifier("extensions.team.import")
                }
            }
        }
        SettingsGroup("剪辑与字幕") {
            row("停顿剪辑", "挑选安静片段，试听后决定是否剪去 · Auto-Editor", $pauseEditing)
            SettingsRow("离线字幕", detail: "whisper.cpp · 多语言 Base 模型，约 60 MB", last: true) {
                if let received = model.received {
                    let total = Double(WhisperCaptionPlugin.size)
                    let transfer = String(format: "%.1f / %.1f MB", Double(received) / 1_000_000, total / 1_000_000)
                    VStack(alignment: .trailing, spacing: 3) {
                        ProgressView(value: Double(received), total: total).progressViewStyle(.linear)
                        Text(verbatim: transfer).font(.caption.monospacedDigit())
                    }
                    .frame(width: 106)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(appLocalized("离线字幕模型下载进度"))
                    .accessibilityValue(transfer)
                    .accessibilityIdentifier("extensions.whisper.progress")
                    Button(appLocalized("取消下载")) { model.cancel() }
                } else if model.installed {
                    Toggle(appLocalized("离线字幕"), isOn: $whisper).labelsHidden().toggleStyle(.switch)
                        .accessibilityIdentifier("extensions.whisper.toggle")
                } else {
                    Button(appLocalized("下载并启用")) {
                        message = ""
                        model.start()
                    }
                        .accessibilityIdentifier("extensions.whisper.download")
                }
            }
        }
        let status = model.message.isEmpty ? message : model.message
        if !status.isEmpty {
            Text(verbatim: status).font(.callout).foregroundStyle(.secondary)
                .accessibilityIdentifier("extensions.status")
        }
    }

    private func row(_ title: String, _ detail: String, _ value: Binding<Bool>, last: Bool = false) -> some View {
        SettingsRow(title, detail: detail, last: last) {
            Toggle(appLocalized(title), isOn: value).labelsHidden().toggleStyle(.switch)
        }
    }
}

@MainActor
private final class WhisperModelInstallation: ObservableObject {
    static let shared = WhisperModelInstallation()
    @Published private(set) var installed = WhisperCaptionPlugin.installed
    @Published private(set) var received: Int64?
    @Published var message = ""
    private var task: Task<Void, Never>?

    func start() {
        guard task == nil, !installed else { return }
        message = ""
        received = 0
        task = Task {
            defer {
                task = nil
                received = nil
            }
            do {
                try await WhisperCaptionPlugin.install { [weak self] bytes in self?.received = bytes }
                installed = true
                UserDefaults.standard.set(true, forKey: "srec.plugins.whisper")
                message = appLocalized("离线字幕已就绪。可在编辑器的字幕页从原声生成。")
            } catch {
                if !Task.isCancelled { message = appErrorDescription(error) }
            }
        }
    }

    func cancel() {
        task?.cancel()
    }
}
