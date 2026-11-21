import AppKit
import WebKit

/// Hosts exactly one card's OpenMotion workspace. The caller owns the project
/// version and restores the native selection once this sheet returns.
@MainActor
final class SOPCStudioWindow: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    static func edit(session: SOPCStudioSession, owner: NSWindow?,
                     apply: @escaping @MainActor () async throws -> Void) async throws -> Bool {
        guard let url = URLComponents(url: session.url, resolvingAgainstBaseURL: false),
              url.scheme == "http", url.host == "127.0.0.1", url.port != nil,
              url.user == nil, url.password == nil, url.path == "/srec/studio" else {
            throw SOPCComparisonError(appLocalized("动效编辑器地址无效，请重新打开。"))
        }
        try Task.checkCancellation()
        let editor = SOPCStudioWindow(session: session, apply: apply)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                editor.continuation = continuation
                editor.present(owner: owner)
            }
        } onCancel: {
            Task { @MainActor in editor.finish(.failure(CancellationError())) }
        }
    }

    // WebKit suspends animation frames when a new sheet is briefly occluded.
    // OpenMotion waits for three stable frames before unveiling the timeline.
    // During startup only, allow an overdue frame to finish using a timer.
    private static let startupFrames = WKUserScript(source: """
        if (window.parent !== window && location.pathname === '/' &&
            new URLSearchParams(location.search).get('hostChrome') === '1') {
          const frame = window.requestAnimationFrame.bind(window);
          const cancel = window.cancelAnimationFrame.bind(window);
          const timers = new Map();
          let booting = true;
          window.requestAnimationFrame = callback => {
            if (!booting) return frame(callback);
            const id = frame(time => {
              clearTimeout(timers.get(id)); timers.delete(id); callback(time);
            });
            timers.set(id, setTimeout(() => {
              cancel(id); timers.delete(id); callback(performance.now());
            }, 150));
            return id;
          };
          window.cancelAnimationFrame = id => {
            clearTimeout(timers.get(id)); timers.delete(id); cancel(id);
          };
          window.srecDidPresentTimeline = () => { booting = false; };
        }
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false)

    private let session: SOPCStudioSession
    private let applyChange: @MainActor () async throws -> Void
    private let browser: WKWebView
    private let status = NSTextField(labelWithString: "")
    private let applyButton = NSButton()
    private let cancelButton = NSButton()
    private let retryButton = NSButton()
    private let fadeControl = NSPopUpButton()
    private var continuation: CheckedContinuation<Bool, any Error>?
    private var operation: Task<Void, Never>?
    private var loadTimeout: Task<Void, Never>?
    private var ownerObserver: NSObjectProtocol?
    private var ready = false
    private var busy = false
    private var hasRules = false
    private let ruleID = "SREC-Card-" + UUID().uuidString

    private init(session: SOPCStudioSession, apply: @escaping @MainActor () async throws -> Void) {
        self.session = session
        applyChange = apply
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(Self.startupFrames)
        configuration.preferences.inactiveSchedulingPolicy = .none
        browser = WKWebView(frame: .zero, configuration: configuration)
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init(window: panel)
        panel.isReleasedWhenClosed = false
        panel.title = appLocalized("编辑动效")
        panel.minSize = NSSize(width: 820, height: 540)
        panel.delegate = self
        browser.navigationDelegate = self
        browser.configuration.userContentController.add(self, name: "srecCard")
        browser.setAccessibilityIdentifier("studio.web")
        let root = NSStackView()
        root.orientation = .vertical
        root.spacing = 0
        root.alignment = .leading
        panel.contentView = root
        root.addArrangedSubview(browser)
        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.spacing = 10
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        root.addArrangedSubview(bar)
        NSLayoutConstraint.activate([
            browser.widthAnchor.constraint(equalTo: root.widthAnchor),
            bar.widthAnchor.constraint(equalTo: root.widthAnchor),
            bar.heightAnchor.constraint(equalToConstant: 52)
        ])
        bar.addArrangedSubview(NSTextField(labelWithString: appLocalized("入场")))
        fadeControl.addItems(withTitles: [appLocalized("沿用片段动效"), appLocalized("淡入")])
        fadeControl.target = self
        fadeControl.action = #selector(changeFade)
        fadeControl.setAccessibilityLabel(appLocalized("入场"))
        fadeControl.setAccessibilityIdentifier("studio.fade")
        bar.addArrangedSubview(fadeControl)
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.setAccessibilityIdentifier("studio.status")
        bar.addArrangedSubview(status)
        for (button, title, action, id) in [
            (retryButton, "重试载入", #selector(reload), "studio.retry"),
            (cancelButton, "取消", #selector(cancel), "studio.cancel"),
            (applyButton, "应用到视频", #selector(applyToVideo), "studio.apply")
        ] {
            button.title = appLocalized(title)
            button.bezelStyle = .rounded
            button.target = self
            button.action = action
            button.setAccessibilityIdentifier(id)
            bar.addArrangedSubview(button)
        }
        cancelButton.keyEquivalent = "\u{1b}"
        applyButton.keyEquivalent = "\r"
        retryButton.isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    private func present(owner: NSWindow?) {
        guard let window else { finish(.failure(CancellationError())); return }
        if let owner, owner.isVisible, owner.attachedSheet == nil {
            owner.beginSheet(window)
            ownerObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                object: owner, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish(.failure(CancellationError())) }
            }
        } else {
            window.center()
            window.makeKeyAndOrderFront(nil)
        }
        reload()
    }

    private func showStatus(_ message: String) {
        status.stringValue = message
        status.toolTip = message
        applyButton.isEnabled = ready && !busy
        fadeControl.isEnabled = ready && !busy
        cancelButton.isEnabled = !busy
    }

    private func loading() {
        ready = false
        retryButton.isHidden = true
        showStatus(appLocalized("正在载入动效编辑器…"))
        loadTimeout?.cancel()
        loadTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(55)) } catch { return }
            self?.failedLoad(appLocalized("动效编辑器载入超时。"))
        }
    }

    @objc private func reload() {
        loading()
        operation?.cancel()
        operation = Task { [weak self] in
            guard let self else { return }
            do {
                if !hasRules {
                    let port = session.url.port!
                    let rules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^http://127\\.0\\.0\\.1:"# + String(port) + #"/"},"action":{"type":"ignore-previous-rules"}},{"trigger":{"url-filter":"^ws://127\\.0\\.0\\.1:"# + String(port) + #"/"},"action":{"type":"ignore-previous-rules"}}]"#
                    let store = WKContentRuleListStore.default()!
                    guard let list = try await store.compileContentRuleList(forIdentifier: ruleID, encodedContentRuleList: rules) else {
                        throw SOPCComparisonError(appLocalized("无法启动本地动效编辑器。"))
                    }
                    guard continuation != nil else { try? await store.removeContentRuleList(forIdentifier: ruleID); return }
                    browser.configuration.userContentController.add(list)
                    hasRules = true
                }
                try Task.checkCancellation()
                browser.load(URLRequest(url: session.url))
            } catch {
                if !Task.isCancelled { failedLoad(error.localizedDescription) }
            }
        }
    }

    private func failedLoad(_ message: String) {
        guard continuation != nil else { return }
        loadTimeout?.cancel()
        ready = false
        busy = false
        retryButton.isHidden = false
        showStatus(message)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url == session.url,
              let data = message.body as? [String: Any] else { return }
        if let error = data["error"] as? String { failedLoad(error); return }
        guard data["ready"] as? Bool == true else { return }
        loadTimeout?.cancel()
        ready = true
        busy = false
        fadeControl.selectItem(at: data["fade"] as? Bool == true ? 1 : 0)
        showStatus(appLocalized("取消会保留草稿。"))
    }

    @objc private func changeFade() {
        guard ready, !busy else { return }
        let enabled = fadeControl.indexOfSelectedItem == 1
        busy = true
        showStatus(appLocalized("正在保存动效草稿…"))
        operation = Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await browser.callAsyncJavaScript("return await window.srecCard.fade(enabled);",
                    arguments: ["enabled": enabled], in: nil, contentWorld: .page)
                if !Task.isCancelled {
                    busy = false
                    showStatus(appLocalized("动效草稿已保存。"))
                }
            } catch {
                if !Task.isCancelled {
                    busy = false
                    fadeControl.selectItem(at: enabled ? 0 : 1)
                    showStatus(Self.readableError(error))
                }
            }
        }
    }

    private static func readableError(_ error: Error) -> String {
        let info = (error as NSError).userInfo
        if let detail = info["WKJavaScriptExceptionMessage"] as? String { return detail }
        return error.localizedDescription
    }

    @objc private func cancel() { settle(apply: false) }
    @objc private func applyToVideo() { settle(apply: true) }

    private func settle(apply: Bool) {
        guard !busy, continuation != nil else { return }
        guard ready else { if !apply { finish(.success(false)) }; return }
        busy = true
        showStatus(appLocalized("正在保存动效草稿…"))
        operation = Task { [weak self] in
            guard let self else { return }
            do {
                let changed = try await browser.callAsyncJavaScript("return await window.srecCard.finish();",
                    arguments: [:], in: nil, contentWorld: .page)
                try Task.checkCancellation()
                guard let changed = changed as? Bool else {
                    throw SOPCComparisonError(appLocalized("无法确认动效草稿是否已保存。"))
                }
                if changed && apply {
                    showStatus(appLocalized("正在应用动效…"))
                    // Freeze the surface until the canonical snapshot is copied.
                    try await applyChange()
                }
                try Task.checkCancellation()
                finish(.success(changed && apply))
            } catch {
                guard !Task.isCancelled else { return }
                _ = try? await browser.evaluateJavaScript("window.srecCard?.unlock()")
                busy = false
                showStatus(Self.readableError(error))
                if !apply, let window {
                    let alert = NSAlert()
                    alert.messageText = appLocalized("动效草稿尚未保存")
                    alert.informativeText = Self.readableError(error)
                    alert.addButton(withTitle: appLocalized("继续编辑"))
                    alert.addButton(withTitle: appLocalized("离开编辑器"))
                    alert.beginSheetModal(for: window) { [weak self] response in
                        if response == .alertSecondButtonReturn { self?.finish(.success(false)) }
                    }
                }
            }
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        cancel()
        return false
    }

    private func finish(_ result: Result<Bool, any Error>) {
        guard let continuation else { return }
        self.continuation = nil
        loadTimeout?.cancel()
        operation?.cancel()
        browser.stopLoading()
        browser.configuration.userContentController.removeScriptMessageHandler(forName: "srecCard")
        browser.navigationDelegate = nil
        if let ownerObserver { NotificationCenter.default.removeObserver(ownerObserver) }
        if let window {
            window.delegate = nil
            if let owner = window.sheetParent { owner.endSheet(window) }
            window.orderOut(nil)
        }
        if hasRules {
            let id = ruleID
            Task { try? await WKContentRuleListStore.default()?.removeContentRuleList(forIdentifier: id) }
        }
        continuation.resume(with: result)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { failedLoad(error.localizedDescription) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failedLoad(appLocalized("动效编辑器已中断，可以重新载入。"))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard !navigationAction.shouldPerformDownload, let frame = navigationAction.targetFrame,
              let url = navigationAction.request.url else { return .cancel }
        if frame.isMainFrame { return url == session.url ? .allow : .cancel }
        if url.scheme == "about", ["blank", "srcdoc"].contains(url.path) { return .allow }
        if url.scheme == "blob", url.absoluteString.hasPrefix("blob:http://127.0.0.1:\(session.url.port!)/") { return .allow }
        guard url.scheme == "http", url.host == "127.0.0.1", url.port == session.url.port else { return .cancel }
        if url.path == "/" {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard query.contains(URLQueryItem(name: "hostChrome", value: "1")),
                  query.contains(URLQueryItem(name: "project", value: "project")),
                  !query.contains(where: { $0.name == "page" || $0.name == "session" }) else { return .cancel }
        }
        return .allow
    }
}
