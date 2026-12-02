import AppKit
import SwiftUI

struct AppAboutSettingsView: View {
    @ObservedObject private var guideAccess = FirstLaunchGuideAccess.shared
    @ObservedObject private var updateController = AppUpdateController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 76, height: 76)
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 10)
                    .accessibilityHidden(true)
                Text(AppIdentity.displayName)
                    .font(.appUI(size: 20, weight: .semibold))
                    .foregroundStyle(EditorTheme.primaryText)
                    .padding(.top, 8)
                Text(verbatim: "by SOPC")
                    .font(.appUI(size: 13, weight: .medium))
                    .foregroundStyle(EditorTheme.secondaryText)
                Text(String(format: appLocalized("版本 %@"), updateController.currentVersionDescription))
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(EditorTheme.tertiaryText)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 8)

            SettingsGroup("软件更新") {
                SettingsRow(
                    "应用内自动更新",
                    detail: updateController.state.statusText
                ) {
                    HStack(spacing: 8) {
                        if case .readyToInstall = updateController.state {
                            Button(appLocalized("重启安装")) {
                                updateController.confirmInstallAndRelaunchIfReady()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        } else if updateController.environmentStatus.isReadOnlyOrPermissionDegraded {
                            Button(appLocalized("前往官网")) {
                                updateController.openOfficialDownloadPage()
                            }
                            .buttonStyle(.appSheet)
                        } else {
                            Button(appLocalized("检查更新")) {
                                updateController.checkForUpdates()
                            }
                            .buttonStyle(.appSheet)
                            .disabled(isCheckingOrBusy)
                            .accessibilityIdentifier("settings.check-for-updates")
                        }
                    }
                }

                if case .downloading(_, let progress) = updateController.state {
                    VStack(alignment: .leading, spacing: 6) {
                        if let progress {
                            ProgressView(value: progress)
                        } else {
                            ProgressView()
                                .progressViewStyle(.linear)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }

                if updateController.environmentStatus.isReadOnlyOrPermissionDegraded,
                   let detail = updateController.environmentStatus.degradedDetail {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(detail)
                            .font(.appUI(size: 12))
                            .foregroundStyle(EditorTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button(appLocalized("打开「应用程序」文件夹")) {
                                updateController.openApplicationsFolder()
                            }
                            .buttonStyle(.appSheet)
                            Button(appLocalized("前往 srec.sopc.club 下载")) {
                                updateController.openOfficialDownloadPage()
                            }
                            .buttonStyle(.appSheet)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                SettingsRow(
                    "启动时自动静默检查",
                    detail: updateController.availabilityDescription
                ) {
                    EditorToggle(
                        isOn: Binding(
                            get: { updateController.automaticallyChecksForUpdates },
                            set: { updateController.setAutomaticallyChecksForUpdates($0) }
                        )
                    )
                    .disabled(!updateController.isFormalRelease)
                    .accessibilityLabel(appLocalized("启动时自动静默检查"))
                }

                SettingsRow("本版更新说明", last: true) {
                    Button(appLocalized("查看说明")) {
                        updateController.showCurrentVersionReleaseNotes()
                    }
                    .buttonStyle(.appSheet)
                    .accessibilityIdentifier("settings.release-notes")
                }
            }

            SettingsGroup {
                SettingsRow("首次使用引导", last: true) {
                    Button(appLocalized("重新开始")) { WindowCoordinator.showFirstLaunchGuide() }
                        .buttonStyle(.appSheet)
                        .disabled(!guideAccess.isAvailable)
                        .accessibilityIdentifier("settings.first-launch-guide")
                }
            }
        }
        .onAppear {
            updateController.refreshEnvironmentStatus()
        }
    }

    private var isCheckingOrBusy: Bool {
        switch updateController.state {
        case .checking, .downloading, .extracting, .relaunching:
            return true
        default:
            return false
        }
    }
}
