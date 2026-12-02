import AppKit
import Combine
import CryptoKit
import Foundation
import Sparkle
import SwiftUI

// MARK: - Manifest & Cryptographic Verification

struct AppUpdateManifest: Codable, Equatable, Sendable {
    let name: String
    let version: String
    let build: String
    let releaseDate: String
    let minOS: String
    let url: String
    let dmgUrl: String
    let appcastUrl: String
    let size: Int64
    let sha256: String
    let ed25519Signature: String
    let publicKey: String
    let highlights: [String]
    let releaseNotesMarkdown: String?

    var buildNumber: Int {
        Int(build) ?? 0
    }
}

enum AppUpdateEnvironmentStatus: Equatable, Sendable {
    case ready
    case developmentBuild
    case readOnlyVolume(path: String)
    case appTranslocation(path: String)
    case permissionDenied(parentPath: String)
    case missingConfiguration

    var canInstallInPlace: Bool {
        self == .ready
    }

    var isReadOnlyOrPermissionDegraded: Bool {
        switch self {
        case .readOnlyVolume, .appTranslocation, .permissionDenied:
            return true
        case .ready, .developmentBuild, .missingConfiguration:
            return false
        }
    }

    var degradedTitle: String? {
        switch self {
        case .readOnlyVolume:
            return appLocalized("当前在只读镜像中运行，无法直接覆盖更新")
        case .appTranslocation:
            return appLocalized("当前处于系统隔离只读路径，无法自动更新")
        case .permissionDenied:
            return appLocalized("当前安装目录缺少写入权限，无法直接替换")
        case .developmentBuild:
            return appLocalized("当前为本地开发构建")
        case .missingConfiguration:
            return appLocalized("未配置更新源公钥或地址")
        case .ready:
            return nil
        }
    }

    var degradedDetail: String? {
        switch self {
        case .readOnlyVolume:
            return appLocalized("请先退出并把 SREC.app 拖入「应用程序」文件夹后再打开，或前往官网手动下载新版。")
        case .appTranslocation:
            return appLocalized("macOS 将未移动的应用放进了随机只读路径。请把 SREC.app 移到「应用程序」文件夹后重新启动。")
        case .permissionDenied(let parentPath):
            return String(format: appLocalized("当前账号对 %@ 没有写入权限。你可以将 SREC 移动到用户「应用程序」目录，或直接从官网下载新版覆盖。"), parentPath)
        case .developmentBuild:
            return appLocalized("开发版（local.srec.app.dev）不会自动覆盖正式版，仍可在线查看最新版本与更新说明。")
        case .missingConfiguration:
            return appLocalized("请从官网 srec.sopc.club 重新下载完整签名版本。")
        case .ready:
            return nil
        }
    }
}

enum AppUpdateEnvironmentEvaluator {
    static func evaluate(
        bundlePath: String,
        bundleIdentifier: String?,
        formalBundleIdentifier: String,
        feedURL: String?,
        publicEDKey: String?,
        fileManager: FileManager = .default
    ) -> AppUpdateEnvironmentStatus {
        let normalized = URL(fileURLWithPath: bundlePath).standardizedFileURL.path
        if normalized.contains("/AppTranslocation/") {
            return .appTranslocation(path: normalized)
        }
        if normalized.hasPrefix("/Volumes/") {
            return .readOnlyVolume(path: normalized)
        }
        guard bundleIdentifier == formalBundleIdentifier else {
            return .developmentBuild
        }
        guard let feedURL, !feedURL.isEmpty,
              let publicEDKey, !publicEDKey.isEmpty else {
            return .missingConfiguration
        }
        let parentPath = URL(fileURLWithPath: normalized).deletingLastPathComponent().path
        if !fileManager.isWritableFile(atPath: parentPath) {
            return .permissionDenied(parentPath: parentPath)
        }
        return .ready
    }
}

