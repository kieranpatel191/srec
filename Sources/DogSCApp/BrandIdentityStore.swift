import AppKit
import Foundation
import ImageIO
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

/// User-customizable brand signature profile used across AI packaging, openers,
/// chapter pills, lower-thirds, and end cards.
struct BrandIdentityProfile: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var subtitle: String
    /// Optional PNG data URI ("data:image/png;base64,...") so every `.dmhtml`
    /// component remains 100% self-contained and portable across Macs.
    var logoDataURI: String?
    var accentHex: String
    var isBuiltIn: Bool
    var showsSignature: Bool

    static let cleanNoneID = "builtin.none"
    static let sopcPresetID = "builtin.sopc"

    static var cleanNone: Self {
        Self(
            id: cleanNoneID,
            name: "无署名（纯净画面）",
            subtitle: "",
            logoDataURI: nil,
            accentHex: "#5E81F4",
            isBuiltIn: true,
            showsSignature: false
        )
    }

    static var sopcPreset: Self {
        let markBase64 = Data(PackageResources.SceneMark_png).base64EncodedString()
        return Self(
            id: sopcPresetID,
            name: "SOPC",
            subtitle: "智能录屏与内容工作台",
            logoDataURI: "data:image/png;base64,\(markBase64)",
            accentHex: "#ED4E32",
            isBuiltIn: true,
            showsSignature: true
        )
    }

    var displayTitle: String {
        showsSignature ? name : appLocalized("无署名（纯净画面）")
    }
}

@MainActor
final class BrandIdentityStore: ObservableObject {
    static let shared = BrandIdentityStore()

    private static let selectedIDKey = "srec.director.selectedBrandProfileID"
    private let storageURL: URL

    @Published private(set) var customProfiles: [BrandIdentityProfile] = []
    @Published var selectedProfileID: String {
        didSet {
            UserDefaults.standard.set(selectedProfileID, forKey: Self.selectedIDKey)
        }
    }

    var allProfiles: [BrandIdentityProfile] {
        [.cleanNone, .sopcPreset] + customProfiles
    }

    var selectedProfile: BrandIdentityProfile {
        profile(for: selectedProfileID)
    }

    init(storageDirectory: URL? = nil) {
        let base = storageDirectory ?? FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0].appendingPathComponent("SREC/BrandIdentities", isDirectory: true)
        self.storageURL = base.appendingPathComponent("profiles.json")
        self.selectedProfileID = UserDefaults.standard.string(forKey: Self.selectedIDKey)
            ?? BrandIdentityProfile.cleanNoneID
        load()
        if !allProfiles.contains(where: { $0.id == selectedProfileID }) {
            selectedProfileID = BrandIdentityProfile.cleanNoneID
        }
    }

    func profile(for id: String?) -> BrandIdentityProfile {
        guard let id else { return selectedProfile }
        return allProfiles.first(where: { $0.id == id }) ?? .cleanNone
    }

    @discardableResult
    func addCustomProfile(
        name: String,
        subtitle: String = "",
        logoImageURL: URL? = nil,
        logoDataURI: String? = nil,
        accentHex: String = "#3B82F6",
        selectImmediately: Bool = true
    ) throws -> BrandIdentityProfile {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SOPCComparisonError(appLocalized("请填写品牌或署名名称。"))
        }
        let resolvedLogo: String?
        if let logoImageURL {
            resolvedLogo = try Self.encodeLogoDataURI(from: logoImageURL)
        } else {
            resolvedLogo = logoDataURI
        }
        let normalizedHex = Self.normalizeHex(accentHex)
        let created = BrandIdentityProfile(
            id: "custom." + UUID().uuidString.lowercased(),
            name: String(trimmed.prefix(40)),
            subtitle: String(subtitle.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64)),
            logoDataURI: resolvedLogo,
            accentHex: normalizedHex,
            isBuiltIn: false,
            showsSignature: true
        )
        customProfiles.append(created)
        try save()
        if selectImmediately {
            selectedProfileID = created.id
        }
        return created
    }

    func updateProfile(
        id: String,
        name: String,
        subtitle: String,
        logoImageURL: URL? = nil,
        clearLogo: Bool = false,
        accentHex: String
    ) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SOPCComparisonError(appLocalized("请填写品牌或署名名称。"))
        }
        // Editing SOPC forks a customizable copy if the user modifies built-in SOPC,
        // or updates an existing custom profile directly.
        if id == BrandIdentityProfile.sopcPresetID {
            let baseLogo = clearLogo ? nil : BrandIdentityProfile.sopcPreset.logoDataURI
            _ = try addCustomProfile(
                name: trimmed,
                subtitle: subtitle,
                logoImageURL: logoImageURL,
                logoDataURI: baseLogo,
                accentHex: accentHex,
                selectImmediately: true
            )
            return
        }
        guard let index = customProfiles.firstIndex(where: { $0.id == id }) else { return }
        customProfiles[index].name = String(trimmed.prefix(40))
        customProfiles[index].subtitle = String(subtitle.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        customProfiles[index].accentHex = Self.normalizeHex(accentHex)
        if clearLogo {
            customProfiles[index].logoDataURI = nil
        } else if let logoImageURL {
            customProfiles[index].logoDataURI = try Self.encodeLogoDataURI(from: logoImageURL)
        }
        try save()
    }

    func deleteProfile(id: String) throws {
        guard let index = customProfiles.firstIndex(where: { $0.id == id }) else { return }
        customProfiles.remove(at: index)
        if selectedProfileID == id {
            selectedProfileID = BrandIdentityProfile.cleanNoneID
        }
        try save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([BrandIdentityProfile].self, from: data) else {
            customProfiles = []
            return
        }
        customProfiles = decoded.filter { !$0.isBuiltIn }
    }

    private func save() throws {
        let directory = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(customProfiles)
        try data.write(to: storageURL, options: .atomic)
    }

    static func normalizeHex(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        if cleaned.count == 6, Int(cleaned, radix: 16) != nil {
            return "#" + cleaned.uppercased()
        }
        return "#5E81F4"
    }

    static func encodeLogoDataURI(from url: URL) throws -> String {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(
                  src,
                  0,
                  [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: 256,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                  ] as CFDictionary
              ) else {
            throw SOPCComparisonError(appLocalized("无法读取所选品牌图标图片。"))
        }
        let mutable = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(
            mutable as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw SOPCComparisonError(appLocalized("无法编码品牌图标。"))
        }
        CGImageDestinationAddImage(dst, cgImage, nil)
        guard CGImageDestinationFinalize(dst) else {
            throw SOPCComparisonError(appLocalized("无法保存品牌图标。"))
        }
        return "data:image/png;base64," + (mutable as Data).base64EncodedString()
    }
}

