import Foundation
import RecorderCore

/// 6 built-in master visual design languages for SREC's AI Director & Packaging 2.0.
/// Ordered with the 2 universally versatile minimalist styles first.
enum SRECMotionArtStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case pureAir
    case daylightStudio
    case cupertinoGlass
    case linearNoir
    case warmEditorial
    case kineticPulse

    var id: Self { self }

    var title: String {
        switch self {
        case .pureAir: return appLocalized("极简无界")
        case .daylightStudio: return appLocalized("现代柔白")
        case .cupertinoGlass: return appLocalized("光学毛玻璃")
        case .linearNoir: return appLocalized("暗黑流光")
        case .warmEditorial: return appLocalized("暖调杂志")
        case .kineticPulse: return appLocalized("高能律动")
        }
    }

    var badgeTag: String {
        switch self {
        case .pureAir: return appLocalized("百搭首选")
        case .daylightStudio: return appLocalized("清爽日常")
        case .cupertinoGlass: return appLocalized("果味质感")
        case .linearNoir: return appLocalized("极客科技")
        case .warmEditorial: return appLocalized("深度人文")
        case .kineticPulse: return appLocalized("爆款节奏")
        }
    }

    var summary: String {
        switch self {
        case .pureAir:
            return appLocalized("无厚重底框，光学微投影与极细呼吸线，明暗录屏都自然融合不抢戏。")
        case .daylightStudio:
            return appLocalized("温润云母白微透背板与弥散柔影，清爽百搭，适合教学与日常汇报。")
        case .cupertinoGlass:
            return appLocalized("多层磨砂折射、镜面内高光描边与丝滑弹簧阻尼，发布会级质感。")
        case .linearNoir:
            return appLocalized("深邃曜石底色、旋转微光细边框与等宽徽标，代码与 AI 产品绝配。")
        case .warmEditorial:
            return appLocalized("暖米纸感配色、衬线与无衬线混排及墨迹重点线，适合口播与知识专栏。")
        case .kineticPulse:
            return appLocalized("弹性过冲跳字、高对比活力胶囊与明快节奏感，适合短视频平台传播。")
        }
    }

    struct Tokens: Sendable {
        var surfaceCSS: String
        var openerBackdropCSS: String
        var textPrimary: String
        var textSecondary: String
        var defaultAccent: String
        var badgeTextOnAccent: String
        var borderCSS: String
        var shadowCSS: String
        var radiusPx: Int
        var fontStack: String
        var headingFontStack: String
        var springOvershoot: Double
        var backdropFilterCSS: String
        var isMinimalBorderless: Bool
    }

    var tokens: Tokens {
        switch self {
        case .pureAir:
            return Tokens(
                surfaceCSS: "rgba(18, 20, 24, 0.34)",
                openerBackdropCSS: "radial-gradient(circle at 24% 22%, rgba(94,129,244,0.22), rgba(12,14,18,0.92) 72%)",
                textPrimary: "#FFFFFF",
                textSecondary: "rgba(255,255,255,0.82)",
                defaultAccent: "#60A5FA",
                badgeTextOnAccent: "#0B1220",
                borderCSS: "1px solid rgba(255,255,255,0.16)",
                shadowCSS: "0 8px 28px rgba(0,0,0,0.22)",
                radiusPx: 14,
                fontStack: "-apple-system, 'SF Pro Display', 'PingFang SC', sans-serif",
                headingFontStack: "-apple-system, 'SF Pro Display', 'PingFang SC', sans-serif",
                springOvershoot: 0.04,
                backdropFilterCSS: "blur(14px) saturate(140%)",
                isMinimalBorderless: true
            )
        case .daylightStudio:
            return Tokens(
                surfaceCSS: "rgba(251, 250, 248, 0.94)",
                openerBackdropCSS: "linear-gradient(135deg, #FBFBFD 0%, #EEF2F7 100%)",
                textPrimary: "#141619",
                textSecondary: "#5A606B",
                defaultAccent: "#3B82F6",
                badgeTextOnAccent: "#FFFFFF",
                borderCSS: "1px solid rgba(15,23,42,0.08)",
                shadowCSS: "0 14px 36px rgba(15,23,42,0.12), 0 2px 6px rgba(15,23,42,0.06)",
                radiusPx: 18,
                fontStack: "-apple-system, 'SF Pro Rounded', 'PingFang SC', sans-serif",
                headingFontStack: "-apple-system, 'SF Pro Display', 'PingFang SC', sans-serif",
                springOvershoot: 0.08,
                backdropFilterCSS: "blur(18px) saturate(150%)",
                isMinimalBorderless: false
            )
        case .cupertinoGlass:
            return Tokens(
                surfaceCSS: "linear-gradient(160deg, rgba(34,37,44,0.78), rgba(18,20,26,0.86))",
                openerBackdropCSS: "radial-gradient(120% 100% at 15% 15%, #232A3B 0%, #0E1015 68%)",
                textPrimary: "#F8FAFC",
                textSecondary: "rgba(226,232,240,0.78)",
                defaultAccent: "#38BDF8",
                badgeTextOnAccent: "#06131F",
                borderCSS: "1px solid rgba(255,255,255,0.22)",
                shadowCSS: "0 18px 44px rgba(0,0,0,0.36), inset 0 1px 0 rgba(255,255,255,0.24)",
                radiusPx: 22,
                fontStack: "-apple-system, 'SF Pro Display', 'PingFang SC', sans-serif",
                headingFontStack: "-apple-system, 'SF Pro Display', 'PingFang SC', sans-serif",
                springOvershoot: 0.12,
                backdropFilterCSS: "blur(22px) saturate(175%)",
                isMinimalBorderless: false
            )
        case .linearNoir:
            return Tokens(
                surfaceCSS: "linear-gradient(180deg, rgba(19,20,26,0.95), rgba(11,12,16,0.97))",
                openerBackdropCSS: "radial-gradient(90% 85% at 50% 0%, #1E1B4B 0%, #090A0F 74%)",
                textPrimary: "#F4F4F6",
                textSecondary: "#9CA3AF",
                defaultAccent: "#818CF8",
                badgeTextOnAccent: "#090A0F",
                borderCSS: "1px solid rgba(129,140,248,0.38)",
                shadowCSS: "0 18px 48px rgba(0,0,0,0.52), 0 0 24px rgba(129,140,248,0.14)",
                radiusPx: 14,
                fontStack: "-apple-system, 'SF Pro Text', 'PingFang SC', sans-serif",
                headingFontStack: "-apple-system, 'SF Pro Display', 'PingFang SC', sans-serif",
                springOvershoot: 0.07,
                backdropFilterCSS: "blur(16px)",
                isMinimalBorderless: false
            )
        case .warmEditorial:
            return Tokens(
                surfaceCSS: "rgba(247, 242, 232, 0.96)",
                openerBackdropCSS: "linear-gradient(145deg, #F7F2E8 0%, #EAE1D0 100%)",
                textPrimary: "#231F1C",
                textSecondary: "#665E55",
                defaultAccent: "#D95D39",
                badgeTextOnAccent: "#FFFBF7",
                borderCSS: "1px solid rgba(35,31,28,0.12)",
                shadowCSS: "0 12px 32px rgba(35,31,28,0.13)",
                radiusPx: 12,
                fontStack: "'AlibabaPuHuiTi-3', 'PingFang SC', -apple-system, sans-serif",
                headingFontStack: "'New York', 'Songti SC', 'STSong', 'PingFang SC', serif",
                springOvershoot: 0.05,
                backdropFilterCSS: "none",
                isMinimalBorderless: false
            )
        case .kineticPulse:
            return Tokens(
                surfaceCSS: "rgba(16, 17, 21, 0.94)",
                openerBackdropCSS: "radial-gradient(100% 100% at 80% 20%, #311042 0%, #0D0E12 72%)",
                textPrimary: "#FFFFFF",
                textSecondary: "rgba(255,255,255,0.82)",
                defaultAccent: "#A3E635",
                badgeTextOnAccent: "#111805",
                borderCSS: "2px solid rgba(163,230,53,0.55)",
                shadowCSS: "0 16px 40px rgba(0,0,0,0.42)",
                radiusPx: 20,
                fontStack: "-apple-system, 'SF Pro Rounded', 'PingFang SC', sans-serif",
                headingFontStack: "-apple-system, 'SF Pro Rounded', 'PingFang SC', sans-serif",
                springOvershoot: 0.22,
                backdropFilterCSS: "blur(12px)",
                isMinimalBorderless: false
            )
        }
    }

    func preferredSubtitleStyle(existing: SubtitleStyle) -> SubtitleStyle {
        var next = existing
        switch self {
        case .pureAir:
            next.kineticMode = .minimalAir
            next.backgroundOpacity = 0.28
            next.entrance = .fade
            next.accentColor = HexColor(rgb24: 0x60A5FA)
        case .daylightStudio:
            next.kineticMode = .accentPill
            next.backgroundOpacity = 0.72
            next.entrance = .rise
            next.accentColor = HexColor(rgb24: 0x3B82F6)
        case .cupertinoGlass:
            next.kineticMode = .accentPill
            next.backgroundOpacity = 0.68
            next.entrance = .rise
            next.accentColor = HexColor(rgb24: 0x38BDF8)
        case .linearNoir:
            next.kineticMode = .accentPill
            next.backgroundOpacity = 0.86
            next.entrance = .fade
            next.accentColor = HexColor(rgb24: 0x818CF8)
        case .warmEditorial:
            next.kineticMode = .classic
            next.font = .serif
            next.backgroundOpacity = 0.78
            next.entrance = .fade
            next.accentColor = HexColor(rgb24: 0xD95D39)
        case .kineticPulse:
            next.kineticMode = .wordKaraoke
            next.font = .rounded
            next.fontScale = max(existing.fontScale, 0.036)
            next.backgroundOpacity = 0.84
            next.entrance = .pop
            next.accentColor = HexColor(rgb24: 0xA3E635)
        }
        next.autoAvoidBottomActivity = true
        return next
    }
}

