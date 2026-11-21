import AppKit
import SwiftUI

struct AppAboutSettingsView: View {
    @ObservedObject private var guideAccess = FirstLaunchGuideAccess.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
                Text(String(format: appLocalized("版本 %@"), AppUpdateController.shared.currentVersionDescription))
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(EditorTheme.tertiaryText)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 18)
            .padding(.bottom, 24)
            SettingsGroup {
                SettingsRow("首次使用引导", last: true) {
                    Button(appLocalized("重新开始")) { WindowCoordinator.showFirstLaunchGuide() }
                        .buttonStyle(.appSheet)
                        .disabled(!guideAccess.isAvailable)
                        .accessibilityIdentifier("settings.first-launch-guide")
                }
            }
        }
    }
}
