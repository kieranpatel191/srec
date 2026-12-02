import AppKit
import OSLog
import QuartzCore
import RecorderCore
import SwiftUI

@MainActor
final class SRECApplicationDelegate: NSObject,
    NSApplicationDelegate,
    NSMenuDelegate,
    NSMenuItemValidation {
    private var model: AppModel?
    /// Finder may deliver an `open urls` event before
    /// `applicationDidFinishLaunching`. Dropping it leaves the recorder bar
    /// open even though the user explicitly double-clicked a project.
    private var pendingProjectURL: URL?
    private var didFinishLaunching = false
    private let settingsWindowController = AppSettingsWindowController.shared
    private var settingsShortcutMonitor: Any?
    private var recordingMarkerHotKey: RecordingMarkerHotKey?
    private var keyWindowObservation: NSObjectProtocol?
    private var languageBinding: AppLanguageBinding?
    private var isWaitingForRecordingCompletionDecision = false

    /// Pure launch-order policy kept separate from AppKit callbacks so a cold
    /// open always consumes the pending project exactly once.
    static func projectURLToOpen(
        modelIsReady: Bool,
        pendingURL: URL?,
        incomingURL: URL?
    ) -> (pending: URL?, immediate: URL?) {
        guard modelIsReady else {
            return (incomingURL ?? pendingURL, nil)
        }
        // Readiness consumes the queued request exactly once. A newly delivered
        // URL wins; otherwise the launch-time pending URL is drained.
        return (nil, incomingURL ?? pendingURL)
    }
    private var statusItem: NSStatusItem?
    private let projectMediaMenuIdentifier = NSUserInterfaceItemIdentifier(
        "local.srec.app.project-media-menu"
    )
    private let projectMediaSeparatorIdentifier = NSUserInterfaceItemIdentifier(
        "local.srec.app.file-menu.project-media-separator"
    )
    private let exportProjectMediaItemIdentifier = NSUserInterfaceItemIdentifier(
        "local.srec.app.file-menu.export-project-media"
    )
    private let replaceCameraMediaItemIdentifier = NSUserInterfaceItemIdentifier(
        "local.srec.app.file-menu.replace-camera-media"
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppFilePanel.monitorDevelopmentBuild()
        AppPreferences.applyAppearancePreferenceToOpenWindows()
        NSApplication.shared.setActivationPolicy(.regular)
        // APP-001 / UX-024 / APP-004: 应用图标为单一品牌资产（Info.plist
        // CFBundleIconFile -> AppIcon.icns），Dock、切换器与编辑器工具栏
        // 统一使用打包图标，不再在运行时更换。
        let model = AppModel()
        self.model = model
        recordingMarkerHotKey = RecordingMarkerHotKey(model: model)
        WindowCoordinator.install(model: model)
        AgentBridgeServer.shared.bindAppModel(model)
        // Keep the MCP launcher and installed skills pointing at this copy.
        AgentIntegrations.shared.refreshStableFiles()
        ProjectStore.synchronizeSystemRecentProjects()
        didFinishLaunching = true
        let launchOpen = Self.projectURLToOpen(
            modelIsReady: true,
            pendingURL: pendingProjectURL,
            incomingURL: nil
        )
        pendingProjectURL = launchOpen.pending
        if let url = launchOpen.immediate {
            model.requestOpenProject(at: url)
        }
        installStatusItem()
        installSettingsShortcutMonitor()
        installKeyWindowMenuRefresh()
        languageBinding = AppLanguageBinding { [weak self] in
            guard let self else { return }
            self.refreshMainMenuBindings()
            if let menu = self.statusItem?.menu { self.rebuildStatusMenu(menu) }
            self.statusItem?.button?.setAccessibilityLabel(
                String(format: appLocalized("%@菜单"), AppIdentity.displayName)
            )
        }
        AppUpdateController.shared.configureLifecycleHandlers(
            canPerformAutomaticUpdate: { [weak self] in
                guard let self else { return true }
                return !self.hasActiveMediaWorkBlockingUpdate
            },
            prepareForRelaunch: { [weak self] in
                self?.prepareApplicationForUpdaterRelaunch()
            }
        )
        AppUpdateController.shared.startIfEligible()
        DispatchQueue.main.async { [weak self] in
            self?.refreshMainMenuBindings()
            AppFilePanel.prepareOpenPanel()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        WindowCoordinator.prepareExternalProjectPresentation()
        let resolution = Self.projectURLToOpen(
            modelIsReady: didFinishLaunching && model != nil,
            pendingURL: pendingProjectURL,
            incomingURL: url
        )
        pendingProjectURL = resolution.pending
        if let immediate = resolution.immediate, let model {
            model.requestOpenProject(at: immediate)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        AppLanguageSettings.shared.refreshFromPreferences()
        model?.resumeRequiredPermissionOnboardingAfterActivation()
        refreshMainMenuBindings()
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        // WindowCoordinator creates the recorder or permission surface. There
        // is no untitled document; the remaining SwiftUI scene is settings.
        false
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        WindowCoordinator.bringCurrentWindowFront()
        // Reopening has already been handled by the current app phase. Do not
        // let the framework additionally open its default settings scene.
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let exporting = [model, WindowCoordinator.activeEditorModel].compactMap({ $0 }).first(where: { $0.exporter.isExporting }) {
            exporting.errorMessage = appLocalized("请等待导出完成，或先取消导出。")
            return .terminateCancel
        }
        guard let model,
              model.phase == .recordingComplete || model.phase == .recording
                || (model.phase == .finishing && model.recordingRuns.active != nil)
                || AgentChatModel.shared.needsTerminationWait
                || WindowCoordinator.hasRecordingProjectEditor
        else { return .terminateNow }
        guard !isWaitingForRecordingCompletionDecision,
              !model.isResolvingCompletedRecording,
              !AppDialogPresenter.isPresenting else { return .terminateCancel }
        isWaitingForRecordingCompletionDecision = true
        let owner = sender.keyWindow
        Task { @MainActor [weak self] in
            if model.phase == .recording { model.stopRecording() }
            guard await AgentChatModel.shared.prepareForTermination() else {
                self?.isWaitingForRecordingCompletionDecision = false
                sender.reply(toApplicationShouldTerminate: false)
                return
            }
            if let finishing = model.finishingTask { await finishing.value }
            guard model.phase != .recording,
                  !(model.phase == .finishing && model.recordingRuns.active != nil) else {
                self?.isWaitingForRecordingCompletionDecision = false
                sender.reply(toApplicationShouldTerminate: false)
                return
            }
            var shouldTerminate = await WindowCoordinator.flushRecordingProjectEditorForTermination()
            if shouldTerminate, model.phase == .recordingComplete {
                let committedTrash = await WindowCoordinator.commitPendingCompletionTrashForTerminationIfNeeded()
                if !committedTrash {
                    let decisionOwner = owner?.isVisible == true ? owner : sender.keyWindow
                    shouldTerminate = await model.confirmCompletedRecordingForTermination(relativeTo: decisionOwner)
                }
            }
            self?.isWaitingForRecordingCompletionDecision = false
            sender.reply(toApplicationShouldTerminate: shouldTerminate)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        AgentBridgeServer.shared.shutdown()
        AgentChatModel.shared.closeIdleSessionsForTermination()
        recordingMarkerHotKey?.invalidate()
        recordingMarkerHotKey = nil
        if let settingsShortcutMonitor {
            NSEvent.removeMonitor(settingsShortcutMonitor)
            self.settingsShortcutMonitor = nil
        }
        if let keyWindowObservation {
            NotificationCenter.default.removeObserver(keyWindowObservation)
            self.keyWindowObservation = nil
        }
        // Tear down UI first so editor display links/players receive
        // onDisappear, then synchronously release idle capture device graphs.
        WindowCoordinator.shutdown()
        model?.shutdownForApplicationTermination()
        model = nil
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    /// macOS already places NSDocumentController's recent files above this
    /// custom section and current windows below it. Keep this menu limited to
    /// app actions; repeating the project list here produced two competing
    /// recent-project sections in the same Dock menu.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu(title: AppIdentity.displayName)
        menu.addItem(dockActionItem(
            title: String(
                format: appLocalized("显示%@"),
                AppIdentity.displayName
            ),
            symbol: "macwindow",
            action: #selector(showCurrentWindowFromStatusItem(_:))
        ))
        menu.addItem(dockActionItem(
            title: appLocalized("打开项目…"),
            symbol: "folder",
            action: #selector(openProjectFromDock(_:))
        ))
        menu.addItem(.separator())
        menu.addItem(dockActionItem(
            title: appLocalized("设置…"),
            symbol: "gearshape",
            action: #selector(openSettingsFromStatusItem(_:))
        ))
        return menu
    }

    private func dockActionItem(
        title: String,
        symbol: String,
        action: Selector
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = EditorSymbolImage.image(symbol, size: 15, description: title)
        return item
    }

    @objc private func openProjectFromDock(_ sender: NSMenuItem) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        model?.openProjectPicker()
    }

    @objc private func openRecentProject(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        // URL routing keeps a live take separate and safely saves editor switches.
        WindowCoordinator.prepareExternalProjectPresentation()
        model?.requestOpenProject(at: URL(fileURLWithPath: path, isDirectory: true))
    }

    private func installStatusItem() {
        guard statusItem == nil else { return }
        let applicationName = AppIdentity.displayName
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            // The same transparent vector drives the app icon. The menu bar
            // uses its alpha with AppKit's tint at the current backing scale.
            if let mark = NSImage(data: Data(PackageResources.SRECMark_svg)) {
                mark.size = NSSize(width: 16, height: 16)
                mark.isTemplate = true
                mark.accessibilityDescription = applicationName
                button.image = mark
                button.imageScaling = .scaleNone
                button.imagePosition = .imageOnly
            } else {
                item.length = NSStatusItem.variableLength
                button.title = applicationName
            }
            button.toolTip = applicationName
            button.setAccessibilityLabel(
                String(format: appLocalized("%@菜单"), applicationName)
            )
        }

        let menu = NSMenu(title: applicationName)
        menu.delegate = self
        item.menu = menu
        statusItem = item
        rebuildStatusMenu(menu)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
        rebuildStatusMenu(menu)
    }

    private func rebuildStatusMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let applicationName = AppIdentity.displayName

        let showTitle: String = {
            if WindowCoordinator.activeEditorModel != nil {
                return String(format: appLocalized("显示%@编辑器"), applicationName)
            }
            return WindowCoordinator.isSetupBarMinimized
                ? appLocalized("显示录制栏")
                : appLocalized("收起录制栏")
        }()
        let showApp = NSMenuItem(
            title: showTitle,
            action: #selector(showCurrentWindowFromStatusItem(_:)),
            keyEquivalent: ""
        )
        showApp.target = self
        menu.addItem(showApp)

        if WindowCoordinator.activeEditorModel != nil {
            let newTake = NSMenuItem(
                title: appLocalized("新建录制（返回录制栏）"),
                action: #selector(newRecordingFromStatusItem(_:)),
                keyEquivalent: "n"
            )
            newTake.target = self
            menu.addItem(newTake)
        }

        let openProject = NSMenuItem(
            title: appLocalized("打开项目…"),
            action: #selector(openProjectFromStatusItem(_:)),
            keyEquivalent: "o"
        )
        openProject.target = self
        openProject.isEnabled = WindowCoordinator.canNavigateProjects
        menu.addItem(openProject)

        let manageProjects = NSMenuItem(
            title: appLocalized("项目管理…"),
            action: #selector(openProjectManagerFromStatusItem(_:)),
            keyEquivalent: ""
        )
        manageProjects.target = self
        manageProjects.isEnabled = WindowCoordinator.canNavigateProjects
        menu.addItem(manageProjects)

        let recentRoot = NSMenuItem(
            title: appLocalized("最近项目"),
            action: nil,
            keyEquivalent: ""
        )
        let recentMenu = NSMenu(title: appLocalized("最近项目"))
        let summaries = ProjectStore.recentProjectSummaries(limit: 8)
        if summaries.isEmpty {
            recentMenu.addItem(
                NSMenuItem(
                    title: appLocalized("暂无最近项目"),
                    action: nil,
                    keyEquivalent: ""
                )
            )
        } else {
            for summary in summaries {
                let recentItem = NSMenuItem(
                    title: summary.menuTitle,
                    action: #selector(openRecentProject(_:)),
                    keyEquivalent: ""
                )
                recentItem.target = self
                recentItem.representedObject = summary.url.path
                recentItem.toolTip = summary.url.path
                recentMenu.addItem(recentItem)
            }
        }
        recentRoot.submenu = recentMenu
        menu.addItem(recentRoot)
        menu.addItem(.separator())

        let sound = NSMenuItem(
            title: appLocalized("导出完成提示音"),
            action: #selector(toggleExportCompletionSound(_:)),
            keyEquivalent: ""
        )
        sound.target = self
        sound.state = AppPreferences.isExportCompletionSoundEnabled ? .on : .off
        menu.addItem(sound)

        menu.addItem(.separator())

        let systemAudio = NSMenuItem(
            title: appLocalized("下次录制系统声音"),
            action: #selector(toggleDefaultSystemAudio(_:)),
            keyEquivalent: ""
        )
        systemAudio.target = self
        systemAudio.state = AppPreferences.isDefaultSystemAudioRecordingEnabled
            ? .on : .off
        systemAudio.isEnabled = canChangeRecordingAudioDefaults
        menu.addItem(systemAudio)

        let microphoneName = UserDefaults.standard.string(
            forKey: CaptureDevicePreferenceKey.microphoneName
        )
        let microphone = NSMenuItem(
            title: microphoneName.map {
                String(format: appLocalized("下次录制麦克风（%@）"), $0)
            } ?? appLocalized("下次录制麦克风"),
            action: #selector(toggleDefaultMicrophone(_:)),
            keyEquivalent: ""
        )
        microphone.target = self
        microphone.state = AppPreferences.isDefaultMicrophoneRecordingEnabled
            ? .on : .off
        microphone.isEnabled = canChangeRecordingAudioDefaults
        menu.addItem(microphone)
        menu.addItem(.separator())

        let settings = NSMenuItem(
            title: appLocalized("设置…"),
            action: #selector(openSettingsFromStatusItem(_:)),
            keyEquivalent: ","
        )
        settings.target = self
        menu.addItem(settings)

        let guide = NSMenuItem(
            title: appLocalized("首次使用引导…"),
            action: #selector(openFirstLaunchGuide(_:)),
            keyEquivalent: ""
        )
        guide.target = self
        guide.isEnabled = FirstLaunchGuideAccess.shared.isAvailable
        menu.addItem(guide)

        let checkUpdates = NSMenuItem(
            title: appLocalized("检查更新…"),
            action: #selector(checkForUpdatesFromStatusItem(_:)),
            keyEquivalent: ""
        )
        checkUpdates.target = self
        menu.addItem(checkUpdates)
        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: String(format: appLocalized("退出%@"), applicationName),
            action: #selector(quitFromStatusItem(_:)),
            keyEquivalent: "q"
        )
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func showCurrentWindowFromStatusItem(_ sender: NSMenuItem) {
        if WindowCoordinator.activeEditorModel == nil,
           WindowCoordinator.canStartOrReturnToRecorder,
           !WindowCoordinator.isSetupBarMinimized {
            WindowCoordinator.minimizeSetupBar()
        } else {
            WindowCoordinator.bringCurrentWindowFront()
        }
    }

    @objc private func newRecordingFromStatusItem(_ sender: NSMenuItem) {
        WindowCoordinator.returnToRecorderOrNewTake()
    }

    @objc private func openProjectFromStatusItem(_ sender: NSMenuItem) {
        WindowCoordinator.openProjectFromMenu()
    }

    @objc private func openProjectManagerFromStatusItem(_ sender: NSMenuItem) {
        WindowCoordinator.openProjectManagerFromMenu()
    }

    @objc private func toggleExportCompletionSound(_ sender: NSMenuItem) {
        let enabled = !AppPreferences.isExportCompletionSoundEnabled
        UserDefaults.standard.set(
            enabled,
            forKey: AppPreferences.exportCompletionSoundEnabledKey
        )
        sender.state = enabled ? .on : .off
    }

    private var canChangeRecordingAudioDefaults: Bool {
        guard let phase = model?.phase else { return false }
        return phase == .setup || phase == .editor
    }

    @objc private func toggleDefaultSystemAudio(_ sender: NSMenuItem) {
        guard canChangeRecordingAudioDefaults else { return }
        let enabled = !AppPreferences.isDefaultSystemAudioRecordingEnabled
        model?.setDefaultSystemAudioRecordingEnabled(enabled)
        sender.state = enabled ? .on : .off
    }

    @objc private func toggleDefaultMicrophone(_ sender: NSMenuItem) {
        guard canChangeRecordingAudioDefaults else { return }
        let enabled = !AppPreferences.isDefaultMicrophoneRecordingEnabled
        model?.setDefaultMicrophoneRecordingEnabled(enabled)
        sender.state = enabled ? .on : .off
    }

    @objc private func openSettingsFromStatusItem(_ sender: NSMenuItem) {
        settingsWindowController.show()
    }

    @objc private func openFirstLaunchGuide(_ sender: NSMenuItem) {
        WindowCoordinator.showFirstLaunchGuide()
    }

    @objc private func checkForUpdatesFromStatusItem(_ sender: NSMenuItem) {
        AppUpdateController.shared.checkForUpdates()
    }

    private var hasActiveMediaWorkBlockingUpdate: Bool {
        if [model, WindowCoordinator.activeEditorModel].compactMap({ $0 }).contains(where: { $0.exporter.isExporting }) {
            return true
        }
        guard let model else { return false }
        return model.phase == .recording || (model.phase == .finishing && model.recordingRuns.active != nil)
    }

    /// Synchronously pauses/stops active capture, teleprompter voice engine, and helper
    /// background processes so Sparkle can cleanly replace SREC.app without locked files.
    private func prepareApplicationForUpdaterRelaunch() {
        NotchTeleprompterController.shared.store.stopTracking()
        NotchTeleprompterController.shared.store.flushPersist()
        NotchTeleprompterController.shared.hide()
        if let model, model.phase == .recording {
            model.stopRecording()
        }
        AgentBridgeServer.shared.shutdown()
        AgentChatModel.shared.closeIdleSessionsForTermination()
        WindowCoordinator.shutdown()
        model?.shutdownForApplicationTermination()
    }

    private func installSettingsShortcutMonitor() {
        guard settingsShortcutMonitor == nil else { return }
        settingsShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            guard NSApp.modalWindow == nil else { return event }
            let modifiers = event.modifierFlags.intersection([
                .command, .shift, .option, .control,
            ])
            guard modifiers == [.command],
                  event.charactersIgnoringModifiers == "," else { return event }
            self?.settingsWindowController.show()
            return nil
        }
    }

    @objc private func openAboutFromApplicationMenu(_ sender: NSMenuItem) {
        settingsWindowController.show(section: .about)
    }

    /// SwiftUI contributes the standard application submenu, but this app's
    /// key windows are AppKit-owned. Retarget the two app-level actions so they
    /// remain available from the recorder, editor, and menu-bar extra alike.
    private func installApplicationMenuActions() {
        guard let applicationMenu = NSApplication.shared.mainMenu?.items.first?.submenu
        else { return }

        if let about = applicationMenu.items.first(where: {
            $0.action == #selector(NSApplication.orderFrontStandardAboutPanel(_:))
                || $0.action == #selector(openAboutFromApplicationMenu(_:))
                || $0.title.hasPrefix("关于")
        }) {
            about.target = self
            about.title = String(format: appLocalized("关于%@"), AppIdentity.displayName)
            about.action = #selector(openAboutFromApplicationMenu(_:))
            about.isEnabled = true
        }

        if let settings = applicationMenu.items.first(where: {
            $0.keyEquivalent == "," || $0.title.hasPrefix("设置")
        }) {
            settings.target = self
            settings.title = appLocalized("设置…")
            settings.action = #selector(openSettingsFromStatusItem(_:))
            settings.keyEquivalent = ","
            settings.keyEquivalentModifierMask = [.command]
            settings.isEnabled = true
        }

        if let quit = applicationMenu.items.first(where: {
            $0.action == #selector(NSApplication.terminate(_:))
                || $0.action == #selector(quitFromStatusItem(_:))
                || $0.title.hasPrefix("退出")
        }) {
            quit.target = self
            quit.title = String(format: appLocalized("退出%@"), AppIdentity.displayName)
            quit.action = #selector(quitFromStatusItem(_:))
            quit.keyEquivalent = "q"
            quit.keyEquivalentModifierMask = [.command]
            quit.isEnabled = true
        }
        applicationMenu.items.first(where: {
            $0.action == #selector(openFirstLaunchGuide(_:))
        })?.title = appLocalized("首次使用引导…")
    }

    /// SwiftUI can replace scene-contributed menu items when a sheet becomes
    /// key or hands focus back to its parent window. Reapply the small AppKit
    /// menu contract after that transition settles so File does not disappear
    /// and the unavailable generated Help menu cannot return.
    private func installKeyWindowMenuRefresh() {
        guard keyWindowObservation == nil else { return }
        keyWindowObservation = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async {
                self?.refreshMainMenuBindings()
            }
        }
    }

    func refreshMainMenuBindings() {
        installApplicationMenuActions()
        EditorMenuBridge.shared.installMainMenuItems()
        installProjectMediaMenu()
        setMainMenuEditorMode(WindowCoordinator.activeEditorModel != nil)
    }

    func setMainMenuEditorMode(_ isEditor: Bool) {
        EditorMenuBridge.shared.setEditorMenuItemsVisible(isEditor)
    }

    @objc private func quitFromStatusItem(_ sender: NSMenuItem) {
        if EditorMenuBridge.shared.isEditorActive {
            EditorMenuBridge.shared.quitRequest.send()
        } else {
            NSApplication.shared.terminate(sender)
        }
    }

    private func installProjectMediaMenu() {
        guard let mainMenu = NSApplication.shared.mainMenu else { return }

        // Remove the former two-item top-level menu if this method is invoked
        // again in a process that installed the legacy layout.
        if let legacyRoot = mainMenu.items.first(where: {
            $0.identifier == projectMediaMenuIdentifier
        }) {
            mainMenu.removeItem(legacyRoot)
        }

        let fileMenuIdentifier = NSUserInterfaceItemIdentifier(
            "local.srec.app.file-menu"
        )
        guard let fileMenu = mainMenu.items.first(where: {
            $0.identifier == fileMenuIdentifier
        })?.submenu else { return }
        fileMenu.items.first(where: {
            $0.action == #selector(exportProjectSourceMedia(_:))
        })?.title = appLocalized("导出项目源文件…")
        fileMenu.items.first(where: {
            $0.action == #selector(importCameraReplacement(_:))
        })?.title = appLocalized("替换这份录制的摄像头…")
        guard !fileMenu.items.contains(where: {
            $0.action == #selector(exportProjectSourceMedia(_:))
                || $0.action == #selector(importCameraReplacement(_:))
        }) else { return }

        if !fileMenu.items.isEmpty {
            let separator = NSMenuItem.separator()
            separator.identifier = projectMediaSeparatorIdentifier
            fileMenu.addItem(separator)
        }

        let exportSources = NSMenuItem(
            title: appLocalized("导出项目源文件…"),
            action: #selector(exportProjectSourceMedia(_:)),
            keyEquivalent: ""
        )
        exportSources.target = self
        exportSources.identifier = exportProjectMediaItemIdentifier
        fileMenu.addItem(exportSources)

        let importAligned = NSMenuItem(
            title: appLocalized("替换这份录制的摄像头…"),
            action: #selector(importCameraReplacement(_:)),
            keyEquivalent: ""
        )
        importAligned.target = self
        importAligned.identifier = replaceCameraMediaItemIdentifier
        fileMenu.addItem(importAligned)
    }

    @objc private func exportProjectSourceMedia(_ sender: NSMenuItem) {
        WindowCoordinator.activeEditorModel?.exportCurrentProjectSourceMedia()
    }

    @objc private func importCameraReplacement(_ sender: NSMenuItem) {
        guard let sourceID = EditorMenuBridge.shared.currentRecordingSourceID() else { return }
        WindowCoordinator.activeEditorModel?.importCameraReplacement(sourceID: sourceID)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(openFirstLaunchGuide(_:)) {
            return FirstLaunchGuideAccess.shared.isAvailable
        }
        guard menuItem.action == #selector(exportProjectSourceMedia(_:))
                || menuItem.action == #selector(importCameraReplacement(_:))
        else { return true }
        guard let model = WindowCoordinator.activeEditorModel,
              !model.isMediaExchangeRunning else { return false }
        if menuItem.action == #selector(importCameraReplacement(_:)) {
            return EditorMenuBridge.shared.currentRecordingSourceID().flatMap { model.project.source($0)?.media.camera } != nil
                && !model.exporter.isExporting
        }
        return model.recordingURL != nil
    }
}

