import AppKit
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class CameraBeautyStudioWindowController: NSObject, NSWindowDelegate {
    static let shared = CameraBeautyStudioWindowController()
    private var window: NSWindow?
    private weak var boundModel: AppModel?

    func show(model: AppModel) {
        boundModel = model
        if let existing = window {
            existing.contentView = NSHostingView(rootView: CameraBeautyStudioView(model: model))
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let panel = EscapeDismissibleWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "SREC 实时美颜滤镜工作台"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 800, height: 520)
        panel.level = .floating
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: CameraBeautyStudioView(model: model))
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = panel
    }

    func close() {
        boundModel?.setComparingOriginalBeauty(false)
        window?.orderOut(nil)
    }

    func windowWillClose(_ notification: Notification) {
        boundModel?.setComparingOriginalBeauty(false)
    }
}

private enum BeautyStudioTab: String, CaseIterable, Identifiable {
    case skin = "美肤去纹"
    case contour = "脸型轮廓"
    case features = "五官精雕"
    case filter = "滤镜画质"
    case makeup = "整妆风格"
    case funAndBg = "背景趣味"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .skin: "sparkles"
        case .contour: "face.smiling"
        case .features: "wand.and.stars"
        case .filter: "camera.filters"
        case .makeup: "paintbrush.pointed"
        case .funAndBg: "person.and.background.dotted"
        }
    }
}

struct CameraBeautyStudioView: View {
    @ObservedObject var model: AppModel
    @State private var selectedTab: BeautyStudioTab = .skin
    @State private var showEngineDiagnostics = false
    @GestureState private var isHoldingCompareOriginal = false

