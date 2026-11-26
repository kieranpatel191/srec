import AppKit
import SwiftUI

/// Settings → AI: which AI the editor talks to, its model and effort, and
/// the connection state of every provider. Everything reads and writes
/// `AgentChatModel.shared`, the same state the AI panel uses.
struct AppSettingsAIPage: View {
    @ObservedObject private var chat = AgentChatModel.shared
    @ObservedObject private var integrations = AgentIntegrations.shared
    @State private var showsAPIKeySheet = false
    @State private var copiedInstructions = false
    @State private var isTestingAPI = false
    @State private var apiProbeStatus: String?
    @State private var apiProbeSucceeded = false

    private static let cliProviders: [AgentChatModel.Provider] = [.codex, .claude, .gemini, .kimi]

    private var currentLLMConfig: TeleprompterLLMConfig {
        let _ = chat.apiBaseURL
        let _ = chat.apiModel
        return TeleprompterAIService.currentConfiguration()
    }

    var body: some View {
        SettingsPageHeader(title: "AI", lead: "AI 剪辑、字幕动效与智能提词器共用这里选好的同一个 AI")
        SettingsGroup {
            SettingsRow("默认 AI", detail: "对话里也可以随时切换", last: chat.provider == nil) {
                SettingsMenu(chat.provider?.title ?? appLocalized("未选择")) {
                    ForEach(AgentChatModel.Provider.allCases) { candidate in
                        Button {
                            if chat.provider == nil { chat.connect(candidate) } else { chat.switchProvider(to: candidate) }
                        } label: {
                            if chat.provider == candidate {
                                Label(candidate.title, systemImage: "checkmark")
                            } else {
                                Text(candidate.title)
                            }
                        }
                        .disabled(!isSelectable(candidate))
                    }
                }
                .disabled(chat.isRunning)
                .accessibilityLabel(appLocalized("默认 AI"))
            }
            if chat.provider != nil {
                SettingsRow("模型", last: efforts.isEmpty) { modelMenu }
                if !efforts.isEmpty {
                    SettingsRow("思考强度", detail: "越高越慢、越仔细", last: true) {
                        AppSegmentedChoice(
                            options: efforts,
                            selection: Binding(
                                get: { currentEffort },
                                set: { chat.setCLIEffort($0) }
                            ),
                            label: { AgentChatModel.effortName($0) },
                            optionMinWidth: 52
                        )
                    }
                }
            }
        }
        SettingsGroup("连接") {
            ForEach(Self.cliProviders) { candidate in
                connectionRow(candidate)
            }
            SettingsRow(
                "API Key",
                detail: currentLLMConfig.isConfigured
                    ? "\(currentLLMConfig.providerShortName) · \(currentLLMConfig.effectiveModel)"
                    : "OpenAI 兼容接口（已连接上方 Codex / Claude / Antigravity / Kimi 时无需额外填写）",
                last: apiProbeStatus == nil
            ) {
                if currentLLMConfig.isConfigured {
                    SettingsStatusPill(text: "已保存", kind: .ok)
                    Button {
                        runQuickConnectionTest()
                    } label: {
                        if isTestingAPI {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text(appLocalized("测试连接"))
                        }
                    }
                    .buttonStyle(.appSheetGhost)
                    .disabled(isTestingAPI)
                }
                Button(appLocalized("设置…")) {
                    showsAPIKeySheet = true
                }
                .buttonStyle(.appSheet)
            }
            if let apiProbeStatus {
                SettingsRow("连接状态", last: true) {
                    Text(apiProbeStatus)
                        .font(.appUI(size: 12))
                        .foregroundStyle(apiProbeSucceeded ? Color.green : EditorTheme.destructiveText)
                        .lineLimit(2)
                }
            }
        }
        SettingsGroup("在其他 AI 里编辑 SREC") {
            ForEach(AgentIntegrations.Target.allCases) { target in
                integrationRow(target)
            }
            SettingsRow("其他 AI", detail: "复制一段安装说明，发给任意支持 MCP 的 AI", last: true) {
                Button(appLocalized(copiedInstructions ? "已复制" : "复制说明")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AgentChatModel.installInstructions, forType: .string)
                    copiedInstructions = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copiedInstructions = false }
                }
                .buttonStyle(.appSheet)
            }
        }
        .onAppear {
            integrations.refresh()
            for candidate in Self.cliProviders
            where chat.isAvailable(candidate) && chat.account(for: candidate) == .unknown {
                chat.refreshAccount(candidate)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            for candidate in Self.cliProviders where chat.account(for: candidate) == .signingIn {
                chat.refreshAccount(candidate)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .srecOpenSettingsAPIKeySheet)) { _ in
            showsAPIKeySheet = true
        }
        .sheet(isPresented: $showsAPIKeySheet) { SettingsAPIKeySheet(chat: chat) }
    }

    private func runQuickConnectionTest() {
        isTestingAPI = true
        apiProbeStatus = nil
        let baseURL = chat.apiBaseURL
        let model = chat.apiModel
        Task { @MainActor in
            defer { isTestingAPI = false }
            do {
                let probe = try await TeleprompterAIService.testConnection(
                    baseURL: baseURL,
                    apiKey: nil,
                    model: model
                )
                apiProbeSucceeded = true
                apiProbeStatus = "✓ \(probe.providerName)（\(probe.model)）响应正常 · \(probe.latencyMs)ms"
            } catch {
                apiProbeSucceeded = false
                apiProbeStatus = error.localizedDescription
            }
        }
    }

    private func isSelectable(_ candidate: AgentChatModel.Provider) -> Bool {
        candidate == .api ? chat.hasStoredKey : chat.isAvailable(candidate)
    }

    // MARK: Model

    @ViewBuilder
    private var modelMenu: some View {
        if chat.provider == .api {
            SettingsMenu(chat.apiModel.isEmpty ? appLocalized("模型") : chat.apiModel) {
                if chat.apiModels.isEmpty {
                    Button(appLocalized("读取模型列表")) { chat.loadAPIModels() }
                } else {
                    ForEach(chat.apiModels, id: \.self) { model in
                        Button(model) {
                            chat.apiModel = model
                            UserDefaults.standard.set(model, forKey: "agent.api.model")
                        }
                    }
                }
            }
            .onAppear { if chat.apiModels.isEmpty, chat.hasStoredKey { chat.loadAPIModels() } }
        } else {
            SettingsMenu(chat.selectedCLIModel.map { model in
                chat.effortLabel.isEmpty ? model.name : "\(model.name) · \(chat.effortLabel)"
            } ?? appLocalized("默认模型")) {
                ForEach(chat.cliModels) { model in
                    Button {
                        chat.selectCLIModel(model)
                    } label: {
                        if chat.selectedCLIModel?.slug == model.slug {
                            Label(model.name, systemImage: "checkmark")
                        } else {
                            Text(model.name)
                        }
                    }
                }
            }
            .disabled(chat.cliModels.isEmpty)
            .onAppear { if chat.provider == .codex, chat.codexModels.isEmpty { chat.loadCodexModels() } }
        }
    }

    private var efforts: [String] {
        guard chat.provider != .api else { return [] }
        return chat.selectedCLIModel?.efforts ?? []
    }

    private var currentEffort: String {
        let effort = chat.cliEffort
        return efforts.contains(effort) ? effort : (chat.selectedCLIModel?.defaultEffort ?? "")
    }

    // MARK: Connections

    private func connectionRow(_ candidate: AgentChatModel.Provider) -> some View {
        let installed = chat.isAvailable(candidate)
        let account = chat.account(for: candidate)
        return SettingsRow(candidate.title, detail: connectionDetail(installed: installed, account: account)) {
            if !installed {
                SettingsStatusPill(text: "未安装", kind: .later)
            } else {
                switch account {
                case .signedIn:
                    SettingsStatusPill(text: "已连接", kind: .ok)
                case .signedOut:
                    SettingsStatusPill(text: "未登录", kind: .missing)
                    Button(appLocalized("登录")) { chat.signIn(candidate) }.buttonStyle(.appSheet)
                case .signingIn:
                    Button(appLocalized("已登录")) { chat.refreshAccount(candidate) }.buttonStyle(.appSheet)
                case .checking, .unknown:
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    // MARK: Other AIs

    private func integrationRow(_ target: AgentIntegrations.Target) -> some View {
        let state = integrations.state(target)
        let detail: String? = switch state {
        case .notInstalled: nil
        case .disconnected: "连接后，在它里面就能直接编辑打开的项目"
        case .outdated: "连接信息过期了，点“更新”"
        case .connected: target.skillFolder == nil ? "已添加 SREC 工具，使用说明随工具一起提供" : "已添加 SREC 工具和技能"
        case .working: "正在处理…"
        case .failed(let message): message
        }
        return SettingsRow(target.title, detail: detail) {
            switch state {
            case .notInstalled:
                SettingsStatusPill(text: "未安装", kind: .later)
            case .disconnected, .failed:
                Button(appLocalized("连接")) { integrations.connect(target) }.buttonStyle(.appSheet)
            case .outdated:
                Button(appLocalized("更新")) { integrations.connect(target) }.buttonStyle(.appSheet)
            case .connected:
                SettingsStatusPill(text: "已连接", kind: .ok)
                Button(appLocalized("移除")) { integrations.disconnect(target) }.buttonStyle(.appSheet)
            case .working:
                ProgressView().controlSize(.small)
            }
        }
        .help(appLocalized("在它自己的用户配置里添加名为 srec 的 MCP 服务器，并安装 srec-editor 技能；使用时 SREC 需要保持打开。"))
    }

    private func connectionDetail(installed: Bool, account: AgentChatModel.CodexAccount) -> String? {
        guard installed else { return nil }
        switch account {
        case .signedIn: return "已登录"
        case .signedOut: return "在终端或浏览器中登录后即可使用"
        case .signingIn: return "完成登录后点“已登录”"
        case .checking, .unknown: return "检查中…"
        }
    }
}

/// The OpenAI-compatible endpoint: address, key (kept in the keychain),
/// model. The same fields the AI panel's setup used.
private struct SettingsAPIKeySheet: View {
    @ObservedObject var chat: AgentChatModel

    /// Common OpenAI-compatible endpoints and a sensible first model.
    static let apiPresets: [(name: String, url: String, model: String)] = [
        ("DeepSeek", "https://api.deepseek.com/v1", "deepseek-chat"),
        ("OpenAI", "https://api.openai.com/v1", "gpt-4.1-mini"),
        ("通义千问（阿里云百炼）", "https://dashscope.aliyuncs.com/compatible-mode/v1", "qwen-plus"),
        ("Kimi（月之暗面）", "https://api.moonshot.cn/v1", "moonshot-v1-8k"),
        ("硅基流动 SiliconFlow", "https://api.siliconflow.cn/v1", "deepseek-ai/DeepSeek-V3"),
        ("智谱 GLM", "https://open.bigmodel.cn/api/paas/v4", "glm-4-flash"),
        ("豆包 / 火山方舟", "https://ark.cn-beijing.volces.com/api/v3", ""),
        ("OpenRouter", "https://openrouter.ai/api/v1", "openai/gpt-4.1-mini"),
        ("本地 Ollama（免 Key）", "http://127.0.0.1:11434/v1", "qwen2.5:7b"),
    ]

    static func presetName(for url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        if trimmed.contains("api.deepseek.com") { return "DeepSeek" }
        return apiPresets.first { trimmed.hasPrefix($0.url) }?.name ?? appLocalized("自定义")
    }
    @Environment(\.dismiss) private var dismiss
    @State private var apiKey = ""
    @State private var isTestingSheet = false
    @State private var sheetTestMessage: String?
    @State private var sheetTestOK = false

    private var isLocalOllamaEndpoint: Bool {
        TeleprompterLLMConfig(baseURL: chat.apiBaseURL, model: chat.apiModel, apiKey: apiKey).isLocalOllama
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("配置大模型 API Key").font(.appUI(size: 17, weight: .semibold))
                Spacer()
                Button { dismiss() } label: { AppLineIcon(kind: .close, size: 16) }
                    .buttonStyle(.editorDismissIcon(size: 28))
                    .accessibilityLabel(appLocalized("关闭"))
            }
            Text("支持所有 OpenAI 兼容接口，同时驱动「隐形提词器 AI 改稿 / 思维导图」与「AI 剪辑」。Key 仅加密保存在本机钥匙串。")
                .font(.appUI(size: 12.5))
                .foregroundStyle(EditorTheme.tertiaryText)
                .padding(.bottom, 8)
            SettingsRow("服务商", detail: "选择常见平台自动填好地址与推荐模型") {
                SettingsMenu(Self.presetName(for: chat.apiBaseURL)) {
                    ForEach(Self.apiPresets, id: \.url) { preset in
                        Button(preset.name) {
                            chat.apiBaseURL = preset.url
                            if !preset.model.isEmpty {
                                chat.apiModel = preset.model
                            }
                            sheetTestMessage = nil
                            if chat.hasStoredKey { chat.loadAPIModels() }
                        }
                    }
                }
            }
            SettingsRow("接口地址") {
                TextField("https://api.deepseek.com/v1", text: $chat.apiBaseURL)
                    .textFieldStyle(.plain).font(.appUI(size: 13))
                    .padding(.horizontal, 10).frame(width: 270, height: 30)
                    .background(EditorTheme.chrome(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            SettingsRow("API Key") {
                SecureField(
                    isLocalOllamaEndpoint
                        ? appLocalized("本地 Ollama 可留空")
                        : (chat.hasStoredKey ? appLocalized("已保存（留空则保持原 Key）") : "sk-…"),
                    text: $apiKey
                )
                .textFieldStyle(.plain).font(.appUI(size: 13))
                .padding(.horizontal, 10).frame(width: 270, height: 30)
                .background(EditorTheme.chrome(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            SettingsRow("模型名称", last: sheetTestMessage == nil) {
                HStack(spacing: 6) {
                    TextField("deepseek-chat / gpt-4.1-mini", text: $chat.apiModel)
                        .textFieldStyle(.plain).font(.appUI(size: 13))
                        .padding(.horizontal, 10).frame(width: 170, height: 30)
                        .background(EditorTheme.chrome(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    if !chat.apiModels.isEmpty {
                        SettingsMenu(appLocalized("选模型")) {
                            ForEach(chat.apiModels, id: \.self) { model in
                                Button(model) { chat.apiModel = model }
                            }
                        }
                    }
                    Button {
                        chat.loadAPIModels(apiKey: apiKey)
                    } label: {
                        if chat.apiModelsState == .checking { ProgressView().controlSize(.mini) } else { Text("读取列表") }
                    }
                    .buttonStyle(.appSheetGhost)
                    .disabled(apiKey.isEmpty && !chat.hasStoredKey && !isLocalOllamaEndpoint)
                }
            }
            if let sheetTestMessage {
                SettingsRow("连通性验证", last: true) {
                    Text(sheetTestMessage)
                        .font(.appUI(size: 12))
                        .foregroundStyle(sheetTestOK ? Color.green : EditorTheme.destructiveText)
                        .lineLimit(2)
                }
            }
            HStack(spacing: 10) {
                if chat.hasStoredKey {
                    Button(appLocalized("删除 Key")) {
                        chat.forgetKey()
                        sheetTestMessage = nil
                    }
                    .buttonStyle(.appSheetGhost)
                }
                Button {
                    testSheetConnection()
                } label: {
                    if isTestingSheet {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text(appLocalized("测试连接"))
                    }
                }
                .buttonStyle(.appSheetGhost)
                .disabled(isTestingSheet || (apiKey.isEmpty && !chat.hasStoredKey && !isLocalOllamaEndpoint))

                Spacer()
                Button(appLocalized("取消")) { dismiss() }.buttonStyle(.appSheet(.ghost, large: true))
                Button(appLocalized("保存配置")) {
                    chat.saveAPIKeyConfiguration(apiKey: apiKey)
                    apiKey = ""
                    dismiss()
                }
                .buttonStyle(.appSheet(.primary, large: true))
                .keyboardShortcut(.defaultAction)
                .disabled(apiKey.isEmpty && !chat.hasStoredKey && !isLocalOllamaEndpoint)
            }
            .padding(.top, 16)
        }
        .padding(.horizontal, 22).padding(.vertical, 18)
        .frame(width: 530)
        .background(EditorTheme.panelSurface)
        .appControlFocusAppearance()
        .onExitCommand { dismiss() }
        .onChange(of: apiKey) { _, key in
            if key.count > 20 { chat.loadAPIModels(apiKey: key) }
        }
    }

    private func testSheetConnection() {
        isTestingSheet = true
        sheetTestMessage = nil
        let baseURL = chat.apiBaseURL
        let model = chat.apiModel
        let typedKey = apiKey
        Task { @MainActor in
            defer { isTestingSheet = false }
            do {
                let probe = try await TeleprompterAIService.testConnection(
                    baseURL: baseURL,
                    apiKey: typedKey.isEmpty ? nil : typedKey,
                    model: model
                )
                sheetTestOK = true
                sheetTestMessage = "✓ 连接成功（\(probe.model) · \(probe.latencyMs)ms）"
            } catch {
                sheetTestOK = false
                sheetTestMessage = error.localizedDescription
            }
        }
    }
}

/// Settings → 快捷键: the editor's real shortcuts, read-only.
struct AppSettingsShortcutsPage: View {
    private struct Entry: Identifiable {
        let action: String
        let keys: [String]
        var id: String { action }
    }

    private let groups: [(String, [Entry])] = [
        ("播放", [
            Entry(action: "播放 / 暂停", keys: ["空格"]),
            Entry(action: "逐帧", keys: ["←", "→"]),
            Entry(action: "前后移动 5 帧", keys: ["⇧←", "⇧→"]),
        ]),
        ("剪辑", [
            Entry(action: "选择 / 切割工具", keys: ["A", "B"]),
            Entry(action: "在播放头切开", keys: ["S"]),
            Entry(action: "波纹删除前 / 后", keys: ["Q", "W"]),
            Entry(action: "删除选中项", keys: ["D", "Delete"]),
            Entry(action: "复制 / 粘贴效果片段", keys: ["⌘C", "⌘V"]),
            Entry(action: "粘贴属性", keys: ["⌘⇧V"]),
        ]),
        ("通用", [
            Entry(action: "让 AI 修改", keys: ["⌘K"]),
            Entry(action: "导出", keys: ["⌘E"]),
            Entry(action: "导出选中的主片段", keys: ["⌥X"]),
            Entry(action: "撤销 / 重做", keys: ["⌘Z", "⌘⇧Z"]),
            Entry(action: "显示 / 隐藏素材面板", keys: ["⌥⌘L"]),
            Entry(action: "导入录屏项目", keys: ["⌥⌘I"]),
            Entry(action: "快捷键速查", keys: ["⌘/"]),
            Entry(action: "设置", keys: ["⌘,"]),
        ]),
    ]

    var body: some View {
        SettingsPageHeader(title: "快捷键", lead: "编辑器里最常用的操作")
        ForEach(groups, id: \.0) { title, entries in
            SettingsGroup(title) {
                ForEach(entries) { entry in
                    SettingsRow(entry.action, last: entry.id == entries.last?.id) {
                        HStack(spacing: 4) {
                            ForEach(entry.keys, id: \.self) { SettingsKeyCap(key: $0) }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(entry.keys.map(appLocalized).joined(separator: " "))
                    }
                }
            }
        }
    }
}