enum AppUpdateCryptoVerifier {
    /// Verifies both SHA-256 digest and Ed25519 signature over the exact archive bytes
    /// (Sparkle 2 signs raw archive bytes with Ed25519).
    static func verify(
        data: Data,
        expectedSHA256Hex: String,
        expectedEd25519SignatureBase64: String,
        publicKeyBase64: String
    ) -> Bool {
        let digest = SHA256.hash(data: data)
        let actualHex = digest.map { String(format: "%02x", $0) }.joined()
        guard actualHex.caseInsensitiveCompare(expectedSHA256Hex.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame else {
            return false
        }
        guard let pubKeyData = Data(base64Encoded: publicKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              let sigData = Data(base64Encoded: expectedEd25519SignatureBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubKeyData) else {
            return false
        }
        return publicKey.isValidSignature(sigData, for: data)
    }
}

enum AppUpdateVersionComparator {
    static func isNewer(
        candidateVersion: String,
        candidateBuild: String,
        currentVersion: String,
        currentBuild: String
    ) -> Bool {
        if let cBuild = Int(candidateBuild), let curBuild = Int(currentBuild), cBuild != curBuild {
            return cBuild > curBuild
        }
        let cParts = candidateVersion.split(separator: ".").map { Int($0) ?? 0 }
        let curParts = currentVersion.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(cParts.count, curParts.count)
        for index in 0..<count {
            let lhs = index < cParts.count ? cParts[index] : 0
            let rhs = index < curParts.count ? curParts[index] : 0
            if lhs != rhs { return lhs > rhs }
        }
        return false
    }
}

// MARK: - State Machine

enum AppUpdateState: Equatable {
    case idle
    case checking(userInitiated: Bool)
    case upToDate(checkedAt: Date)
    case available(version: String, build: String, highlights: [String])
    case downloading(version: String, progress: Double?)
    case extracting(version: String)
    case readyToInstall(version: String)
    case relaunching(version: String)
    case readOnlyDegraded(status: AppUpdateEnvironmentStatus)
    case failed(message: String)

    var statusText: String {
        switch self {
        case .idle:
            return appLocalized("随时可检查来自 srec.sopc.club 的最新正式版")
        case .checking(let manual):
            return manual ? appLocalized("正在检查更新…") : appLocalized("正在后台静默检查更新…")
        case .upToDate:
            return appLocalized("当前已是最新版本")
        case .available(let version, _, _):
            return String(format: appLocalized("发现新版本 v%@，可立即下载并安装"), version)
        case .downloading(let version, let progress):
            if let progress {
                let pct = Int((progress * 100).rounded())
                return String(format: appLocalized("正在后台下载 v%@（%d%%）…"), version, pct)
            }
            return String(format: appLocalized("正在后台下载 v%@…"), version)
        case .extracting(let version):
            return String(format: appLocalized("正在校验 Ed25519 签名并解压 v%@…"), version)
        case .readyToInstall(let version):
            return String(format: appLocalized("v%@ 已就绪，确认后将保存当前进度并重启安装"), version)
        case .relaunching(let version):
            return String(format: appLocalized("正在保存工作状态并重启安装 v%@…"), version)
        case .readOnlyDegraded(let status):
            return status.degradedTitle ?? appLocalized("当前环境不支持原地自动更新")
        case .failed(let message):
            return message
        }
    }
}

// MARK: - Main Auto-Updater Controller

/// Owns SREC's self-hosted Sparkle 2 + Ed25519 auto-update lifecycle (`https://srec.sopc.club/updater/`).
@MainActor
final class AppUpdateController: NSObject, ObservableObject {
    static let shared = AppUpdateController()

    nonisolated static let formalBundleIdentifier = "local.srec.app"
    nonisolated static let officialWebsiteURL = URL(string: "https://srec.sopc.club")!
    nonisolated static let appcastURL = URL(string: "https://srec.sopc.club/updater/appcast.xml")!
    nonisolated static let latestManifestURL = URL(string: "https://srec.sopc.club/updater/latest.json")!
    nonisolated static let embeddedPublicEDKey = "sTYzkvkO0wMEWinFkHSD1JG507UWgj8fOIEq0HfaqoE="

    private static let lastLaunchedVersionKey = "srec.updater.lastLaunchedVersion"
    private static let lastLaunchedBuildKey = "srec.updater.lastLaunchedBuild"
    private static let cachedReleaseNotesKey = "srec.updater.cachedReleaseNotes"

    @Published private(set) var isReady = false
    @Published private(set) var automaticallyChecksForUpdates = true
    @Published private(set) var state: AppUpdateState = .idle
    @Published private(set) var environmentStatus: AppUpdateEnvironmentStatus = .developmentBuild
    @Published private(set) var latestManifest: AppUpdateManifest?
    @Published private(set) var postUpdateReleaseNotes: PostUpdateReleaseNotesPayload?

    private var updaterController: SPUStandardUpdaterController?
    private var didStart = false
    private var canPerformAutomaticUpdateHandler: (() -> Bool)?
    private var prepareForRelaunchHandler: (() -> Void)?
    private var pendingImmediateInstallBox: ImmediateInstallBox?
    private var silentLaunchCheckTask: Task<Void, Never>?
    private var manifestFetchTask: Task<Void, Never>?
    private var releaseNotesWindowController: AppUpdateReleaseNotesWindowController?

    private override init() {
        super.init()
        refreshEnvironmentStatus()
    }

    var currentShortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    var currentBuildVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    var currentVersionDescription: String {
        String(format: appLocalized("%@（%@）"), currentShortVersion, currentBuildVersion)
    }

    var isFormalRelease: Bool {
        environmentStatus == .ready
    }

    var availabilityDescription: String {
        switch environmentStatus {
        case .ready:
            return automaticallyChecksForUpdates
                ? appLocalized("已开启静默检查（源：srec.sopc.club），使用 Ed25519 非对称签名与 SHA-256 双重校验。")
                : appLocalized("已关闭自动检查；随时可手动检查并直接下载安装新版。")
        default:
            return environmentStatus.degradedDetail ?? ""
        }
    }

    func configureLifecycleHandlers(
        canPerformAutomaticUpdate: @escaping () -> Bool,
        prepareForRelaunch: @escaping () -> Void
    ) {
        self.canPerformAutomaticUpdateHandler = canPerformAutomaticUpdate
        self.prepareForRelaunchHandler = prepareForRelaunch
    }

    func refreshEnvironmentStatus() {
        environmentStatus = AppUpdateEnvironmentEvaluator.evaluate(
            bundlePath: Bundle.main.bundlePath,
            bundleIdentifier: Bundle.main.bundleIdentifier,
            formalBundleIdentifier: Self.formalBundleIdentifier,
            feedURL: Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
            publicEDKey: Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        )
        if environmentStatus.isReadOnlyOrPermissionDegraded {
            state = .readOnlyDegraded(status: environmentStatus)
        }
    }

    func startIfEligible() {
        guard !didStart else { return }
        didStart = true
        refreshEnvironmentStatus()
        evaluatePostUpdateFirstLaunchReleaseNotes()

        guard environmentStatus == .ready else {
            // Even on dev or read-only runs, allow read-only metadata preview without replacing app bundle.
            if environmentStatus.isReadOnlyOrPermissionDegraded {
                state = .readOnlyDegraded(status: environmentStatus)
            }
            return
        }

        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: self
        )
        updaterController = controller
        automaticallyChecksForUpdates = controller.updater.automaticallyChecksForUpdates
        isReady = true

        // Schedule a gentle silent check after launch so startup stays instant.
        if automaticallyChecksForUpdates {
            silentLaunchCheckTask?.cancel()
            silentLaunchCheckTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard let self, !Task.isCancelled else { return }
                self.performSilentBackgroundCheck()
            }
        }
    }