/// 10 full-lifecycle parametric `.dmhtml` motion components with deterministic
/// `window.dogsc.seek(t)` entrance, living hold, and smooth optical exit.
enum SRECMotionComponentKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case heroOpener
    case chapterPill
    case rollingStep
    case tactileKeycap
    case spotlightCallout
    case metricCounter
    case wipeComparison
    case codeSpotlight
    case adaptiveLowerThird
    case summaryCTA

    var id: Self { self }

    var title: String {
        switch self {
        case .heroOpener: return appLocalized("大片开场标题卡")
        case .chapterPill: return appLocalized("悬浮章节进度条")
        case .rollingStep: return appLocalized("滚轮序号步骤签")
        case .tactileKeycap: return appLocalized("3D 按压快捷键")
        case .spotlightCallout: return appLocalized("SVG 引线聚光灯")
        case .metricCounter: return appLocalized("跳字增长指标卡")
        case .wipeComparison: return appLocalized("丝滑前后对比条")
        case .codeSpotlight: return appLocalized("核心结论 / 命令框")
        case .adaptiveLowerThird: return appLocalized("灵动讲者名牌")
        case .summaryCTA: return appLocalized("要点汇总行动片尾")
        }
    }

    var symbol: String {
        switch self {
        case .heroOpener: return "sparkles.tv"
        case .chapterPill: return "capsule.lefthalf.filled"
        case .rollingStep: return "list.number"
        case .tactileKeycap: return "keyboard"
        case .spotlightCallout: return "scope"
        case .metricCounter: return "chart.line.uptrend.xyaxis"
        case .wipeComparison: return "rectangle.split.2x1"
        case .codeSpotlight: return "terminal"
        case .adaptiveLowerThird: return "person.text.rectangle"
        case .summaryCTA: return "flag.checkered"
        }
    }

    var defaultDuration: Double {
        switch self {
        case .heroOpener: return 3.2
        case .chapterPill: return 3.4
        case .rollingStep: return 3.5
        case .tactileKeycap: return 2.6
        case .spotlightCallout: return 3.6
        case .metricCounter: return 3.6
        case .wipeComparison: return 4.0
        case .codeSpotlight: return 3.6
        case .adaptiveLowerThird: return 4.0
        case .summaryCTA: return 4.2
        }
    }

    var isFullCanvasMoment: Bool {
        self == .heroOpener || self == .summaryCTA
    }

    var microSFX: StudioMicroSFXKind {
        switch self {
        case .heroOpener: return .softWhoosh
        case .chapterPill: return .glassTap
        case .rollingStep: return .silkPop
        case .tactileKeycap: return .tactileKeyClick
        case .spotlightCallout: return .glassTap
        case .metricCounter: return .counterShimmer
        case .wipeComparison: return .softWhoosh
        case .codeSpotlight: return .silkPop
        case .adaptiveLowerThird: return .glassTap
        case .summaryCTA: return .warmResolve
        }
    }
}