    var body: some View {
        HStack(spacing: 0) {
            previewColumn
                .frame(minWidth: 360, idealWidth: 410, maxWidth: .infinity)
            Divider()
            controlsColumn
                .frame(width: 450)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Left Live Mirror Column

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles.tv")
                    .font(.system(size: 14, weight: .semibold))
                Text("实时镜头美颜预览")
                    .font(.appUI(size: 14, weight: .semibold))
                Spacer()
                statusBadge
            }
            .padding(.top, 14)

            ZStack {
                RecorderCameraPreview(
                    sink: model.beautyStudioFrameSink,
                    mirrored: model.recordingCameraMirrored
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )

                if !model.configuration.recordsCamera {
                    VStack(spacing: 10) {
                        Image(systemName: "video.slash")
                            .font(.system(size: 28))
                            .foregroundStyle(.secondary)
                        Text("尚未启用摄像头")
                            .font(.appUI(size: 13, weight: .semibold))
                        if let first = model.availableCameras.first {
                            Button("开启 \(first.name)") {
                                model.selectCamera(first)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else if model.isComparingOriginalBeauty {
                    VStack {
                        Text("原片画面对比中")
                            .font(.appUI(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.65), in: Capsule())
                            .padding(.top, 12)
                        Spacer()
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }
            }
            .animation(.easeOut(duration: 0.16), value: model.isComparingOriginalBeauty)
            .overlay(alignment: .bottom) {
                HStack(spacing: 10) {
                    Button {
                        model.recordingCameraMirrored.toggle()
                    } label: {
                        Label(model.recordingCameraMirrored ? "已镜像" : "未镜像", systemImage: "arrow.left.and.right")
                            .font(.appUI(size: 11, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Text(model.isComparingOriginalBeauty ? "松开恢复美颜" : "按住对比原片")
                        .font(.appUI(size: 11, weight: .semibold))
                        .foregroundStyle(model.isComparingOriginalBeauty ? .white : .primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            model.isComparingOriginalBeauty
                                ? AnyShapeStyle(Color.accentColor)
                                : AnyShapeStyle(.ultraThinMaterial),
                            in: Capsule()
                        )
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .updating($isHoldingCompareOriginal) { _, state, _ in
                                    state = true
                                }
                        )
                }
                .padding(12)
            }
            .onChange(of: isHoldingCompareOriginal) { _, holding in
                model.setComparingOriginalBeauty(holding)
            }
            .onDisappear {
                model.setComparingOriginalBeauty(false)
            }

            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(Color.accentColor)
                    .font(.system(size: 12))
                Text("你在「自然模式」和「夸张模式」下的所有微调都会自动独立保存，下次打开软件录像直接生效。")
                    .font(.appUI(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 16)
    }

    private var statusBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(badgeColor)
                .frame(width: 7, height: 7)
            Text(model.recordingCameraBeauty.isEnabled ? model.cameraBeautyDiagnostics.detail : "原始画面")
                .font(.appUI(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }

    private var badgeColor: Color {
        guard model.recordingCameraBeauty.isEnabled else { return .secondary }
        switch model.cameraBeautyDiagnostics.state {
        case .ready: return .green
        case .analysing: return .orange
        case .degraded: return .yellow
        case .noFace, .idle: return .secondary
        }
    }

    // MARK: - Right Controls Column

    private var controlsColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
                .padding(.top, 14)
                .padding(.horizontal, 16)

            modeSelectorSection
                .padding(.horizontal, 16)

            if model.recordingCameraBeauty.captureMode == .beauty {
                tabBarSection
                    .padding(.horizontal, 16)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch selectedTab {
                        case .skin: skinTab
                        case .contour: contourTab
                        case .features: featuresTab
                        case .filter: filterTab
                        case .makeup: makeupTab
                        case .funAndBg: funAndBackgroundTab
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            } else {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text("实时美颜当前已关闭")
                        .font(.appUI(size: 14, weight: .semibold))
                    Text("开启右上角开关，或直接点击上方「自然模式 / 夸张模式」即可使用你预设好的美颜滤镜。")
                        .font(.appUI(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("录前美颜滤镜预设")
                    .font(.appUI(size: 15, weight: .bold))
                Text("一次调好，每次录像一键启用")
                    .font(.appUI(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.recordingCameraBeauty.captureMode == .beauty && model.isActiveBeautyModeCustomized {
                Button("恢复此模式默认") {
                    model.resetActiveBeautyModeSlotToDefault()
                }
                .font(.appUI(size: 11, weight: .medium))
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Toggle("", isOn: Binding(
                get: { model.recordingCameraBeauty.captureMode == .beauty },
                set: { model.setRecordingCameraBeautyEnabled($0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)

            Button(appLocalized("完成")) {
                CameraBeautyStudioWindowController.shared.close()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .keyboardShortcut(.defaultAction)
            .padding(.leading, 4)
        }
    }

    private var modeSelectorSection: some View {
        HStack(spacing: 8) {
            ForEach(CameraBeautyProfileStore.ModeSlot.allCases) { slot in
                let isSelected = model.recordingCameraBeauty.captureMode == .beauty
                    && model.activeBeautyModeSlot == slot
                let customized = CameraBeautyProfileStore.isCustomized(slot)
                Button {
                    model.selectRecordingBeautyModeSlot(slot)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Text(slot.label)
                                .font(.appUI(size: 13, weight: .semibold))
                            Spacer()
                            if customized {
                                Text("已定制")
                                    .font(.appUI(size: 9, weight: .semibold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        isSelected ? Color.white.opacity(0.24) : Color.accentColor.opacity(0.14),
                                        in: Capsule()
                                    )
                            }
                        }
                        Text(slot.detail)
                            .font(.appUI(size: 10))
                            .opacity(isSelected ? 0.9 : 0.65)
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        isSelected ? Color.accentColor : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var tabBarSection: some View {
        HStack(spacing: 4) {
            ForEach(BeautyStudioTab.allCases) { tab in
                let active = selectedTab == tab
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 12, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.appUI(size: 10, weight: active ? .semibold : .medium))
                    }
                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        active ? Color.accentColor.opacity(0.12) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Tab 1: Skin & Facial Line Retouching

    private var skinTab: some View {
        VStack(alignment: .leading, spacing: 11) {
            groupHeader("肤质底妆精修（保留毛孔质感 · 避开眼眉唇）")
            percentSlider("磨皮柔肤", value: $model.recordingCameraBeauty.smoothing)
            percentSlider("冷白提亮", value: $model.recordingCameraBeauty.whitening)
            percentSlider("红润气色", value: $model.recordingCameraBeauty.rosy)
            percentSlider("匀肤遮瑕", value: $model.recordingCameraBeauty.evenSkin)
            percentSlider("通透清晰", value: $model.recordingCameraBeauty.clarity)
            percentSlider("细节锐化", value: $model.recordingCameraBeauty.sharpen)

            Divider().padding(.vertical, 2)
            groupHeader("面部去纹与亮眼美牙（凹陷暗沟精准填平）")
            percentSlider("祛鼻泪沟纹", value: $model.recordingCameraBeauty.removeTearTrough)
            percentSlider("祛黑眼圈", value: $model.recordingCameraBeauty.removePouch)
            percentSlider("祛法令纹", value: $model.recordingCameraBeauty.nasolabialSoftening)
            percentSlider("祛抬头纹", value: $model.recordingCameraBeauty.removeForeheadLines)
            percentSlider("眼神亮眼", value: $model.recordingCameraBeauty.brightenEyes)
            percentSlider("亮白美牙", value: $model.recordingCameraBeauty.whitenTeeth)
        }
    }

    // MARK: - Tab 2: Face Contour

    private var contourTab: some View {
        VStack(alignment: .leading, spacing: 11) {
            groupHeader("骨相轮廓雕塑（478 点实时跟随 · 往右拉收窄紧致）")
            percentSlider("自然瘦脸", value: $model.recordingCameraBeauty.faceSlimming)
            percentSlider("V脸收尖", value: $model.recordingCameraBeauty.vFace)
            percentSlider("精致窄脸", value: $model.recordingCameraBeauty.faceNarrow)
            percentSlider("柔和颧骨", value: $model.recordingCameraBeauty.cheekbone)
            percentSlider("清晰下颌", value: $model.recordingCameraBeauty.jawline)
            percentSlider("丰太阳穴", value: $model.recordingCameraBeauty.templeFullness)
            percentSlider("上镜小头", value: $model.recordingCameraBeauty.shrinkHead)

            Divider().padding(.vertical, 2)
            groupHeader("三庭比例微调")
            bipolarSlider("下巴长短", value: $model.recordingCameraBeauty.chinLengthAdjust, leftHint: "缩下巴", rightHint: "拉长")
            bipolarSlider("发际额头", value: $model.recordingCameraBeauty.foreheadAdjust, leftHint: "下移", rightHint: "上移")
        }
    }

    // MARK: - Tab 3: Five Senses Sculpting (Jianying Pro)

    private var featuresTab: some View {
        VStack(alignment: .leading, spacing: 11) {
            groupHeader("鼻部精雕（往右拉精致变小 · 垂直鼻轴不变形）")
            percentSlider("精致瘦鼻", value: $model.recordingCameraBeauty.noseWidth)
            percentSlider("高挺窄鼻梁", value: $model.recordingCameraBeauty.noseBridge)
            bipolarSlider("鼻尖长短", value: $model.recordingCameraBeauty.noseLengthAdjust, leftHint: "翘短", rightHint: "拉长")

            Divider().padding(.vertical, 2)
            groupHeader("眼部精雕")
            percentSlider("灵动大眼", value: $model.recordingCameraBeauty.eyeEnlarge)
            percentSlider("开内眼角", value: $model.recordingCameraBeauty.innerEyeCorner)
            bipolarSlider("眼距宽窄", value: $model.recordingCameraBeauty.eyeDistanceAdjust, leftHint: "聚拢", rightHint: "开阔")
            bipolarSlider("眼尾角度", value: $model.recordingCameraBeauty.eyeAngleAdjust, leftHint: "无辜", rightHint: "上扬")

            Divider().padding(.vertical, 2)
            groupHeader("唇部与中庭精雕")
            percentSlider("樱桃小嘴", value: $model.recordingCameraBeauty.mouthShrink)
            percentSlider("丰唇饱满", value: $model.recordingCameraBeauty.lipFullness)
            percentSlider("微笑嘴角", value: $model.recordingCameraBeauty.mouthSmile)
            percentSlider("缩短人中", value: $model.recordingCameraBeauty.philtrumShorten)
        }
    }

    // MARK: - Tab 3: Filter & Picture Quality

    private var filterTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            groupHeader("质感色彩滤镜（15 款内置）")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(CameraBeautyFilter.allCases) { item in
                    let selected = model.recordingCameraBeauty.filter == item
                    Button {
                        model.recordingCameraBeauty.filter = item
                        if item != .none && model.recordingCameraBeauty.filterIntensity < 0.05 {
                            model.recordingCameraBeauty.filterIntensity = 0.40
                        }
                    } label: {
                        Text(item.label)
                            .font(.appUI(size: 11, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                selected ? Color.accentColor : Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            if model.recordingCameraBeauty.filter != .none {
                percentSlider("滤镜强度", value: $model.recordingCameraBeauty.filterIntensity)
            }

            Divider().padding(.vertical, 2)
            groupHeader("画面光影与色温")
            percentSlider("画面提亮", value: $model.recordingCameraBeauty.brightness)
            percentSlider("暖色氛围", value: $model.recordingCameraBeauty.warmth)
            percentSlider("立体对比", value: $model.recordingCameraBeauty.contrast)
            bipolarSlider("冷暖色调", value: $model.recordingCameraBeauty.tintAdjust, leftHint: "偏绿", rightHint: "偏粉")
            bipolarSlider("色彩饱和", value: $model.recordingCameraBeauty.saturationAdjust, leftHint: "清淡", rightHint: "浓郁")
        }
    }

    // MARK: - Tab 4: Style Makeup

    private var makeupTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            groupHeader("整妆风格（口红 · 腮红 · 眼影 · 修容 · 睫毛）")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(CameraBeautyStyleMakeup.allCases) { item in
                    let selected = model.recordingCameraBeauty.styleMakeup == item
                        && (model.recordingCameraBeauty.customLookJSONPath ?? "").isEmpty
                    Button {
                        model.recordingCameraBeauty.customLookJSONPath = nil
                        model.recordingCameraBeauty.styleMakeup = item
                        if item != .none {
                            if model.recordingCameraBeauty.styleColorIntensity < 0.05 {
                                model.recordingCameraBeauty.styleColorIntensity = 0.35
                            }
                            if model.recordingCameraBeauty.styleMakeupIntensity < 0.05 {
                                model.recordingCameraBeauty.styleMakeupIntensity = 0.45
                            }
                        }
                    } label: {
                        Text(item.label)
                            .font(.appUI(size: 11, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                selected ? Color.accentColor : Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            percentSlider("妆容调色", value: $model.recordingCameraBeauty.styleColorIntensity)
            percentSlider("五官妆浓", value: $model.recordingCameraBeauty.styleMakeupIntensity)

            Divider().padding(.vertical, 2)
            groupHeader("自定义 Lumina 妆容素材 (.json)")
            HStack(spacing: 8) {
                if let customPath = model.recordingCameraBeauty.customLookJSONPath, !customPath.isEmpty {
                    Text(URL(fileURLWithPath: customPath).lastPathComponent)
                        .font(.appUI(size: 11))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("清除") {
                        model.recordingCameraBeauty.customLookJSONPath = nil
                    }
                    .controlSize(.small)
                } else {
                    Text("支持加载 lumina-look 格式自定义妆容 JSON")
                        .font(.appUI(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Button("加载素材…") {
                    chooseLookJSONFile()
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: - Tab 5: Virtual Background & Fun Effects

    private var funAndBackgroundTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            groupHeader("人像分割虚拟背景")
            Picker("背景模式", selection: $model.recordingCameraBeauty.backgroundMode) {
                ForEach(CameraBeautyBackgroundMode.allCases) { bg in
                    Text(bg.label).tag(bg)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if model.recordingCameraBeauty.backgroundMode == .image {
                HStack(spacing: 8) {
                    if let bgPath = model.recordingCameraBeauty.backgroundImagePath, !bgPath.isEmpty {
                        Text(URL(fileURLWithPath: bgPath).lastPathComponent)
                            .font(.appUI(size: 11))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("请选择 PNG / JPG 背景图片")
                            .font(.appUI(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("选择图片…") {
                        chooseBackgroundImage()
                    }
                    .controlSize(.small)
                }
            }

            Divider().padding(.vertical, 2)
            groupHeader("表情驱动卡通头像（眨眼 · 张嘴 · 微笑实时联动）")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(CameraBeautyAvatar.allCases) { item in
                    let selected = model.recordingCameraBeauty.avatar == item
                    Button {
                        model.recordingCameraBeauty.avatar = item
                    } label: {
                        Text(item.label)
                            .font(.appUI(size: 11, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(
                                selected ? Color.accentColor : Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().padding(.vertical, 2)
            HStack {
                groupHeader("五槽位趣味配饰（可自由混搭）")
                Spacer()
                if model.recordingCameraBeauty.hasAccessories || model.recordingCameraBeauty.avatar != .none {
                    Button("清空趣味特效") {
                        model.recordingCameraBeauty.avatar = .none
                        model.recordingCameraBeauty.accessoryHead = .none
                        model.recordingCameraBeauty.accessoryEyes = .none
                        model.recordingCameraBeauty.accessoryEars = .none
                        model.recordingCameraBeauty.accessoryNeck = .none
                        model.recordingCameraBeauty.accessoryMouth = .none
                    }
                    .font(.appUI(size: 10))
                    .buttonStyle(.borderless)
                }
            }
            accessoryPickerRow("头顶头饰", selection: $model.recordingCameraBeauty.accessoryHead)
            accessoryPickerRow("眼部眼镜", selection: $model.recordingCameraBeauty.accessoryEyes)
            accessoryPickerRow("双耳耳饰", selection: $model.recordingCameraBeauty.accessoryEars)
            accessoryPickerRow("颈部配饰", selection: $model.recordingCameraBeauty.accessoryNeck)
            accessoryPickerRow("嘴部道具", selection: $model.recordingCameraBeauty.accessoryMouth)

            Divider().padding(.vertical, 2)
            DisclosureGroup("底层引擎与实时跟踪诊断", isExpanded: $showEngineDiagnostics) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("美颜处理引擎", selection: $model.recordingCameraBeauty.engineMode) {
                        ForEach(CameraBeautyEngineMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .font(.appUI(size: 11))

                    VStack(alignment: .leading, spacing: 4) {
                        diagRow("当前引擎", model.cameraBeautyDiagnostics.provider)
                        diagRow("关键点数量", "\(model.cameraBeautyDiagnostics.meshPointCount)")
                        diagRow(
                            "推理 / 渲染耗时",
                            String(
                                format: "%.1f ms / %.1f ms (%.0f fps)",
                                model.cameraBeautyDiagnostics.analysisMilliseconds,
                                model.cameraBeautyDiagnostics.renderMilliseconds,
                                model.cameraBeautyDiagnostics.analysisFramesPerSecond
                            )
                        )
                        diagRow("结果年龄", String(format: "%.0f ms", model.cameraBeautyDiagnostics.resultAgeMilliseconds))
                        diagRow(
                            "帧统计",
                            "应用 \(model.cameraBeautyDiagnostics.appliedFrames) · 保持 \(model.cameraBeautyDiagnostics.heldFrames) · 旁路 \(model.cameraBeautyDiagnostics.bypassedFrames)"
                        )
                    }
                    .font(.appUI(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(.top, 6)
            }
            .font(.appUI(size: 11, weight: .medium))
        }
    }

    // MARK: - Reusable Controls

    private func groupHeader(_ text: String) -> some View {
        Text(text)
            .font(.appUI(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
    }

    private func percentSlider(_ title: String, value: Binding<Double>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.appUI(size: 12))
                .frame(width: 78, alignment: .leading)
            Slider(value: value, in: 0...1)
            Text("\(Int((value.wrappedValue * 100).rounded()))%")
                .font(.system(size: 11, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .trailing)
        }
    }

    private func bipolarSlider(
        _ title: String,
        value: Binding<Double>,
        leftHint: String? = nil,
        rightHint: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.appUI(size: 12))
                    .frame(width: 78, alignment: .leading)
                Slider(value: value, in: -1...1)
                let pct = Int((value.wrappedValue * 100).rounded())
                Button {
                    value.wrappedValue = 0
                } label: {
                    Text(pct > 0 ? "+\(pct)" : "\(pct)")
                        .font(.system(size: 11, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(pct == 0 ? Color.secondary : Color.accentColor)
                        .frame(width: 38, alignment: .trailing)
                }
                .buttonStyle(.plain)
                .help("点击归零")
            }
            if let leftHint, let rightHint {
                HStack {
                    Spacer().frame(width: 88)
                    Text("← \(leftHint)")
                    Spacer()
                    Text("\(rightHint) →")
                    Spacer().frame(width: 48)
                }
                .font(.appUI(size: 9))
                .foregroundStyle(.tertiary)
            }
        }
    }

    private func accessoryPickerRow<T: CaseIterable & Identifiable & Hashable>(
        _ title: String,
        selection: Binding<T>
    ) -> some View where T.AllCases: RandomAccessCollection {
        HStack {
            Text(title)
                .font(.appUI(size: 12))
                .frame(width: 72, alignment: .leading)
            Picker("", selection: selection) {
                ForEach(T.allCases) { item in
                    Text(accessoryLabel(item)).tag(item)
                }
            }
            .labelsHidden()
        }
    }

    private func accessoryLabel<T>(_ item: T) -> String {
        if let v = item as? CameraBeautyHeadAccessory { return v.label }
        if let v = item as? CameraBeautyEyeAccessory { return v.label }
        if let v = item as? CameraBeautyEarAccessory { return v.label }
        if let v = item as? CameraBeautyNeckAccessory { return v.label }
        if let v = item as? CameraBeautyMouthAccessory { return v.label }
        return String(describing: item)
    }

    private func diagRow(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key)
            Spacer()
            Text(value)
        }
    }

    private func chooseLookJSONFile() {
        let panel = NSOpenPanel()
        panel.title = "选择 Lumina 妆容素材 (.json)"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if let looksURL = LuminaResourceLocator.resolve()?.looksDirectoryURL {
            panel.directoryURL = looksURL
        }
        if panel.runModal() == .OK, let url = panel.url {
            model.recordingCameraBeauty.customLookJSONPath = url.path
            if model.recordingCameraBeauty.styleColorIntensity < 0.05 {
                model.recordingCameraBeauty.styleColorIntensity = 0.5
            }
            if model.recordingCameraBeauty.styleMakeupIntensity < 0.05 {
                model.recordingCameraBeauty.styleMakeupIntensity = 0.6
            }
        }
    }

    private func chooseBackgroundImage() {
        let panel = NSOpenPanel()
        panel.title = "选择虚拟背景图片"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            model.recordingCameraBeauty.backgroundImagePath = url.path
            model.recordingCameraBeauty.backgroundMode = .image
        }
    }
}