    func performSilentBackgroundCheck() {
        refreshEnvironmentStatus()
        guard environmentStatus == .ready else { return }
        if let canCheck = canPerformAutomaticUpdateHandler, !canCheck() {
            return
        }
        state = .checking(userInitiated: false)
        fetchLatestManifestMetadata()
        updaterController?.updater.checkForUpdatesInBackground()
    }

    func checkForUpdates() {
        refreshEnvironmentStatus()
        if environmentStatus.isReadOnlyOrPermissionDegraded {
            state = .readOnlyDegraded(status: environmentStatus)
            presentReadOnlyDegradedAlert(for: environmentStatus)
            return
        }
        if environmentStatus == .developmentBuild {
            state = .checking(userInitiated: true)
            fetchLatestManifestMetadata(userInitiated: true)
            return
        }
        guard environmentStatus == .ready else {
            state = .failed(message: environmentStatus.degradedDetail ?? appLocalized("无法启动更新检查"))
            return
        }
        if !didStart { startIfEligible() }
        guard let updaterController else { return }
        state = .checking(userInitiated: true)
        fetchLatestManifestMetadata(userInitiated: false)
        NSApplication.shared.activate(ignoringOtherApps: true)
        updaterController.checkForUpdates(nil)
    }

    func confirmInstallAndRelaunchIfReady() {
        guard let installBox = pendingImmediateInstallBox else { return }
        if let canUpdate = canPerformAutomaticUpdateHandler, !canUpdate() {
            state = .failed(message: appLocalized("当前正在录制或导出，请先完成后再重启安装更新。"))
            return
        }
        pendingImmediateInstallBox = nil
        if case .readyToInstall(let ver) = state {
            state = .relaunching(version: ver)
        }
        prepareForRelaunchHandler?()
        installBox.run()
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        automaticallyChecksForUpdates = enabled
        guard environmentStatus == .ready else { return }
        if !didStart { startIfEligible() }
        updaterController?.updater.automaticallyChecksForUpdates = enabled
    }