/// Pure geometry/style policy for the native recorder panel. Keeping the
/// canonical sizes outside AppKit keeps phase transitions deterministic and
/// prevents title-bar chrome from appearing between phases.
enum RecorderPanelPolicy {
    static let styleMask: NSWindow.StyleMask = [.borderless]
    /// Bootstrap sizes only. The localized content reports its intrinsic size;
    /// shadow drawing is owned by AppKit and needs no transparent canvas.
    static let setupSize = NSSize(width: 374, height: 56)
    static let progressSize = NSSize(width: 240, height: 48)
    static let savedFrameKey = "recorder.panel.last-frame"

    static func contentSize(
        for phase: AppPhase) -> NSSize? {
        switch phase {
        case .setup:
            setupSize
        case .preparing, .finishing:
            progressSize
        case .recording:
            NSSize(width: recordingWindowWidth(), height: 48)
        case .editor, .recordingComplete:
            nil
        }
    }

    static func measuredContentSize(_ size: NSSize) -> NSSize? {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        return NSSize(width: ceil(size.width), height: ceil(size.height))
    }

    static func measuredWindowLayout(_ layout: RecorderIslandLayout) -> RecorderIslandLayout? {
        guard let canvas = measuredContentSize(layout.canvasSize),
              let placement = measuredContentSize(layout.placementSize),
              canvas.width >= placement.width, canvas.height >= placement.height else { return nil }
        return RecorderIslandLayout(canvasSize: canvas, placementSize: placement)
    }