struct SRECMotionComponentPayload: Codable, Equatable, Sendable {
    var kind: SRECMotionComponentKind
    var artStyle: SRECMotionArtStyle
    var badge: String = ""
    var title: String
    var detail: String = ""
    var metricValue: String = ""
    var secondaryLabel: String = ""
    var focusX: Double = 0.56
    var focusY: Double = 0.46
    var brandName: String = ""
    var brandSubtitle: String = ""
    var brandLogoDataURI: String? = nil
    var accentHex: String? = nil
    var duration: Double? = nil

    var resolvedDuration: Double {
        let raw = duration ?? kind.defaultDuration
        return min(max(raw, 1.2), 15.0)
    }
}

enum MotionDesignSystem {
    static let folderPrefix = "assets/srec-director"

    static func componentKind(forSourcePath path: String) -> SRECMotionComponentKind? {
        guard path.hasPrefix(folderPrefix + "/") else { return nil }
        let base = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        return SRECMotionComponentKind(rawValue: base)
    }

    static func isDirectorComponent(_ path: String) -> Bool {
        componentKind(forSourcePath: path) != nil
    }

    /// Maps semantic AI sections & content modes into rich, differentiated component types
    /// instead of collapsing everything into 3 legacy templates.
    static func recommendedComponent(
        for section: AutoOrganizeSection,
        mode: SRECContentMode,
        title: String,
        detail: String,
        indexInSection: Int = 0
    ) -> SRECMotionComponentKind {
        let combined = title + " " + detail
        let hasMetric = combined.range(of: #"[0-9]+(?:\.[0-9]+)?\s*(?:%|倍|x|X|ms|秒|fps|FPS)"#, options: .regularExpression) != nil
        let hasCommand = combined.range(of: #"(?:⌘|⌥|⌃|⇧|Cmd|Ctrl|Shift|git |npm |swift |brew |curl )"#, options: .regularExpression) != nil

        switch section {
        case .hook:
            return indexInSection == 0 ? .heroOpener : .chapterPill
        case .problem:
            return mode == .productIntroduction ? .wipeComparison : .chapterPill
        case .architecture:
            return .codeSpotlight
        case .demo:
            if hasCommand { return .tactileKeycap }
            return .spotlightCallout
        case .benefits:
            return hasMetric ? .metricCounter : .wipeComparison
        case .lowerThird:
            return .adaptiveLowerThird
        case .chapters:
            return (indexInSection == 0 && mode != .talkingHead) ? .heroOpener : .chapterPill
        case .steps:
            if hasCommand { return .tactileKeycap }
            return .rollingStep
        case .callToAction, .outro:
            return .summaryCTA
        case .captions, .pauses, .retakes, .motion, .cameraChoreography:
            return .rollingStep
        }
    }

    /// Inserts a rendered self-contained `.dmhtml` motion component into an `EditorStore`
    /// with optional procedural 48 kHz micro-SFX attached to `AnimationClip.soundtrack`.
    @MainActor
    @discardableResult
    static func insert(
        payload: SRECMotionComponentPayload,
        in store: EditorStore,
        package: URL,
        at time: Double,
        outputDuration: Double,
        enableMicroSFX: Bool = true,
        actionName: String? = nil
    ) throws -> UUID {
        guard outputDuration.isFinite, outputDuration > 0, time.isFinite else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        let root = package.standardizedFileURL.resolvingSymlinksInPath()
        let relativeDir = "\(folderPrefix)/\(UUID().uuidString.lowercased())"
        let dirURL = root.appendingPathComponent(relativeDir, isDirectory: true)
        guard dirURL.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let relativeFile = "\(relativeDir)/\(payload.kind.rawValue).dmhtml"
        let fileURL = root.appendingPathComponent(relativeFile)

        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        do {
            let html = buildHTML(for: payload)
            try Data(html.utf8).write(to: fileURL, options: .atomic)
            let dur = payload.resolvedDuration
            let safeStart = min(max(time, 0), max(outputDuration - min(0.25, outputDuration), 0))
            let clipDuration = max(min(dur, outputDuration - safeStart), min(0.25, outputDuration))
            let timing = OverlayTiming(startTime: safeStart, duration: clipDuration)

            var clip = AnimationClip(
                timing: timing,
                sourcePath: relativeFile,
                position: NormalizedPoint(x: 0.5, y: 0.5),
                width: 1.0,
                opacity: 1.0,
                properties: [:],
                layerIndex: store.project.timeline.visualLayer(for: timing)
            )
            if enableMicroSFX, let sound = StudioMicroSFXLibrary.visualSound(for: payload.kind.microSFX) {
                clip.soundtrack = sound
            }
            var timeline = store.project.timeline
            timeline.animationClips.append(clip)
            try store.replaceTimeline(with: timeline, actionName: actionName ?? payload.kind.title)
            store.selection = .animation(clip.id)
            return clip.id
        } catch {
            try? FileManager.default.removeItem(at: dirURL)
            throw error
        }
    }

    static func defaultPayload(
        kind: SRECMotionComponentKind,
        style: SRECMotionArtStyle,
        brand: BrandIdentityProfile,
        stepOrdinal: Int = 1
    ) -> SRECMotionComponentPayload {
        let accent = brand.showsSignature ? brand.accentHex : style.tokens.defaultAccent
        switch kind {
        case .heroOpener:
            return .init(kind: kind, artStyle: style, badge: "FEATURE", title: "核心亮点演示", detail: "用更清晰的画面节奏讲透每一个关键决策", brandName: brand.showsSignature ? brand.name : "", brandSubtitle: brand.subtitle, brandLogoDataURI: brand.logoDataURI, accentHex: accent)
        case .chapterPill:
            return .init(kind: kind, artStyle: style, badge: String(format: "CH.%02d", stepOrdinal), title: "第一部分 · 核心工作流", detail: "关键配置与实操要点", brandName: brand.showsSignature ? brand.name : "", brandLogoDataURI: brand.logoDataURI, accentHex: accent)
        case .rollingStep:
            return .init(kind: kind, artStyle: style, badge: String(format: "%02d", stepOrdinal), title: "打开项目配置面板", detail: "确认输入源与输出画幅", accentHex: accent)
        case .tactileKeycap:
            return .init(kind: kind, artStyle: style, badge: "⌘ + K", title: "唤起画布智能精修", detail: "圈选画面任意位置即时调整", accentHex: accent)
        case .spotlightCallout:
            return .init(kind: kind, artStyle: style, badge: "FOCUS", title: "点击此处一键应用", detail: "所有改动均在一个可撤销批次内安全提交", focusX: 0.62, focusY: 0.44, accentHex: accent)
        case .metricCounter:
            return .init(kind: kind, artStyle: style, badge: "成片效率提升", title: "3.8x", detail: "本机零等待实时透明合成与自动精剪", metricValue: "3.8x", accentHex: accent)
        case .wipeComparison:
            return .init(kind: kind, artStyle: style, badge: "升级前后对比", title: "生硬静态贴纸  →  全周期流体动效", detail: "弹簧阻尼入场 · 呼吸感驻留 · 光学柔化退场", secondaryLabel: "传统硬切模板", accentHex: accent)
        case .codeSpotlight:
            return .init(kind: kind, artStyle: style, badge: "TERMINAL", title: "srec director --style pure-air", detail: "零配置离线运行 · 保持 4K 矢量锐度", accentHex: accent)
        case .adaptiveLowerThird:
            let speakerTitle = brand.showsSignature && !brand.name.isEmpty ? brand.name : "主讲人"
            let speakerSub = !brand.subtitle.isEmpty ? brand.subtitle : "产品架构与实操演示"
            return .init(kind: kind, artStyle: style, badge: "SPEAKER", title: speakerTitle, detail: speakerSub, brandLogoDataURI: brand.logoDataURI, accentHex: accent)
        case .summaryCTA:
            return .init(kind: kind, artStyle: style, badge: "KEY TAKEAWAYS", title: "本期核心要点回顾", detail: "1. 确定目标受众与呈现风格\n2. 审阅关键操作证据与停顿\n3. 一键导出多平台高清成片", brandName: brand.showsSignature ? brand.name : "", brandSubtitle: brand.subtitle, brandLogoDataURI: brand.logoDataURI, accentHex: accent)
        }
    }

    // MARK: - Deterministic Self-Contained `.dmhtml` Generator

    static func buildHTML(for payload: SRECMotionComponentPayload) -> String {
        let tk = payload.artStyle.tokens
        let dur = payload.resolvedDuration
        let accent = (payload.accentHex?.isEmpty == false ? payload.accentHex! : tk.defaultAccent)
        let brandText = payload.brandName.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasBrand = !brandText.isEmpty

        func escHTML(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }

        // Build dogsc-params JSON in deterministic key order for native Inspector editing
        var paramPairs: [(String, Any)] = []
        switch payload.kind {
        case .tactileKeycap:
            paramPairs = [
                ("快捷键", payload.badge.isEmpty ? "⌘ K" : payload.badge),
                ("操作说明", payload.title),
                ("强调色", accent),
            ]
        case .rollingStep:
            paramPairs = [
                ("步骤", payload.badge.isEmpty ? "01" : payload.badge),
                ("标题", payload.title),
                ("补充说明", payload.detail),
                ("强调色", accent),
            ]
        case .adaptiveLowerThird:
            paramPairs = [
                ("姓名", payload.title),
                ("头衔与简介", payload.detail),
                ("强调色", accent),
            ]
        case .metricCounter:
            let metricDisplay = payload.metricValue.isEmpty ? payload.title : payload.metricValue
            paramPairs = [
                ("指标数值", metricDisplay),
                ("指标名称", payload.badge.isEmpty ? "核心指标" : payload.badge),
                ("详细说明", payload.detail),
                ("强调色", accent),
            ]
        default:
            paramPairs = [
                ("标题", payload.title),
                ("副标题", payload.detail),
                ("角标", payload.badge),
                ("强调色", accent),
            ]
            if hasBrand {
                paramPairs.append(("品牌署名", brandText))
            }
        }

        let paramsDict = Dictionary(uniqueKeysWithValues: paramPairs)
        let paramsJSON: String = {
            guard let data = try? JSONSerialization.data(withJSONObject: paramsDict, options: [.sortedKeys]) else {
                return "{}"
            }
            return String(decoding: data, as: UTF8.self)
        }()

        let logoImgHTML: String = {
            guard hasBrand, let uri = payload.brandLogoDataURI, !uri.isEmpty else { return "" }
            return "<img class=\"brand-logo\" src=\"\(escHTML(uri))\" alt=\"\" />"
        }()

        let brandChipHTML: String = hasBrand ? """
        <div class="brand-chip" id="brand-chip" data-name="品牌署名">
          \(logoImgHTML)
          <span class="brand-name" data-param="品牌署名">\(escHTML(brandText))</span>
        </div>
        """ : ""

        let bodyMarkup: String
        switch payload.kind {
        case .heroOpener:
            bodyMarkup = """
            <div class="full-stage opener-stage" id="stage">
              <div class="ambient-orb orb-a"></div>
              <div class="ambient-orb orb-b"></div>
              <div class="opener-card" id="card" data-name="开场主体">
                <div class="top-meta">
                  <span class="pill-tag" data-param="角标">\(escHTML(payload.badge.isEmpty ? "OVERVIEW" : payload.badge))</span>
                  \(brandChipHTML)
                </div>
                <h1 class="hero-title" data-param="标题" data-split="chars">\(escHTML(payload.title))</h1>
                <div class="accent-bar" id="accent-bar"></div>
                <p class="hero-detail" data-param="副标题">\(escHTML(payload.detail))</p>
              </div>
            </div>
            """

        case .chapterPill:
            bodyMarkup = """
            <aside class="chapter-pill surface-box" id="card" data-name="章节胶囊">
              <div class="ring-wrap">
                <svg viewBox="0 0 36 36" class="progress-ring">
                  <circle cx="18" cy="18" r="15" fill="none" stroke="rgba(128,128,128,0.25)" stroke-width="2.6"/>
                  <circle id="ring-bar" cx="18" cy="18" r="15" fill="none" stroke="var(--强调色)" stroke-width="2.8" stroke-linecap="round" stroke-dasharray="94.25" stroke-dashoffset="94.25"/>
                </svg>
                <span class="ring-num" data-param="角标">\(escHTML(payload.badge.isEmpty ? "01" : payload.badge))</span>
              </div>
              <div class="chapter-copy">
                <div class="chapter-title" data-param="标题">\(escHTML(payload.title))</div>
                \(payload.detail.isEmpty ? "" : "<div class=\"chapter-sub\" data-param=\"副标题\">\(escHTML(payload.detail))</div>")
              </div>
              \(brandChipHTML)
            </aside>
            """

        case .rollingStep:
            bodyMarkup = """
            <aside class="step-badge surface-box" id="card" data-name="步骤标签">
              <div class="step-num-pill" id="step-pill">
                <span data-param="步骤">\(escHTML(payload.badge.isEmpty ? "01" : payload.badge))</span>
              </div>
              <div class="step-texts">
                <div class="step-title" data-param="标题">\(escHTML(payload.title))</div>
                \(payload.detail.isEmpty ? "" : "<div class=\"step-detail\" data-param=\"补充说明\">\(escHTML(payload.detail))</div>")
              </div>
            </aside>
            """

        case .tactileKeycap:
            bodyMarkup = """
            <aside class="keycap-toast surface-box" id="card" data-name="快捷键提示">
              <div class="keycap-3d" id="keycap-3d">
                <kbd data-param="快捷键">\(escHTML(payload.badge.isEmpty ? "⌘ K" : payload.badge))</kbd>
              </div>
              <div class="keycap-label" data-param="操作说明">\(escHTML(payload.title))</div>
            </aside>
            """

        case .spotlightCallout:
            let fx = min(max(payload.focusX, 0.14), 0.86)
            let fy = min(max(payload.focusY, 0.16), 0.82)
            let placeLeft = fx > 0.54
            let cardX = placeLeft ? max(fx - 0.34, 0.06) : min(fx + 0.14, 0.62)
            let cardY = fy > 0.58 ? max(fy - 0.22, 0.12) : min(fy + 0.10, 0.74)
            let startX = Int((fx * 1920).rounded())
            let startY = Int((fy * 1080).rounded())
            let endX = Int(((cardX + (placeLeft ? 0.24 : 0.02)) * 1920).rounded())
            let endY = Int(((cardY + 0.05) * 1080).rounded())
            let ctrlX = (startX + endX) / 2
            bodyMarkup = """
            <div class="callout-stage" id="stage">
              <div class="spotlight-vignette" id="vignette" style="--fx:\(String(format: "%.1f%%", fx * 100));--fy:\(String(format: "%.1f%%", fy * 100));"></div>
              <svg class="callout-svg" viewBox="0 0 1920 1080" preserveAspectRatio="none">
                <circle id="target-pulse" cx="\(startX)" cy="\(startY)" r="34" fill="none" stroke="var(--强调色)" stroke-width="3.2"/>
                <circle cx="\(startX)" cy="\(startY)" r="7" fill="var(--强调色)"/>
                <path id="leader-line" d="M \(startX) \(startY) Q \(ctrlX) \(startY), \(endX) \(endY)" fill="none" stroke="var(--强调色)" stroke-width="3" stroke-linecap="round" stroke-dasharray="620" stroke-dashoffset="620"/>
              </svg>
              <aside class="callout-box surface-box" id="card" data-name="引线批注" style="left:\(String(format: "%.1f%%", cardX * 100));top:\(String(format: "%.1f%%", cardY * 100));">
                <span class="mini-kicker" data-param="角标">\(escHTML(payload.badge.isEmpty ? "HIGHLIGHT" : payload.badge))</span>
                <div class="callout-title" data-param="标题">\(escHTML(payload.title))</div>
                \(payload.detail.isEmpty ? "" : "<div class=\"callout-detail\" data-param=\"副标题\">\(escHTML(payload.detail))</div>")
              </aside>
            </div>
            """

        case .metricCounter:
            let metricDisplay = payload.metricValue.isEmpty ? payload.title : payload.metricValue
            bodyMarkup = """
            <aside class="metric-card surface-box" id="card" data-name="指标卡片">
              <div class="metric-kicker" data-param="指标名称">\(escHTML(payload.badge.isEmpty ? "关键指标" : payload.badge))</div>
              <div class="metric-number" id="metric-number" data-target="\(escHTML(metricDisplay))" data-param="指标数值">\(escHTML(metricDisplay))</div>
              <div class="metric-bar-track"><div class="metric-bar-fill" id="metric-bar"></div></div>
              \(payload.detail.isEmpty ? "" : "<div class=\"metric-detail\" data-param=\"详细说明\">\(escHTML(payload.detail))</div>")
            </aside>
            """

        case .wipeComparison:
            let beforeLabel = payload.secondaryLabel.isEmpty ? "优化前" : payload.secondaryLabel
            bodyMarkup = """
            <aside class="compare-banner surface-box" id="card" data-name="前后对比卡">
              <div class="compare-head">
                <span class="pill-tag" data-param="角标">\(escHTML(payload.badge.isEmpty ? "对比聚焦" : payload.badge))</span>
                <span class="compare-before">\(escHTML(beforeLabel))</span>
              </div>
              <div class="compare-main" data-param="标题">\(escHTML(payload.title))</div>
              <div class="wipe-track"><div class="wipe-beam" id="wipe-beam"></div></div>
              \(payload.detail.isEmpty ? "" : "<div class=\"compare-detail\" data-param=\"副标题\">\(escHTML(payload.detail))</div>")
            </aside>
            """

        case .codeSpotlight:
            bodyMarkup = """
            <aside class="code-card surface-box" id="card" data-name="命令与架构框">
              <div class="code-chrome">
                <span class="dot d1"></span><span class="dot d2"></span><span class="dot d3"></span>
                <span class="code-tag" data-param="角标">\(escHTML(payload.badge.isEmpty ? "WORKFLOW" : payload.badge))</span>
              </div>
              <div class="code-line"><span class="prompt-chevron">❯</span><code data-param="标题">\(escHTML(payload.title))</code></div>
              \(payload.detail.isEmpty ? "" : "<div class=\"code-note\" data-param=\"副标题\">\(escHTML(payload.detail))</div>")
            </aside>
            """

        case .adaptiveLowerThird:
            bodyMarkup = """
            <aside class="lower-third surface-box" id="card" data-name="讲者名牌">
              <div class="lt-accent-pillar" id="accent-bar"></div>
              \(logoImgHTML)
              <div class="lt-copy">
                <div class="lt-name" data-param="姓名">\(escHTML(payload.title))</div>
                \(payload.detail.isEmpty ? "" : "<div class=\"lt-role\" data-param=\"头衔与简介\">\(escHTML(payload.detail))</div>")
              </div>
            </aside>
            """

        case .summaryCTA:
            let bullets = payload.detail
                .split(whereSeparator: \.isNewline)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            let bulletsHTML = bullets.isEmpty
                ? "<li class=\"summary-item\" data-param=\"副标题\">\(escHTML(payload.detail))</li>"
                : bullets.enumerated().map { idx, line in
                    "<li class=\"summary-item\" style=\"--bi:\(idx)\"><span class=\"bullet-dot\"></span><span>\(escHTML(line))</span></li>"
                }.joined()
            bodyMarkup = """
            <div class="full-stage summary-stage" id="stage">
              <div class="ambient-orb orb-a"></div>
              <div class="summary-card surface-box" id="card" data-name="总结片尾">
                <div class="top-meta">
                  <span class="pill-tag" data-param="角标">\(escHTML(payload.badge.isEmpty ? "SUMMARY" : payload.badge))</span>
                  \(brandChipHTML)
                </div>
                <h1 class="summary-title" data-param="标题">\(escHTML(payload.title))</h1>
                <ul class="summary-list">\(bulletsHTML)</ul>
              </div>
            </div>
            """
        }

        let borderlessOverrides = tk.isMinimalBorderless ? """
        .surface-box {
          background: rgba(14, 17, 23, 0.26) !important;
          border: none !important;
          border-left: 3px solid var(--强调色) !important;
          box-shadow: none !important;
          text-shadow: 0 2px 14px rgba(0,0,0,0.55);
        }
        """ : ""

        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="dogsc-duration" content="\(String(format: "%.2f", dur))">
        <script type="application/json" id="dogsc-params">\(paramsJSON)</script>
        <style>
        :root {
          --强调色: \(accent);
          --surface: \(tk.surfaceCSS);
          --fg: \(tk.textPrimary);
          --fg-sub: \(tk.textSecondary);
          --badge-fg: \(tk.badgeTextOnAccent);
          --radius: \(tk.radiusPx)px;
        }
        * { box-sizing: border-box; margin: 0; padding: 0; }
        html, body {
          width: 100%; height: 100%; overflow: hidden;
          background: transparent;
          font-family: \(tk.fontStack);
          color: var(--fg);
          -webkit-font-smoothing: antialiased;
        }
        .surface-box {
          background: var(--surface);
          border: \(tk.borderCSS);
          border-radius: var(--radius);
          box-shadow: \(tk.shadowCSS);
          backdrop-filter: \(tk.backdropFilterCSS);
          -webkit-backdrop-filter: \(tk.backdropFilterCSS);
        }
        \(borderlessOverrides)
        .full-stage {
          position: relative; width: 100%; height: 100%;
          background: \(tk.openerBackdropCSS);
          display: flex; align-items: center; justify-content: center;
          padding: 6.5% 8%;
          overflow: hidden;
        }
        .ambient-orb {
          position: absolute; border-radius: 50%; pointer-events: none;
          filter: blur(64px); opacity: 0.36;
        }
        .orb-a { width: 42vw; height: 42vw; left: -8vw; top: -12vw; background: var(--强调色); }
        .orb-b { width: 34vw; height: 34vw; right: -6vw; bottom: -10vw; background: var(--强调色); opacity: 0.20; }
        .opener-card, .summary-card {
          position: relative; z-index: 2; width: min(86%, 1380px);
          padding: 52px 60px;
        }
        .opener-card { background: transparent; }
        .top-meta {
          display: flex; align-items: center; justify-content: space-between; gap: 18px;
          margin-bottom: 26px;
        }
        .pill-tag, .mini-kicker {
          display: inline-flex; align-items: center;
          padding: 6px 14px; border-radius: 999px;
          background: var(--强调色); color: var(--badge-fg);
          font-size: 20px; font-weight: 700; letter-spacing: 0.06em;
          text-transform: uppercase;
        }
        .brand-chip {
          display: inline-flex; align-items: center; gap: 10px;
          padding: 6px 14px 6px 8px; border-radius: 999px;
          background: rgba(128,128,128,0.14);
          font-size: 21px; font-weight: 600;
        }
        .brand-logo { width: 30px; height: 30px; border-radius: 7px; object-fit: contain; }
        .hero-title {
          font-family: \(tk.headingFontStack);
          font-size: clamp(48px, 4.6vw, 82px);
          line-height: 1.12; font-weight: 750; letter-spacing: -0.03em;
        }
        .accent-bar {
          width: 112px; height: 5px; border-radius: 99px;
          background: var(--强调色); margin: 28px 0 22px;
          transform-origin: left center;
        }
        .hero-detail {
          font-size: clamp(24px, 2.0vw, 34px); line-height: 1.45;
          color: var(--fg-sub); max-width: 88%;
        }
        /* Chapter Pill */
        .chapter-pill {
          position: absolute; left: 4.2%; top: 5.8%;
          display: flex; align-items: center; gap: 18px;
          padding: 12px 26px 12px 14px; max-width: 78%;
        }
        .ring-wrap { position: relative; width: 48px; height: 48px; display: grid; place-items: center; flex-shrink: 0; }
        .progress-ring { position: absolute; inset: 0; transform: rotate(-90deg); }
        .ring-num { font-size: 16px; font-weight: 750; font-variant-numeric: tabular-nums; }
        .chapter-title { font-size: 30px; font-weight: 680; letter-spacing: -0.02em; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .chapter-sub { font-size: 20px; color: var(--fg-sub); margin-top: 2px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        /* Rolling Step */
        .step-badge {
          position: absolute; left: 4.2%; top: 6.8%;
          display: flex; align-items: center; gap: 18px;
          padding: 11px 28px 11px 12px; max-width: 82%;
        }
        .step-num-pill {
          min-width: 54px; height: 50px; padding: 0 14px;
          border-radius: calc(var(--radius) - 4px);
          background: var(--强调色); color: var(--badge-fg);
          display: grid; place-items: center;
          font-size: 25px; font-weight: 800; font-variant-numeric: tabular-nums;
          flex-shrink: 0;
        }
        .step-title { font-size: 33px; font-weight: 660; letter-spacing: -0.02em; }
        .step-detail { font-size: 21px; color: var(--fg-sub); margin-top: 3px; }
        /* Tactile Keycap */
        .keycap-toast {
          position: absolute; right: 4.8%; bottom: 20%;
          display: flex; align-items: center; gap: 20px;
          padding: 13px 28px 14px 15px; max-width: 78%;
        }
        .keycap-3d kbd {
          display: inline-block; padding: 10px 20px;
          border-radius: 11px;
          background: linear-gradient(180deg, #FFFFFF 0%, #EAECEF 100%);
          color: #15171A;
          border: 1px solid rgba(0,0,0,0.12);
          border-bottom: 5px solid var(--强调色);
          font: 750 34px/1.1 -apple-system, 'SF Pro Rounded', sans-serif;
          box-shadow: 0 4px 10px rgba(0,0,0,0.18);
        }
        .keycap-label { font-size: 30px; font-weight: 620; }
        /* Spotlight Callout */
        .callout-stage { position: relative; width: 100%; height: 100%; }
        .spotlight-vignette {
          position: absolute; inset: 0;
          background: radial-gradient(circle 230px at var(--fx) var(--fy), rgba(0,0,0,0) 0%, rgba(0,0,0,0.34) 100%);
        }
        .callout-svg { position: absolute; inset: 0; width: 100%; height: 100%; pointer-events: none; }
        .callout-box {
          position: absolute; width: min(34%, 520px);
          padding: 18px 24px;
        }
        .mini-kicker { font-size: 16px; padding: 4px 10px; margin-bottom: 10px; }
        .callout-title { font-size: 29px; font-weight: 700; line-height: 1.24; }
        .callout-detail { font-size: 20px; color: var(--fg-sub); margin-top: 6px; line-height: 1.4; }
        /* Metric Counter */
        .metric-card {
          position: absolute; right: 5%; top: 14%;
          width: min(32%, 460px); padding: 24px 28px;
        }
        .metric-kicker { font-size: 20px; font-weight: 650; color: var(--fg-sub); text-transform: uppercase; letter-spacing: 0.04em; }
        .metric-number {
          font-family: \(tk.headingFontStack);
          font-size: 74px; font-weight: 800; line-height: 1.06;
          color: var(--强调色); margin: 8px 0 14px;
          font-variant-numeric: tabular-nums;
        }
        .metric-bar-track { width: 100%; height: 6px; border-radius: 99px; background: rgba(128,128,128,0.2); overflow: hidden; margin-bottom: 12px; }
        .metric-bar-fill { height: 100%; width: 100%; background: var(--强调色); transform-origin: left center; }
        .metric-detail { font-size: 20px; color: var(--fg-sub); line-height: 1.38; }
        /* Wipe Comparison */
        .compare-banner {
          position: absolute; left: 50%; bottom: 15%; transform: translateX(-50%);
          width: min(76%, 1160px); padding: 22px 30px;
        }
        .compare-head { display: flex; align-items: center; justify-content: space-between; margin-bottom: 12px; }
        .compare-before { font-size: 20px; color: var(--fg-sub); }
        .compare-main { font-size: 34px; font-weight: 720; letter-spacing: -0.02em; }
        .wipe-track { width: 100%; height: 5px; border-radius: 99px; background: rgba(128,128,128,0.22); margin: 14px 0 10px; overflow: hidden; }
        .wipe-beam { width: 100%; height: 100%; background: var(--强调色); transform-origin: left center; }
        .compare-detail { font-size: 21px; color: var(--fg-sub); }
        /* Code Spotlight */
        .code-card {
          position: absolute; left: 5%; bottom: 16%;
          width: min(68%, 980px); padding: 18px 26px 22px;
        }
        .code-chrome { display: flex; align-items: center; gap: 8px; margin-bottom: 14px; }
        .dot { width: 11px; height: 11px; border-radius: 50%; display: inline-block; }
        .d1 { background: #FF5F56; } .d2 { background: #FFBD2E; } .d3 { background: #27C93F; }
        .code-tag { margin-left: auto; font-size: 16px; font-weight: 700; color: var(--fg-sub); letter-spacing: 0.08em; }
        .code-line { display: flex; align-items: center; gap: 12px; font: 650 30px/1.3 Menlo, 'SF Mono', monospace; }
        .prompt-chevron { color: var(--强调色); font-weight: 800; }
        .code-note { margin-top: 10px; font-size: 20px; color: var(--fg-sub); }
        /* Adaptive Lower Third */
        .lower-third {
          position: absolute; left: 4.6%; bottom: 13.5%;
          display: flex; align-items: center; gap: 18px;
          padding: 15px 30px 16px 20px; max-width: 72%;
        }
        .lt-accent-pillar { width: 6px; align-self: stretch; min-height: 48px; border-radius: 99px; background: var(--强调色); transform-origin: center bottom; }
        .lt-name { font-family: \(tk.headingFontStack); font-size: 38px; font-weight: 740; line-height: 1.15; letter-spacing: -0.025em; }
        .lt-role { font-size: 22px; color: var(--fg-sub); margin-top: 4px; }
        /* Summary CTA */
        .summary-title { font-family: \(tk.headingFontStack); font-size: 56px; font-weight: 750; margin-bottom: 26px; letter-spacing: -0.03em; }
        .summary-list { list-style: none; display: flex; flex-direction: column; gap: 16px; }
        .summary-item { display: flex; align-items: center; gap: 16px; font-size: 30px; line-height: 1.38; }
        .bullet-dot { width: 12px; height: 12px; border-radius: 50%; background: var(--强调色); flex-shrink: 0; }
        </style>
        </head>
        <body>
        \(bodyMarkup)
        <script>
        (() => {
          const total = \(String(format: "%.4f", dur));
          const enterDur = Math.min(0.40, total * 0.28);
          const exitDur = Math.min(0.28, total * 0.22);
          const overshoot = \(String(format: "%.3f", tk.springOvershoot));

          function clamp(v, a, b) { return Math.max(a, Math.min(b, v)); }
          function easeOutCubic(x) { const u = 1 - clamp(x, 0, 1); return 1 - u * u * u; }
          function easeInCubic(x) { const u = clamp(x, 0, 1); return u * u * u; }
          function springEnter(x) {
            const p = clamp(x, 0, 1);
            if (p >= 1) return 1;
            const base = 1 - Math.pow(1 - p, 3);
            const wave = Math.sin(p * Math.PI * 1.65) * (1 - p) * overshoot;
            return base + wave;
          }

          function updateMetricCounter(progress) {
            const el = document.getElementById('metric-number');
            if (!el) return;
            const raw = el.getAttribute('data-target') || el.textContent || '';
            const m = raw.match(/^([^0-9+-]*)([+-]?\\d+(?:\\.\\d+)?)(.*)$/);
            if (!m) return;
            const prefix = m[1], target = parseFloat(m[2]), suffix = m[3];
            const decimals = (m[2].split('.')[1] || '').length;
            const current = target * easeOutCubic(progress);
            el.textContent = prefix + current.toFixed(decimals) + suffix;
          }

          window.dogsc = {
            params(p) {
              const m = document.getElementById('metric-number');
              if (m && p && typeof p['指标数值'] === 'string') {
                m.setAttribute('data-target', p['指标数值']);
              }
            },
            seek(t) {
              const time = clamp(t, 0, total);
              const enterP = enterDur > 0 ? clamp(time / enterDur, 0, 1) : 1;
              const exitRemain = exitDur > 0 ? clamp((total - time) / exitDur, 0, 1) : 1;
              const sEnter = springEnter(enterP);
              const sExit = easeOutCubic(exitRemain);
              const visibility = Math.min(easeOutCubic(enterP), sExit);
              const breath = Math.sin(time * 2.4) * 1.6 * clamp(enterP, 0, 1) * clamp(exitRemain, 0, 1);

              const card = document.getElementById('card');
              const isCenteredCompare = card && card.classList.contains('compare-banner');
              if (card) {
                const yOffset = (1 - sEnter) * 24 - (1 - sExit) * 14 + breath;
                const scale = (0.94 + 0.06 * sEnter) * (0.965 + 0.035 * sExit);
                const tx = isCenteredCompare ? 'translateX(-50%) ' : '';
                card.style.opacity = visibility.toFixed(4);
                card.style.transform = tx + `translate3d(0, ${yOffset.toFixed(2)}px, 0) scale(${scale.toFixed(4)})`;
              }

              const stage = document.getElementById('stage');
              if (stage && stage.classList.contains('full-stage')) {
                stage.style.opacity = visibility.toFixed(4);
              }
              const vignette = document.getElementById('vignette');
              if (vignette) vignette.style.opacity = visibility.toFixed(4);

              const units = document.querySelectorAll('.dogsc-unit');
              units.forEach((u, idx) => {
                const delay = Math.min(idx * 0.018, 0.24);
                const up = clamp((time - delay) / Math.max(enterDur, 0.22), 0, 1);
                const us = springEnter(up);
                u.style.display = 'inline-block';
                u.style.opacity = Math.min(easeOutCubic(up), sExit).toFixed(4);
                u.style.transform = `translate3d(0, ${((1 - us) * 18).toFixed(2)}px, 0)`;
              });

              const bar = document.getElementById('accent-bar') || document.getElementById('metric-bar') || document.getElementById('wipe-beam');
              if (bar) {
                const bp = clamp((time - 0.06) / 0.52, 0, 1);
                bar.style.transform = `scaleX(${easeOutCubic(bp).toFixed(4)})`;
              }

              const ring = document.getElementById('ring-bar');
              if (ring) {
                const rp = clamp(time / Math.max(total - exitDur, 0.4), 0, 1);
                ring.style.strokeDashoffset = (94.25 * (1 - rp)).toFixed(2);
              }

              const keycap = document.getElementById('keycap-3d');
              if (keycap) {
                // Realistic key press dip at 0.22s..0.44s
                const pressWindow = clamp((time - 0.16) / 0.26, 0, 1);
                const dip = Math.sin(pressWindow * Math.PI) * 4.5;
                keycap.style.transform = `translateY(${dip.toFixed(2)}px) scale(${(1 - dip * 0.008).toFixed(4)})`;
              }

              const leader = document.getElementById('leader-line');
              if (leader) {
                const lp = clamp((time - 0.05) / 0.42, 0, 1);
                leader.style.strokeDashoffset = (620 * (1 - easeOutCubic(lp))).toFixed(2);
                leader.style.opacity = sExit.toFixed(4);
              }
              const pulse = document.getElementById('target-pulse');
              if (pulse) {
                const wave = 1 + 0.12 * Math.sin(time * 5.0);
                pulse.style.transformOrigin = `${pulse.getAttribute('cx')}px ${pulse.getAttribute('cy')}px`;
                pulse.style.transform = `scale(${(wave * clamp(sEnter, 0.2, 1.2)).toFixed(4)})`;
                pulse.style.opacity = visibility.toFixed(4);
              }

              updateMetricCounter(clamp((time - 0.08) / 0.72, 0, 1));

              const items = document.querySelectorAll('.summary-item');
              items.forEach((li, idx) => {
                const lp = clamp((time - 0.12 - idx * 0.11) / 0.34, 0, 1);
                li.style.opacity = Math.min(easeOutCubic(lp), sExit).toFixed(4);
                li.style.transform = `translate3d(${((1 - easeOutCubic(lp)) * 20).toFixed(2)}px, 0, 0)`;
              });
            }
          };
          window.dogsc.seek(0);
        })();
        </script>
        </body>
        </html>
        """
    }
}