/// Compact inline selector + management sheet launcher for Brand Identity Profiles.
struct BrandIdentityPickerBar: View {
    @ObservedObject var brandStore: BrandIdentityStore
    @State private var showsManager = false

    var body: some View {
        HStack(spacing: 10) {
            Picker(appLocalized("品牌署名"), selection: $brandStore.selectedProfileID) {
                ForEach(brandStore.allProfiles) { profile in
                    Text(profile.displayTitle).tag(profile.id)
                }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: 240)
            .accessibilityIdentifier("director.brand.picker")

            if brandStore.selectedProfile.showsSignature,
               let color = HexColor(brandStore.selectedProfile.accentHex) {
                Circle()
                    .fill(Color(red: color.components.red, green: color.components.green, blue: color.components.blue))
                    .frame(width: 10, height: 10)
            }

            Button {
                showsManager = true
            } label: {
                Label(appLocalized("管理署名…"), systemImage: "slider.horizontal.3")
                    .font(.caption)
            }
            .buttonStyle(.link)
            .sheet(isPresented: $showsManager) {
                BrandIdentityManagerSheet(brandStore: brandStore)
            }
        }
    }
}

struct BrandIdentityManagerSheet: View {
    @ObservedObject var brandStore: BrandIdentityStore
    @Environment(\.dismiss) private var dismiss