    static func frame(
        centeredOn currentFrame: NSRect,
        layout: RecorderIslandLayout,
        visibleFrame: NSRect?
    ) -> NSRect {
        // Constrain the visible capsule, not its temporary drawing margin.
        let placement = frame(centeredOn: currentFrame,
            contentSize: layout.placementSize, visibleFrame: visibleFrame)
        return frame(centeredOn: placement,
            contentSize: layout.canvasSize, visibleFrame: nil)
    }

    /// Resize around the current visual center and clamp the result into the
    /// selected screen. This avoids the old left-edge anchored collapse and
    /// preserves the destination screen after a cross-display drag.
    static func frame(
        centeredOn currentFrame: NSRect,
        contentSize: NSSize,
        visibleFrame: NSRect?
    ) -> NSRect {
        var frame = NSRect(
            x: currentFrame.midX - contentSize.width / 2,
            y: currentFrame.midY - contentSize.height / 2,
            width: contentSize.width,
            height: contentSize.height
        )
        frame.origin.x = frame.origin.x.rounded()
        frame.origin.y = frame.origin.y.rounded()
        guard let visibleFrame else { return frame }

        frame.origin.x = min(
            max(frame.origin.x, visibleFrame.minX),
            max(visibleFrame.maxX - frame.width, visibleFrame.minX)
        )
        frame.origin.y = min(
            max(frame.origin.y, visibleFrame.minY),
            max(visibleFrame.maxY - frame.height, visibleFrame.minY)
        )
        return frame
    }

