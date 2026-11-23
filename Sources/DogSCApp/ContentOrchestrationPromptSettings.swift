import CryptoKit
import Foundation
import SwiftUI

/// The editable editorial contract used by the four content modes.
///
/// These prompts are deliberately kept outside a project package. They are a
/// user's local working preference, while a generated plan stores the exact
/// brief that was used for that pass. This keeps old projects reproducible and
/// lets the user improve the next pass without rewriting existing timelines.
enum SRECOrchestrationPromptSettings {
    static let storageKey = "srec.content-orchestration.prompt-settings.v1"
    static let didChangeNotification = Notification.Name("srec.content-orchestration.prompt-settings-did-change")
    private static let revisionKey = "_revision"
    private static let updatedAtKey = "_updatedAt"

    struct Snapshot: Equatable, Sendable {
        let revision: Int
        let mode: SRECContentMode
        let globalPrompt: String
        let modePrompt: String
        let userPrompt: String
        let mergedPrompt: String
        let digest: String
    }

    static let defaultGlobalPrompt = "以清晰、克制、证据驱动的方式组织内容。优先保留真实讲解和画面证据，避免装饰性包装、重复字幕和过度运镜。所有建议先进入预览，用户确认后才应用。"

    static let defaultModePrompts: [SRECContentMode: String] = [
        .tutorial: "围绕可执行步骤和教学顺序组织。章节用于定位，步骤标签只标注真实操作，片尾回顾关键结论。",
        .productIntroduction: "先用一句话说明价值，再展示问题、产品能力和真实结果，最后给出明确下一步。包装服务于理解，不堆叠卖点。",
        .projectIntroduction: "围绕背景、问题、方案、架构或流程、成果和下一步组织。用真实项目证据支撑标题，避免空泛宣传。",
        .talkingHead: "围绕口播主题和表达节奏组织。保留自然停顿，使用简洁字幕、少量讲者信息和必要的屏幕证据，避免频繁切换。",
    ]

    /// Short, user-facing starting points for the one-line brief in the
    /// recording completion sheet. These stay separate from mode rules so
    /// ordinary users never mistake policy text for a request they must edit.
    static let defaultUserPrompts: [SRECContentMode: String] = [
        .tutorial: "突出关键操作，保留自然讲解，片尾总结本期要点",
        .productIntroduction: "先讲清用户为什么需要它，再展示最有说服力的功能和结果",
        .projectIntroduction: "讲清项目背景、解决方案、关键架构和最终成果",
        .talkingHead: "保留口播的自然感，突出观点，少用装饰和频繁运镜",
    ]

    static func defaultUserPrompt(for mode: SRECContentMode) -> String {
        defaultUserPrompts[mode] ?? "保持内容清晰、自然、克制"
    }