    func openOfficialDownloadPage() {
        NSWorkspace.shared.open(Self.officialWebsiteURL)
    }

    func openApplicationsFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
    }

    func showCurrentVersionReleaseNotes() {
        let payload = buildReleaseNotesPayload(
            version: currentShortVersion,
            build: currentBuildVersion,
            manifest: latestManifest
        )
        presentReleaseNotesWindow(payload)
    }

    // MARK: - Post-Update First Launch Release Notes

    static func shouldShowPostUpdateNotes(
        previousVersion: String?,
        previousBuild: String?,
        currentVersion: String,
        currentBuild: String
    ) -> Bool {
        guard let previousVersion, let previousBuild else {
            return false
        }
        return AppUpdateVersionComparator.isNewer(
            candidateVersion: currentVersion,
            candidateBuild: currentBuild,
            currentVersion: previousVersion,
            currentBuild: previousBuild
        )
    }

    private func evaluatePostUpdateFirstLaunchReleaseNotes() {
        let defaults = UserDefaults.standard
        let previousVersion = defaults.string(forKey: Self.lastLaunchedVersionKey)
        let previousBuild = defaults.string(forKey: Self.lastLaunchedBuildKey)

        let upgraded = Self.shouldShowPostUpdateNotes(
            previousVersion: previousVersion,
            previousBuild: previousBuild,
            currentVersion: currentShortVersion,
            currentBuild: currentBuildVersion
        )

        defaults.set(currentShortVersion, forKey: Self.lastLaunchedVersionKey)
        defaults.set(currentBuildVersion, forKey: Self.lastLaunchedBuildKey)

        guard upgraded else { return }

        let cachedHighlights = defaults.stringArray(forKey: Self.cachedReleaseNotesKey)
        let payload = PostUpdateReleaseNotesPayload(
            version: currentShortVersion,
            build: currentBuildVersion,
            highlights: (cachedHighlights?.isEmpty == false ? cachedHighlights! : Self.bundledCurrentHighlights)
        )
        postUpdateReleaseNotes = payload

        // Present after initial launch UI settles; also refresh from latest.json if online.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard let self else { return }
            self.fetchLatestManifestMetadata()
            self.presentReleaseNotesWindow(self.postUpdateReleaseNotes ?? payload)
        }
    }

    private func presentReleaseNotesWindow(_ payload: PostUpdateReleaseNotesPayload) {
        if releaseNotesWindowController == nil {
            releaseNotesWindowController = AppUpdateReleaseNotesWindowController()
        }
        releaseNotesWindowController?.show(payload: payload)
    }

    private func buildReleaseNotesPayload(
        version: String,
        build: String,
        manifest: AppUpdateManifest?
    ) -> PostUpdateReleaseNotesPayload {
        if let manifest, manifest.version == version, !manifest.highlights.isEmpty {
            return PostUpdateReleaseNotesPayload(version: version, build: build, highlights: manifest.highlights)
        }
        if let cached = UserDefaults.standard.stringArray(forKey: Self.cachedReleaseNotesKey), !cached.isEmpty {
            return PostUpdateReleaseNotesPayload(version: version, build: build, highlights: cached)
        }
        return PostUpdateReleaseNotesPayload(
            version: version,
            build: build,
            highlights: Self.bundledCurrentHighlights
        )
    }

    static let bundledCurrentHighlights: [String] = [
        "新增自建 VPS 应用内一键自动更新（Sparkle 2 + Ed25519 非对称签名 + SHA-256 双重校验）",
        "支持启动静默检查、手动检查、只读路径降级提示、重启前安全保存状态与更新后首次启动展示更新说明",
        "修复提词器语音跟读授权回调在后台线程触发主线程断言闪退的问题",
        "正式采用 Developer ID 签名与 Apple 公证，下载即可顺滑运行"
    ]

    // MARK: - Companion latest.json Metadata Fetch

    private func fetchLatestManifestMetadata(userInitiated: Bool = false) {
        manifestFetchTask?.cancel()
        let url = Self.latestManifestURL
        let curVer = currentShortVersion
        let curBuild = currentBuildVersion
        let isDev = environmentStatus == .developmentBuild

        manifestFetchTask = Task.detached(priority: .utility) {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("SREC/\(curVer)", forHTTPHeaderField: "User-Agent")
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    throw URLError(.badServerResponse)
                }
                let manifest = try JSONDecoder().decode(AppUpdateManifest.self, from: data)
                await MainActor.run {
                    let ctrl = AppUpdateController.shared
                    ctrl.latestManifest = manifest
                    if !manifest.highlights.isEmpty {
                        UserDefaults.standard.set(manifest.highlights, forKey: Self.cachedReleaseNotesKey)
                    }
                    if isDev && userInitiated {
                        if AppUpdateVersionComparator.isNewer(
                            candidateVersion: manifest.version,
                            candidateBuild: manifest.build,
                            currentVersion: curVer,
                            currentBuild: curBuild
                        ) {
                            ctrl.state = .available(
                                version: manifest.version,
                                build: manifest.build,
                                highlights: manifest.highlights
                            )
                        } else {
                            ctrl.state = .upToDate(checkedAt: Date())
                        }
                    }
                }
            } catch {
                if isDev && userInitiated {
                    await MainActor.run {
                        AppUpdateController.shared.state = .failed(
                            message: appLocalized("检查更新失败，请检查网络或直接访问 srec.sopc.club")
                        )
                    }
                }
            }
        }
    }

    private func presentReadOnlyDegradedAlert(for status: AppUpdateEnvironmentStatus) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = status.degradedTitle ?? appLocalized("当前位置无法自动更新")
        alert.informativeText = status.degradedDetail ?? appLocalized("请将 SREC 移入「应用程序」文件夹后重试，或从官网下载最新版本。")
        alert.addButton(withTitle: appLocalized("前往官网下载"))
        alert.addButton(withTitle: appLocalized("打开「应用程序」文件夹"))
        alert.addButton(withTitle: appLocalized("稍后再说"))
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            openOfficialDownloadPage()
        } else if response == .alertSecondButtonReturn {
            openApplicationsFolder()
        }
    }
}