    @State private var editingID: String?
    @State private var nameDraft = ""
    @State private var subtitleDraft = ""
    @State private var accentColorDraft = Color(red: 0.37, green: 0.51, blue: 0.96)
    @State private var pickedLogoURL: URL?
    @State private var clearLogo = false
    @State private var errorMessage = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(appLocalized("品牌署名管理")).font(.title3.weight(.semibold))
                    Text(appLocalized("可选择无署名、内置 SOPC，或自由新增、修改和删除你的专属频道署名。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(appLocalized("关闭")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(18)

            Divider()

            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(brandStore.allProfiles) { profile in
                        HStack(spacing: 8) {
                            Image(systemName: profile.id == brandStore.selectedProfileID ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(profile.id == brandStore.selectedProfileID ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.displayTitle).font(.subheadline.weight(.medium))
                                if !profile.subtitle.isEmpty {
                                    Text(profile.subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer()
                            if !profile.isBuiltIn {
                                Button(role: .destructive) {
                                    try? brandStore.deleteProfile(id: profile.id)
                                    if editingID == profile.id { startCreatingNew() }
                                } label: {
                                    Image(systemName: "trash").font(.caption)
                                }
                                .buttonStyle(.plain)
                                .help(appLocalized("删除此署名"))
                            }
                        }
                        .padding(8)
                        .background(
                            (editingID == profile.id || (editingID == nil && profile.id == brandStore.selectedProfileID))
                                ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            brandStore.selectedProfileID = profile.id
                            loadIntoEditor(profile)
                        }
                    }
                    Spacer()
                    Button {
                        startCreatingNew()
                    } label: {
                        Label(appLocalized("新建自定义署名"), systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(14)
                .frame(width: 235)

                Divider()

                VStack(alignment: .leading, spacing: 12) {
                    if editingID == BrandIdentityProfile.cleanNoneID {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(appLocalized("纯净无署名模式"), systemImage: "sparkles")
                                .font(.headline)
                            Text(appLocalized("启用后，所有片头、章节、名牌与片尾将自动隐藏品牌徽标槽位，画面保持极简干净。点击左下角「新建自定义署名」可添加你自己的品牌。"))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(.top, 12)
                    } else {
                        Text(editingID == nil ? appLocalized("新建品牌署名") : (editingID == BrandIdentityProfile.sopcPresetID ? appLocalized("基于 SOPC 另存自定义署名") : appLocalized("编辑品牌署名")))
                            .font(.headline)

                        TextField(appLocalized("品牌 / 频道名称（必填）"), text: $nameDraft)
                            .textFieldStyle(.roundedBorder)

                        TextField(appLocalized("副标题 / 账号 ID（选填）"), text: $subtitleDraft)
                            .textFieldStyle(.roundedBorder)

                        ColorPicker(appLocalized("品牌强调色"), selection: $accentColorDraft, supportsOpacity: false)

                        HStack(spacing: 10) {
                            Button(appLocalized("选择透明 Logo 图片…")) {
                                chooseLogoFile()
                            }
                            if let pickedLogoURL {
                                Text(pickedLogoURL.lastPathComponent)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            if pickedLogoURL != nil || (editingID != nil && !clearLogo) {
                                Button(appLocalized("移除图标")) {
                                    pickedLogoURL = nil
                                    clearLogo = true
                                }
                                .buttonStyle(.link)
                                .font(.caption)
                            }
                        }

                        if !errorMessage.isEmpty {
                            Text(errorMessage).font(.caption).foregroundStyle(.red)
                        }

                        HStack {
                            Spacer()
                            Button(editingID == nil || editingID == BrandIdentityProfile.sopcPresetID ? appLocalized("保存并启用") : appLocalized("保存修改")) {
                                saveEditorChanges()
                            }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                        }
                    }
                    Spacer()
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 600, height: 400)
        .onAppear {
            loadIntoEditor(brandStore.selectedProfile)
        }
    }

    private func startCreatingNew() {
        editingID = nil
        nameDraft = ""
        subtitleDraft = ""
        accentColorDraft = Color(red: 0.37, green: 0.51, blue: 0.96)
        pickedLogoURL = nil
        clearLogo = false
        errorMessage = ""
    }

    private func loadIntoEditor(_ profile: BrandIdentityProfile) {
        editingID = profile.id
        nameDraft = profile.showsSignature ? profile.name : ""
        subtitleDraft = profile.subtitle
        if let hex = HexColor(profile.accentHex) {
            let c = hex.components
            accentColorDraft = Color(red: c.red, green: c.green, blue: c.blue)
        }
        pickedLogoURL = nil
        clearLogo = false
        errorMessage = ""
    }

    private func chooseLogoFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .webP]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            pickedLogoURL = url
            clearLogo = false
        }
    }

    private func hexString(from color: Color) -> String {
        guard let cg = NSColor(color).usingColorSpace(.sRGB) else { return "#5E81F4" }
        let r = Int((cg.redComponent * 255).rounded())
        let g = Int((cg.greenComponent * 255).rounded())
        let b = Int((cg.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", min(max(r, 0), 255), min(max(g, 0), 255), min(max(b, 0), 255))
    }

    private func saveEditorChanges() {
        errorMessage = ""
        let hex = hexString(from: accentColorDraft)
        do {
            if let editingID, editingID != BrandIdentityProfile.cleanNoneID {
                try brandStore.updateProfile(
                    id: editingID,
                    name: nameDraft,
                    subtitle: subtitleDraft,
                    logoImageURL: pickedLogoURL,
                    clearLogo: clearLogo,
                    accentHex: hex
                )
                self.editingID = brandStore.selectedProfileID
            } else {
                let created = try brandStore.addCustomProfile(
                    name: nameDraft,
                    subtitle: subtitleDraft,
                    logoImageURL: pickedLogoURL,
                    accentHex: hex,
                    selectImmediately: true
                )
                self.editingID = created.id
            }
            pickedLogoURL = nil
        } catch {
            errorMessage = appErrorDescription(error)
        }
    }
}