    static func initialFrame(
        contentSize: NSSize,
        visibleFrame: NSRect
    ) -> NSRect {
        frame(centeredOn: visibleFrame, contentSize: contentSize,
              visibleFrame: visibleFrame)
    }
}

@MainActor
final class RecorderPanelController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let panel: RecorderPanel
    private let hostingView: RecorderHostingView<RecorderMainWindowRoot>
    private var hasPositionedPanel = false
    private var currentPhase: AppPhase
    private var measuredWindowLayout: RecorderIslandLayout?
    private var transitionSettleDeadline: CFTimeInterval = 0

    var remainingTransitionSettleTime: TimeInterval {
        guard panel.isVisible else { return 0 }
        return max(0, transitionSettleDeadline - CACurrentMediaTime())
    }
    private var contentPresentationRevision: UInt64 = 0
    private var selectionIsActive = false
    private var selectionSource: CaptureSource?
    private(set) var isMinimizedByUser = false
    private let transition = RecorderPanelTransition()
    private let logger = Logger(
        subsystem: "local.srec.app",
        category: "recorder-panel"
    )

    init(model: AppModel) {
        self.model = model
        currentPhase = model.phase
        let initialSize = RecorderPanelPolicy.contentSize(
            for: model.phase)
            ?? RecorderPanelPolicy.setupSize
        hostingView = RecorderHostingView(
            rootView: RecorderMainWindowRoot(
                model: model,
                phase: model.phase,
                presentationRevision: 0,
                acceptsMeasurement: { false }
            )
        )
        panel = RecorderPanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [RecorderPanelPolicy.styleMask, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        contentPresentationRevision &+= 1
        hostingView.rootView = makeRoot(for: model.phase)
        configurePanel(initialSize: initialSize)
    }

    var window: NSPanel { panel }

    private var hidesSetupForSelection: Bool {
        currentPhase == .setup && selectionIsActive && selectionSource != .device
    }

    private func makeRoot(for phase: AppPhase) -> RecorderMainWindowRoot {
        let revision = contentPresentationRevision
        return RecorderMainWindowRoot(model: model, phase: phase,
            presentationRevision: revision,
            onWindowLayoutChange: { [weak self] layout in
                self?.resizeContent(to: layout, for: phase, revision: revision)
            },
            acceptsMeasurement: { [weak self] in
                guard let self else { return false }
                return revision == self.contentPresentationRevision
                    && phase == self.currentPhase
            })
    }

    private func resizeContent(
        to requested: RecorderIslandLayout,
        for phase: AppPhase,
        revision: UInt64
    ) {
        guard revision == contentPresentationRevision, phase == currentPhase,
              RecorderPanelPolicy.contentSize(for: phase) != nil,
              let layout = RecorderPanelPolicy.measuredWindowLayout(requested) else { return }
        measuredWindowLayout = layout
        let destination = RecorderPanelPolicy.frame(
            centeredOn: panel.frame, layout: layout,
            visibleFrame: panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        )
        guard panel.frame != destination else { return }
        panel.contentMinSize = layout.canvasSize
        panel.contentMaxSize = layout.canvasSize
        // Preserve the host, focus, press state and current screen. This runs
        // only for real content size changes, never for pointer drag updates.
        panel.setFrame(destination, display: true, animate: false)
        panel.invalidateShadow()
        panel.refreshPointerInteraction()
    }

    func present(phase: AppPhase) {
        let positionedFrame = hasPositionedPanel ? panel.frame : nil
        let phaseChanged = currentPhase != phase
        if phase != .setup || phaseChanged {
            isMinimizedByUser = false
        }
        if phaseChanged {
            measuredWindowLayout = nil
            contentPresentationRevision &+= 1
        }
        // Saving a corner result should return the recorder quietly while
        // the user's other application keeps its typing focus.
        let returnsFromCompletion = currentPhase == .recordingComplete && phase == .setup
        let shouldActivateSetup = (phaseChanged || !panel.isVisible) && !returnsFromCompletion
        if phaseChanged { RecorderPopoverPresenter.shared.dismiss() }
        currentPhase = phase
        // SwiftUI may rebuild its scene-contributed menu when the editor
        // window closes. Reinstall our AppKit-owned File/Edit commands after
        // the phase transition settles, otherwise returning to the recorder
        // can lose the entire File menu and ⌘O stops working.
        DispatchQueue.main.async {
            (NSApplication.shared.delegate as? SRECApplicationDelegate)?
                .refreshMainMenuBindings()
        }
        guard let fallbackSize = RecorderPanelPolicy.contentSize(
            for: phase) else {
            transition.hide(panel, animated: false)
            return
        }
        if phaseChanged {
            transitionSettleDeadline = CACurrentMediaTime() + RecorderMotion.handoffSettleDuration
        }
        let layout = measuredWindowLayout ?? .compact(fallbackSize)
        let contentSize = layout.canvasSize
        let keepsAnimationCanvas = phaseChanged && hasPositionedPanel && panel.isVisible

        panel.level = CaptureWindowLevelPolicy.level(for: .recorderPanel(
            phase: phase,
            selectionActive: selectionIsActive
        ))
        // CaptureSurfaceFilter excludes this process's helper windows. Keep
        // the panel readable by other recorders throughout every phase.
        panel.sharingType = .readOnly
        if !keepsAnimationCanvas && (phaseChanged || phase != .recording) {
            panel.contentMinSize = contentSize
            panel.contentMaxSize = contentSize
        }

        if !hasPositionedPanel {
            panel.setContentSize(contentSize)
            let savedFrame = UserDefaults.standard.string(
                forKey: RecorderPanelPolicy.savedFrameKey
            ).map(NSRectFromString)
            let pointer = NSEvent.mouseLocation
            let pointerScreen = NSScreen.screens.first { $0.frame.contains(pointer) }
                ?? NSScreen.main
            let savedScreen = savedFrame.flatMap { saved in
                NSScreen.screens.first { !$0.frame.intersection(saved).isEmpty }
            }
            let destinationScreen = savedScreen ?? pointerScreen
            if let savedFrame, let destinationScreen {
                panel.setFrame(
                    RecorderPanelPolicy.frame(
                        centeredOn: savedFrame,
                        contentSize: contentSize,
                        visibleFrame: destinationScreen.visibleFrame
                    ),
                    display: false
                )
            } else if let destinationScreen {
                panel.setFrame(
                    RecorderPanelPolicy.initialFrame(
                        contentSize: contentSize,
                        visibleFrame: destinationScreen.visibleFrame
                    ),
                    display: false
                )
            } else {
                panel.center()
            }
            hasPositionedPanel = true
        }

        let destination = RecorderPanelPolicy.frame(
            centeredOn: positionedFrame ?? panel.frame,
            layout: layout,
            visibleFrame: panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        )

        // Readiness updates are observed by the existing root. Replacing it
        // inside a zero-duration transaction interrupted press/selection state.
        if phaseChanged || (phase != .recording && panel.frame.size != destination.size) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                context.allowsImplicitAnimation = false
                // Do not collapse to a phase's bootstrap frame before SwiftUI
                // measures it and reserves space for the original size spring.
                if !keepsAnimationCanvas {
                    panel.setFrame(destination, display: false, animate: false)
                }
                if phaseChanged {
                    hostingView.rootView = makeRoot(for: phase)
                }
                panel.contentView?.layoutSubtreeIfNeeded()
                panel.contentView?.needsDisplay = true
                panel.invalidateShadow()
            }
            CATransaction.commit()
        }

        logger.info(
            "phase=\(String(describing: phase), privacy: .public) frame=\(self.panel.frame.width, privacy: .public)x\(self.panel.frame.height, privacy: .public)"
        )
        guard !hidesSetupForSelection else {
            transition.hide(panel, animated: true)
            return
        }
        if phaseChanged {
            isMinimizedByUser = false
        }
        if phase == .setup, isMinimizedByUser, !phaseChanged {
            return
        }
        if phaseChanged || !panel.isVisible || panel.alphaValue < 1 {
            transition.show(panel, animated: true)
        }
        if phase == .setup, shouldActivateSetup {
            NSApplication.shared.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func setCaptureSelectionActive(
        _ active: Bool,
        source: CaptureSource? = nil,
        restoringSetup: Bool = true
    ) {
        if selectionIsActive != active {
            if active { FirstUseTourController.controller(for: .recorder).suspend() }
            else { FirstUseTourController.controller(for: .recorder).resume() }
        }
        selectionIsActive = active
        selectionSource = active ? source : nil
        panel.level = CaptureWindowLevelPolicy.level(for: .recorderPanel(
            phase: currentPhase,
            selectionActive: active
        ))
        if hidesSetupForSelection {
            RecorderPopoverPresenter.shared.dismiss()
            panel.makeFirstResponder(nil)
            transition.hide(panel, animated: true)
        } else if !active, restoringSetup, currentPhase == .setup {
            present(phase: .setup)
        } else if active, currentPhase == .setup {
            present(phase: .setup)
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        FirstUseTourController.controller(for: .recorder).suspend()
        transition.hide(panel, animated: false)
    }

    func minimizeSetupBar() {
        guard currentPhase == .setup, !selectionIsActive else { return }
        isMinimizedByUser = true
        RecorderPopoverPresenter.shared.dismiss()
        panel.makeFirstResponder(nil)
        FirstUseTourController.controller(for: .recorder).suspend()
        transition.hide(panel, animated: true)
    }

    func bringToFront() {
        guard currentPhase != .editor, !hidesSetupForSelection else { return }
        let wasMinimized = isMinimizedByUser
        isMinimizedByUser = false
        transition.show(panel, animated: !panel.isVisible)
        NSApplication.shared.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if wasMinimized, currentPhase == .setup {
            WindowCoordinator.restoreMinimizedSetupCompanionWindows()
        }
    }

    func shutdown() {
        RecorderPopoverPresenter.shared.dismiss()
        transition.hide(panel, animated: false)
        panel.setIslandInteractionView(nil)
        panel.contentView = nil
        panel.close()
    }

    private func configurePanel(initialSize: NSSize) {
        panel.identifier = recorderMainWindowIdentifier
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView
        panel.appearance = nil
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Native shadow extends outside the compact content frame.
        panel.hasShadow = true
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // Keep the context current after a real move changes ColorSync profile.
        // No display-link, frame correction or drag-session patch participates.
        panel.displaysWhenScreenProfileChanges = true
        // macOS 15+ uses exactly one official SwiftUI WindowDragGesture. Older
        // systems retain AppKit's background movement as the compatibility
        // path; the two owners are never active together.
        if #available(macOS 15.0, *) {
            panel.isMovableByWindowBackground = false
        } else {
            panel.isMovableByWindowBackground = true
        }
        panel.acceptsMouseMovedEvents = true
        panel.tabbingMode = .disallowed
        panel.level = CaptureWindowLevelPolicy.level(for: .recorderPanel(
            phase: currentPhase,
            selectionActive: selectionIsActive
        ))
        // A recorder HUD must keep one stable overlay identity while moving
        // between displays with separate Spaces. This mirrors the camera HUD:
        // the behavior is fixed at construction and never toggled while held.
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle,
        ]
        panel.contentMinSize = initialSize
        panel.contentMaxSize = initialSize
        panel.delegate = self
    }

    func windowDidMove(_ notification: Notification) {
        guard hasPositionedPanel, notification.object as? NSWindow === panel else { return }
        panel.refreshPointerInteraction()
        let savedFrame = measuredWindowLayout.map {
            RecorderPanelPolicy.frame(centeredOn: panel.frame,
                contentSize: $0.placementSize, visibleFrame: nil)
        } ?? panel.frame
        UserDefaults.standard.set(
            NSStringFromRect(savedFrame),
            forKey: RecorderPanelPolicy.savedFrameKey
        )
    }
}

final class RecorderPanel: NSPanel {
    private lazy var pointerRegion = RecorderPanelPointerRegion(window: self)

    override func performClose(_ sender: Any?) {
        WindowCoordinator.minimizeSetupBar()
    }

    func setPointerInteractionEnabled(_ enabled: Bool) {
        pointerRegion.setEnabled(enabled)
    }

    func setIslandInteractionView(_ view: NSView?) {
        pointerRegion.setIslandView(view)
    }

    func refreshPointerInteraction() {
        pointerRegion.refresh()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