// MARK: - SPUUpdaterDelegate & SPUStandardUserDriverDelegate

extension AppUpdateController: SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    nonisolated func updater(
        _ updater: SPUUpdater,
        mayPerform updateCheck: SPUUpdateCheck
    ) throws {
        // Defer silent background checks while recording/exporting; allow explicit manual checks to warn cleanly.
        if updateCheck == .updatesInBackground {
            let allowed = MainActor.assumeIsolated {
                self.canPerformAutomaticUpdateHandler?() ?? true
            }
            if !allowed {
                throw NSError(
                    domain: "local.srec.updater",
                    code: 1001,
                    userInfo: [NSLocalizedDescriptionKey: "Active recording or export in progress; deferring background check."]
                )
            }
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let ver = item.displayVersionString
        let build = item.versionString
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.fetchLatestManifestMetadata()
            let notes = self.latestManifest?.highlights ?? []
            self.state = .available(version: ver, build: build, highlights: notes)
        }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        Task { @MainActor [weak self] in
            self?.state = .upToDate(checkedAt: Date())
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        let ver = item.displayVersionString
        Task { @MainActor [weak self] in
            self?.state = .downloading(version: ver, progress: nil)
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        let ver = item.displayVersionString
        Task { @MainActor [weak self] in
            self?.state = .downloading(version: ver, progress: 1.0)
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, willExtractUpdate item: SUAppcastItem) {
        let ver = item.displayVersionString
        Task { @MainActor [weak self] in
            self?.state = .extracting(version: ver)
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didExtractUpdate item: SUAppcastItem) {
        let ver = item.displayVersionString
        Task { @MainActor [weak self] in
            self?.state = .readyToInstall(version: ver)
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: any Error) {
        let msg = error.localizedDescription
        Task { @MainActor [weak self] in
            self?.state = .failed(message: String(format: appLocalized("下载更新失败：%@"), msg))
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        let nsError = error as NSError
        // Sparkle uses SUNoUpdateError (1001) / SUInstallationCanceledError (4007) for normal non-error exits.
        if nsError.domain == SUSparkleErrorDomain && (nsError.code == 1001 || nsError.code == 4007) {
            return
        }
        let msg = nsError.localizedDescription
        Task { @MainActor [weak self] in
            self?.state = .failed(message: String(format: appLocalized("检查更新遇到问题：%@"), msg))
        }
    }

    nonisolated func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        let ver = item.displayVersionString
        let box = ImmediateInstallBox(immediateInstallHandler)
        MainActor.assumeIsolated {
            self.pendingImmediateInstallBox = box
            self.state = .readyToInstall(version: ver)
        }
        return true
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        let ver = item.displayVersionString
        MainActor.assumeIsolated {
            self.state = .relaunching(version: ver)
            self.prepareForRelaunchHandler?()
        }
    }

    nonisolated func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        MainActor.assumeIsolated {
            self.prepareForRelaunchHandler?()
        }
    }
}

private final class ImmediateInstallBox: @unchecked Sendable {
    let run: () -> Void
    init(_ block: @escaping () -> Void) {
        self.run = block
    }
}

// MARK: - Post-Update Release Notes Window ("What's New")

struct PostUpdateReleaseNotesPayload: Equatable, Sendable {
    let version: String
    let build: String
    let highlights: [String]
}

@MainActor
private final class AppUpdateReleaseNotesWindowController: NSObject {
    private var window: NSWindow?

    func show(payload: PostUpdateReleaseNotesPayload) {
        let view = AppUpdateReleaseNotesView(payload: payload) { [weak self] in
            self?.window?.close()
        }
        if let existing = window {
            existing.contentView = NSHostingView(rootView: view)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = EscapeDismissibleWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 370),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = String(format: appLocalized("SREC 已更新至 v%@"), payload.version)
        win.titlebarAppearsTransparent = true
        win.isReleasedWhenClosed = false
        win.center()
        win.contentView = NSHostingView(rootView: view)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }
}

private struct AppUpdateReleaseNotesView: View {
    let payload: PostUpdateReleaseNotesPayload
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 52, height: 52)
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(format: appLocalized("SREC 已更新至 v%@"), payload.version))
                        .font(.appUI(size: 18, weight: .semibold))
                        .foregroundStyle(EditorTheme.primaryText)
                    Text(String(format: appLocalized("Build %@ · 来自 srec.sopc.club 官方签名源"), payload.build))
                        .font(.appUI(size: 12.5))
                        .foregroundStyle(EditorTheme.secondaryText)
                }
            }
            .padding(.top, 8)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(payload.highlights.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.accentColor)
                                .padding(.top, 2)
                            Text(line)
                                .font(.appUI(size: 13.5))
                                .foregroundStyle(EditorTheme.primaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Button(appLocalized("查看官网")) {
                    AppUpdateController.shared.openOfficialDownloadPage()
                }
                .buttonStyle(.appSheet)
                Spacer()
                Button(appLocalized("开始使用")) {
                    onDismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460, height: 370)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