    static var globalPrompt: String {
        let value = storedValues()["global"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? defaultGlobalPrompt : value
    }

    static func prompt(for mode: SRECContentMode) -> String {
        let value = storedValues()[mode.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? defaultModePrompts[mode] ?? "" : value
    }

    static func semanticPrompt(for mode: SRECContentMode, userPrompt: String) -> String {
        let user = userPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts = [globalPrompt, "当前内容模式规则：\(prompt(for: mode))"]
        if !user.isEmpty { parts.append("本次用户要求：\(user)") }
        return parts.joined(separator: "\n")
    }

    /// Captures the exact prompt inputs used for one planning pass. The digest
    /// is stored in the orchestration envelope so a future review can tell
    /// whether a result was produced with a different local skill profile.
    static func snapshot(for mode: SRECContentMode, userPrompt: String) -> Snapshot {
        let global = globalPrompt
        let modePrompt = prompt(for: mode)
        let user = userPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let merged = semanticPrompt(for: mode, userPrompt: user)
        let digest = SHA256.hash(data: Data(merged.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return Snapshot(revision: revision, mode: mode, globalPrompt: global,
                        modePrompt: modePrompt, userPrompt: user,
                        mergedPrompt: merged, digest: digest)
    }

    static var revision: Int {
        Int(storedValues()[revisionKey] ?? "0") ?? 0
    }

    static func saveGlobalPrompt(_ value: String) {
        update { $0["global"] = value }
    }

    static func savePrompt(_ value: String, for mode: SRECContentMode) {
        update { $0[mode.rawValue] = value }
    }

    static func resetGlobalPrompt() {
        saveGlobalPrompt(defaultGlobalPrompt)
    }

    static func resetPrompt(for mode: SRECContentMode) {
        savePrompt(defaultModePrompts[mode] ?? "", for: mode)
    }

    static func resetAll() {
        UserDefaults.standard.removeObject(forKey: storageKey)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    private static func storedValues() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: storageKey) as? [String: String] ?? [:]
    }

    private static func update(_ change: (inout [String: String]) -> Void) {
        var values = storedValues()
        let original = values
        change(&values)
        guard values != original else { return }
        values[revisionKey] = String((Int(original[revisionKey] ?? "0") ?? 0) + 1)
        values[updatedAtKey] = ISO8601DateFormatter().string(from: Date())
        UserDefaults.standard.set(values, forKey: storageKey)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }
}

/// A compact settings page for the prompt contract behind automatic editing.
/// The user can tune one mode at a time while the shared guardrails remain
/// visible, so the editor never feels like it has hidden AI behavior.
struct AppSettingsOrchestrationPromptsPage: View {
    @State private var selectedMode: SRECContentMode = .tutorial
    @State private var globalPrompt = ""
    @State private var modePrompt = ""
    @State private var savedMessage = ""

    var body: some View {
        SettingsPageHeader(title: "内容编排", lead: "调整四种内容模式背后的编辑逻辑和提示词")
        SettingsGroup("通用规则") {
            promptEditor(
                title: "共同编辑准则",
                detail: "四种模式都会遵守。用于控制节奏、证据、包装密度和确认边界。",
                text: $globalPrompt,
                identifier: "settings.orchestration.global-prompt"
            )
            HStack {
                Text(appLocalized("修改会自动保存到本机"))
                    .font(.appUI(size: 12.5))
                    .foregroundStyle(EditorTheme.tertiaryText)
                Spacer()
                Button(appLocalized("恢复默认")) { SRECOrchestrationPromptSettings.resetGlobalPrompt(); load() }
                    .buttonStyle(.appSheetGhost)
            }
            .padding(.vertical, 8)
        }

        SettingsGroup("模式规则") {
            SettingsRow("内容模式", detail: selectedMode.description) {
                SettingsMenu(selectedMode.title) {
                    ForEach(SRECContentMode.allCases) { mode in
                        Button {
                            selectedMode = mode
                            modePrompt = SRECOrchestrationPromptSettings.prompt(for: mode)
                        } label: {
                            if selectedMode == mode {
                                Label(mode.title, systemImage: "checkmark")
                            } else {
                                Text(mode.title)
                            }
                        }
                    }
                }
                .accessibilityLabel(appLocalized("内容模式"))
            }
            promptEditor(
                title: "模式提示词",
                detail: "只影响当前模式。写清楚应该突出什么、舍弃什么，以及包装的克制度。",
                text: $modePrompt,
                identifier: "settings.orchestration.mode-prompt"
            )
            HStack {
                Text(appLocalized("当前模式的规则会注入本次 AI 编排"))
                    .font(.appUI(size: 12.5))
                    .foregroundStyle(EditorTheme.tertiaryText)
                Spacer()
                Button(appLocalized("恢复此模式默认")) {
                    SRECOrchestrationPromptSettings.resetPrompt(for: selectedMode)
                    load()
                }
                .buttonStyle(.appSheetGhost)
            }
            .padding(.vertical, 8)
        }

        SettingsGroup("技能能力") {
            let skill = SRECContentSkillRegistry.skill(for: selectedMode)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(skill.title).font(.appUI(size: 14, weight: .medium))
                    Text("v\(skill.version)").font(.appUI(size: 11.5, design: .monospaced))
                        .foregroundStyle(EditorTheme.tertiaryText)
                    Spacer()
                }
                Text(skill.summary)
                    .font(.appUI(size: 12.5))
                    .foregroundStyle(EditorTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    ForEach(Array(skill.beatOrder.enumerated()), id: \.offset) { _, beat in
                        Text(beatLabel(beat))
                            .font(.appUI(size: 11.5, weight: .medium))
                            .foregroundStyle(EditorTheme.secondaryText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(EditorTheme.chrome(0.06), in: Capsule())
                    }
                }
                Text(String(format: appLocalized("原生保底：%@ · 可选插件：%@"),
                            skill.nativeFallback.label,
                            skill.optionalPluginIDs.isEmpty ? appLocalized("无") : skill.optionalPluginIDs.joined(separator: "、")))
                    .font(.appUI(size: 12))
                    .foregroundStyle(EditorTheme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 10)
        }

        SettingsGroup("生效方式") {
            Text(appLocalized("新建整理方案时，SREC 会把通用规则、当前模式规则和你在录制完成页写的整体要求合并后交给本机 AI。已经生成的方案保留当时的提示词，不会被这里的修改悄悄重写。"))
                .font(.appUI(size: 13))
                .foregroundStyle(EditorTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 10)
        }
        .onAppear { load() }
        .onChange(of: globalPrompt) { _, value in
            guard !value.isEmpty else { return }
            SRECOrchestrationPromptSettings.saveGlobalPrompt(value)
            savedMessage = appLocalized("已保存")
        }
        .onChange(of: modePrompt) { _, value in
            guard !value.isEmpty else { return }
            SRECOrchestrationPromptSettings.savePrompt(value, for: selectedMode)
            savedMessage = appLocalized("已保存")
        }
    }

    private func promptEditor(title: String, detail: String, text: Binding<String>, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(appLocalized(title)).font(.appUI(size: 14, weight: .medium))
                    Text(appLocalized(detail)).font(.appUI(size: 12.5)).foregroundStyle(EditorTheme.tertiaryText)
                }
                Spacer()
                if !savedMessage.isEmpty {
                    Text(savedMessage).font(.appUI(size: 12)).foregroundStyle(EditorTheme.tertiaryText)
                }
            }
            TextEditor(text: text)
                .font(.appUI(size: 13))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 88, maxHeight: 126)
                .background(EditorTheme.chrome(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(EditorTheme.chrome(0.09), lineWidth: 1))
                .accessibilityIdentifier(identifier)
        }
        .padding(.vertical, 10)
    }

    private func load() {
        globalPrompt = SRECOrchestrationPromptSettings.globalPrompt
        modePrompt = SRECOrchestrationPromptSettings.prompt(for: selectedMode)
        savedMessage = ""
    }

    private func beatLabel(_ beat: SRECBeatKind) -> String {
        switch beat {
        case .hook: return appLocalized("开场")
        case .problem: return appLocalized("问题")
        case .context: return appLocalized("背景")
        case .demo: return appLocalized("演示")
        case .step: return appLocalized("步骤")
        case .evidence: return appLocalized("证据")
        case .benefit: return appLocalized("收益")
        case .recap: return appLocalized("回顾")
        case .callToAction: return appLocalized("下一步")
        case .outro: return appLocalized("片尾")
        }
    }
}
