import AppKit
import AVFoundation
import Combine
import RecorderCore
import SwiftUI

enum RecorderInputKind { case microphone, camera, systemAudio }

struct RecorderInputPopover: View {
    @ObservedObject var model: AppModel
    let kind: RecorderInputKind
    let mode: CaptureSource
    private var title: String {
        switch kind { case .microphone: "麦克风"; case .camera: "摄像头"; case .systemAudio: model.configuration.source == .device ? "设备声音" : "系统声音" }
    }
    private var isOn: Bool {
        switch kind { case .microphone: model.configuration.recordsMicrophone; case .camera: model.configuration.recordsCamera; case .systemAudio: model.configuration.recordsSystemAudio }
    }
    private var enabled: Binding<Bool> {
        Binding(get: { isOn }, set: { value in
            switch kind {
            case .microphone: model.setDefaultMicrophoneRecordingEnabled(value)
            case .camera: model.selectCamera(value ? model.availableCameras.first : nil)
            case .systemAudio: model.setDefaultSystemAudioRecordingEnabled(value)
            }
        })
    }
    @State private var expandedResolution = false
    @State private var expandedBeautyDetails = false
    @State private var expandedGeometryDetails = false
    @State private var expandedBeautyDiagnostics = false
    @GestureState private var isPressingCompareOriginal = false

    var body: some View {
        RecorderPopoverSurface {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(appLocalized(title), isOn: enabled)
                    .toggleStyle(RecorderInputToggleStyle(title: appLocalized(title)))
                    .font(.appUI(size: 15, weight: .semibold))
                    .padding(.horizontal, 10).frame(height: 40)
                switch kind {
                case .microphone: microphone
                case .camera: camera
                case .systemAudio: systemAudio
                }
                if kind != .camera, mode != .device,
                   !model.configuration.recordsMicrophone || !model.configuration.recordsSystemAudio {
                    Divider()
                    RecorderChoiceRow(title: "开启系统声音 + 麦克风") {
                        model.enableSystemAndMicrophoneRecording()
                    }
                    .accessibilityIdentifier("recorder.audio.enable-both")
                }
            }
            .animation(RecorderMotion.settle, value: isOn)
        }
        // The list is always current when it opens; nobody should have to ask.
        .onAppear { if kind != .systemAudio { model.refreshCaptureDevicesInBackground() } }
    }

    private var microphone: some View {
        VStack(alignment: .leading, spacing: 4) {
            deviceList(model.availableMicrophones, selectedID: model.configuration.microphoneDeviceID, action: model.selectMicrophone)
            if model.configuration.recordsMicrophone {
                RecorderLevelWave(meter: model.microphoneInputLevel)
                    .frame(height: 40)
                    .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .accessibilityLabel(appLocalized("输入电平"))
            }
        }
    }

    private var camera: some View {
        VStack(alignment: .leading, spacing: 4) {
            deviceList(model.availableCameras, selectedID: model.configuration.cameraDeviceID, action: model.selectCamera)
            if model.configuration.recordsCamera {
                RecorderCameraPreview(sink: model.configurationCameraFrameSink, mirrored: model.recordingCameraMirrored)
                    .frame(height: 152).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        if model.cameraRuntimeFormat == nil {
                            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(RecorderStyle.silver, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        HStack(spacing: 6) {
                            if model.recordingCameraBeauty.isEnabled {
                                EditorSymbol("eye", size: 11)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(model.isComparingOriginalBeauty ? RecorderStyle.onPrimary : RecorderStyle.mediaInk)
                                    .frame(width: 28, height: 28)
                                    .background(
                                        model.isComparingOriginalBeauty ? RecorderStyle.primaryFill.opacity(0.95) : RecorderStyle.mediaOverlay,
                                        in: Circle()
                                    )
                                    .contentShape(Circle())
                                    .help(appLocalized("按住对比原片"))
                                    .accessibilityLabel(appLocalized("按住对比原片"))
                                    .gesture(
                                        DragGesture(minimumDistance: 0)
                                            .updating($isPressingCompareOriginal) { _, state, _ in
                                                state = true
                                            }
                                    )
                                    .animation(RecorderMotion.quick, value: model.isComparingOriginalBeauty)
                            }
                            previewButton("sparkles", title: "打开美颜滤镜工作台", active: model.recordingCameraBeauty.isEnabled) {
                                RecorderPopoverPresenter.shared.dismissAndPerform {
                                    model.openBeautyStudio()
                                }
                            }
                            previewButton("arrow.left.and.right", title: "镜像画面", active: model.recordingCameraMirrored) {
                                model.recordingCameraMirrored.toggle()
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: isPressingCompareOriginal) { _, pressing in
                        model.setComparingOriginalBeauty(pressing)
                    }
                    .onDisappear {
                        model.setComparingOriginalBeauty(false)
                    }
                    .padding(.horizontal, 10).padding(.top, 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                cameraBeautyControls
                Button {
                    withAnimation(RecorderMotion.settle) { expandedResolution.toggle() }
                } label: {
                    HStack {
                        Text(model.cameraRuntimeFormat?.label ?? appLocalized("采集分辨率"))
                            .font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit()
                            .foregroundStyle(RecorderStyle.muted)
                        Spacer()
                        EditorSymbol("chevron.down", size: 9).font(.system(size: 9, weight: .bold))
                            .foregroundStyle(RecorderStyle.faint)
                            .rotationEffect(.degrees(expandedResolution ? 180 : 0))
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(RecorderPlainPressButtonStyle())
                .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel(appLocalized("采集分辨率"))
                if expandedResolution {
                    VStack(spacing: 2) {
                        RecorderChoiceRow(title: "自动", selected: model.configuration.cameraCaptureResolution == nil, isAlternative: true) { model.selectCameraCaptureResolution(nil) }
                        ForEach(model.availableCameraResolutions) { size in
                            RecorderChoiceRow(title: size.label, selected: model.configuration.cameraCaptureResolution == size, isAlternative: true) { model.selectCameraCaptureResolution(size) }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private var cameraBeautyControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(appLocalized("美颜滤镜"))
                    .font(.appUI(size: 12, weight: .semibold))
                    .foregroundStyle(RecorderStyle.muted)
                Spacer()
                if model.recordingCameraBeauty.captureMode == .beauty && model.isActiveBeautyModeCustomized {
                    Button {
                        model.resetActiveBeautyModeSlotToDefault()
                    } label: {
                        Text("重置")
                            .font(.appUI(size: 10, weight: .medium))
                            .foregroundStyle(RecorderStyle.muted)
                    }
                    .buttonStyle(RecorderPlainPressButtonStyle())
                }
                Toggle("", isOn: Binding(
                    get: { model.recordingCameraBeauty.captureMode == .beauty },
                    set: { model.setRecordingCameraBeautyEnabled($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityLabel(appLocalized("录制时使用美颜"))
            }
            if model.recordingCameraBeauty.captureMode == .beauty {
                HStack(spacing: 6) {
                    beautyPresetButton(.natural)
                    beautyPresetButton(.cameraReady)
                }
                HStack(spacing: 4) {
                    Text(String(
                        format: appLocalized("当前：%@%@ · 每次录像自动沿用"),
                        model.recordingCameraBeautyPreset.label,
                        model.isActiveBeautyModeCustomized ? "（已存你的专属微调）" : ""
                    ))
                    .font(.appUI(size: 10))
                    .foregroundStyle(RecorderStyle.faint)
                    .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Circle()
                        .fill(cameraBeautyDiagnosticsColor)
                        .frame(width: 6, height: 6)
                    Text(model.cameraBeautyDiagnostics.detail)
                        .font(.appUI(size: 10, weight: .medium))
                        .foregroundStyle(RecorderStyle.faint)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(appLocalized("美颜分析状态"))
                .accessibilityValue(appLocalized(model.cameraBeautyDiagnostics.detail))

                beautySlider("磨皮", value: $model.recordingCameraBeauty.smoothing)
                beautySlider("美白", value: $model.recordingCameraBeauty.whitening)
                beautySlider("祛鼻泪沟", value: $model.recordingCameraBeauty.removeTearTrough)
                beautySlider("瘦脸", value: $model.recordingCameraBeauty.faceSlimming)
                beautySlider("精致瘦鼻", value: $model.recordingCameraBeauty.noseWidth)

                Button {
                    RecorderPopoverPresenter.shared.dismissAndPerform {
                        model.openBeautyStudio()
                    }
                } label: {
                    HStack(spacing: 6) {
                        EditorSymbol("sparkles", size: 11)
                        Text("打开剪映级美颜工作台（去泪沟 · 五官精雕 · 滤镜 · 整妆）")
                            .font(.appUI(size: 11, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        EditorSymbol("arrow.up.right", size: 9)
                    }
                    .foregroundStyle(RecorderStyle.mediaInk)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(RecorderStyle.well, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(RecorderPlainPressButtonStyle())
                .accessibilityLabel(appLocalized("打开完整美颜工作台"))

                Button {
                    withAnimation(RecorderMotion.settle) { expandedBeautyDiagnostics.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Text("实时跟踪诊断")
                            .font(.appUI(size: 10, weight: .medium))
                        Spacer()
                        EditorSymbol("chevron.down", size: 8)
                            .rotationEffect(.degrees(expandedBeautyDiagnostics ? 180 : 0))
                    }
                    .foregroundStyle(RecorderStyle.muted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RecorderPlainPressButtonStyle())
                if expandedBeautyDiagnostics {
                    cameraBeautyDiagnosticsPanel
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } else {
                HStack {
                    Text(appLocalized("当前为原始画面，点选模式或打开工作台可提前调好专属滤镜"))
                        .font(.appUI(size: 11))
                        .foregroundStyle(RecorderStyle.faint)
                    Spacer()
                }
                Button {
                    RecorderPopoverPresenter.shared.dismissAndPerform {
                        model.openBeautyStudio()
                    }
                } label: {
                    HStack(spacing: 6) {
                        EditorSymbol("sparkles", size: 11)
                        Text("提前预设美颜滤镜…")
                            .font(.appUI(size: 11, weight: .semibold))
                        Spacer()
                    }
                    .foregroundStyle(RecorderStyle.mediaInk)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(RecorderStyle.well, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(RecorderPlainPressButtonStyle())
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
        .disabled(model.phase != .setup)
    }

    private var cameraBeautyDiagnosticsColor: Color {
        switch model.cameraBeautyDiagnostics.state {
        case .ready: RecorderStyle.mint
        case .analysing: .orange
        case .degraded: .yellow
        case .noFace, .idle: RecorderStyle.faint
        }
    }

    private var cameraBeautyDiagnosticsPanel: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("分析后端")
                Spacer()
                Text(model.cameraBeautyDiagnostics.provider)
            }
            HStack {
                Text("网格点")
                Spacer()
                Text("\(model.cameraBeautyDiagnostics.meshPointCount)")
            }
            HStack {
                Text("分析 / 渲染")
                Spacer()
                Text(String(
                    format: "%.0f ms · %.0f ms (%.1f fps)",
                    model.cameraBeautyDiagnostics.analysisMilliseconds,
                    model.cameraBeautyDiagnostics.renderMilliseconds,
                    model.cameraBeautyDiagnostics.analysisFramesPerSecond
                ))
            }
            HStack {
                Text("结果年龄")
                Spacer()
                Text(String(format: "%.0f ms", model.cameraBeautyDiagnostics.resultAgeMilliseconds))
            }
            HStack {
                Text("实际应用")
                Spacer()
                Text("\(model.cameraBeautyDiagnostics.appliedFrames) · 保持 \(model.cameraBeautyDiagnostics.heldFrames) · 旁路 \(model.cameraBeautyDiagnostics.bypassedFrames)")
            }
            if model.cameraBeautyDiagnostics.lastBypassReason != .none {
                HStack {
                    Text("最近旁路")
                    Spacer()
                    Text(model.cameraBeautyDiagnostics.lastBypassReason.label)
                }
            }
            HStack {
                Text("队列")
                Spacer()
                Text("\(model.cameraBeautyDiagnostics.queueDepth) · 丢弃旧帧 \(model.cameraBeautyDiagnostics.replacedFrames)")
            }
        }
        .font(.appUI(size: 10))
        .foregroundStyle(RecorderStyle.faint)
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(RecorderStyle.well, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func beautyPresetButton(_ preset: CameraBeautyPreset) -> some View {
        let selected = model.recordingCameraBeautyPreset == preset
        return Button {
            model.applyRecordingCameraBeautyPreset(preset)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(preset.label).font(.appUI(size: 11, weight: .semibold))
                Text(preset.detail).font(.appUI(size: 9)).lineLimit(1)
            }
            .foregroundStyle(selected ? RecorderStyle.onPrimary : RecorderStyle.mediaInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(
                selected ? RecorderStyle.primaryFill : RecorderStyle.well,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
        }
        .buttonStyle(RecorderPlainPressButtonStyle())
        .accessibilityLabel(appLocalized(preset.label))
        .accessibilityValue(selected ? appLocalized("已选择") : "")
    }

    private func previewButton(_ symbol: String, title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            EditorSymbol(symbol, size: 11).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active ? RecorderStyle.onPrimary : RecorderStyle.mediaInk)
                .frame(width: 28, height: 28)
                .background(active ? RecorderStyle.primaryFill.opacity(0.95) : RecorderStyle.mediaOverlay, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(RecorderPlainPressButtonStyle())
        .appButtonKeyboardFocus(in: Circle(), color: RecorderStyle.chrome.opacity(0.7))
        .help(appLocalized(title)).accessibilityLabel(appLocalized(title))
        .animation(RecorderMotion.quick, value: active)
    }

    private func beautySlider(_ title: String, value: Binding<Double>) -> some View {
        HStack(spacing: 10) {
            Text(appLocalized(title)).font(.appUI(size: 12)).lineLimit(1)
                .frame(width: 64, alignment: .leading)
            Slider(value: value, in: 0...1)
                .tint(RecorderStyle.chrome)
                .accessibilityLabel(appLocalized(title))
                .accessibilityValue("\(Int((value.wrappedValue * 100).rounded()))%")
            Text("\(Int((value.wrappedValue * 100).rounded()))%")
                .font(.system(size: 11, design: .rounded)).monospacedDigit()
                .foregroundStyle(RecorderStyle.muted).frame(width: 34, alignment: .trailing)
        }
    }

    private var systemAudio: some View {
        VStack(alignment: .leading, spacing: 2) {
            if model.configuration.source == .device {
                Text("录制所选设备的声音").foregroundStyle(RecorderStyle.muted).padding(.horizontal, 10).padding(.vertical, 6)
            } else {
                RecorderChoiceRow(title: "全部系统声音", selected: model.configuration.systemAudioScope == .all, isAlternative: true) {
                    model.setDefaultSystemAudioRecordingEnabled(true, scope: .all)
                }
                RecorderChoiceRow(title: "所选窗口 App", selected: model.configuration.systemAudioScope == .selectedApplication,
                                  enabled: model.configuration.selectedApplicationBundleIdentifier != nil,
                                  subtitle: model.configuration.selectedApplicationName, isAlternative: true) {
                    model.setDefaultSystemAudioRecordingEnabled(true, scope: .selectedApplication)
                }
            }
        }.disabled(!model.configuration.recordsSystemAudio).opacity(model.configuration.recordsSystemAudio ? 1 : 0.4)
    }

    private func deviceList(_ devices: [CaptureDeviceInfo], selectedID: String?, action: @escaping (CaptureDeviceInfo?) -> Void) -> some View {
        VStack(spacing: 2) {
            if devices.isEmpty {
                Text("未发现设备").foregroundStyle(RecorderStyle.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 8)
            }
            ForEach(devices) { device in
                RecorderChoiceRow(title: device.name, selected: selectedID == device.id, isAlternative: true) { action(device) }
            }
        }
    }
}

/// The last couple of seconds of the microphone, scrolling. Quiet rooms draw
/// a resting line; speech draws itself.
struct RecorderLevelWave: View {
    @ObservedObject var meter: LiveMicrophoneLevelState
    @State private var samples = [Double](repeating: 0, count: 44)
    private let clock = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 2.5
            let width = max(1, (proxy.size.width - spacing * CGFloat(samples.count - 1)) / CGFloat(samples.count))
            HStack(alignment: .center, spacing: spacing) {
                ForEach(samples.indices, id: \.self) { index in
                    let value = samples[index]
                    Capsule()
                        .fill(value > 0.03 ? RecorderStyle.mint : RecorderStyle.faint)
                        .opacity(0.35 + 0.65 * Double(index) / Double(samples.count - 1))
                        .frame(width: width, height: max(2.5, proxy.size.height * min(1, value * 1.5)))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .onReceive(clock) { _ in
            var next = samples
            next.removeFirst()
            next.append(min(max(meter.value, 0), 1))
            if RecorderMotion.reduces { samples = next }
            else { withAnimation(.linear(duration: 0.05)) { samples = next } }
        }
    }
}

/// Everything that is not needed for every take: where it goes, how it is
/// encoded, old projects, the memo, and the way out. Controls explain
/// themselves; there are no captions.
struct RecorderSavePopover: View {
    private static var expand: Animation? {
        RecorderMotion.reduces ? nil : .timingCurve(0.2, 0, 0, 1, duration: 0.24)
    }
    @ObservedObject var model: AppModel
    @ObservedObject private var memo = RecorderMemoController.shared
    @ObservedObject private var teleprompter = NotchTeleprompterController.shared
    @State private var expandedQuality = false
    @State private var expandedRecovery = false
    @Namespace private var codecSelection
    var body: some View {
        RecorderPopoverSurface(width: 300) {
            VStack(alignment: .leading, spacing: 4) {
                RecorderSaveActionRow(title: model.recordingDestinationName, symbol: "folder.fill") { [model] in
                    model.chooseProjectsFolder()
                }
                TextField("自动命名", text: $model.recordingTitleDraft)
                    .textFieldStyle(.plain).padding(.horizontal, 12).frame(height: 34)
                    .background(RecorderStyle.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .accessibilityLabel(appLocalized("文件名"))
                if model.configuration.source != .device {
                    HStack(spacing: 0) {
                        ForEach(CaptureCodec.allCases) { codec in
                            let selected = model.configuration.captureCodec == codec
                            Button { model.captureSetup.setCaptureCodec(codec) } label: {
                                Text(codec == .proRes422 ? "ProRes" : codec.rawValue)
                                    .font(.appUI(size: 12, weight: .medium))
                                    .foregroundStyle(selected ? RecorderStyle.ink : RecorderStyle.muted)
                                    .frame(maxWidth: .infinity).frame(height: 30)
                                    .background {
                                        if selected {
                                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(RecorderStyle.base)
                                                .shadow(color: .black.opacity(0.1), radius: 1, y: 0.5)
                                                .matchedGeometryEffect(id: "codec", in: codecSelection)
                                        }
                                    }
                                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(RecorderPlainPressButtonStyle())
                            .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .accessibilityValue(selected ? appLocalized("已选择") : "")
                        }
                    }
                    .padding(2)
                    .background(RecorderStyle.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .animation(RecorderMotion.quick, value: model.configuration.captureCodec)

                    Button {
                        withAnimation(Self.expand) { expandedQuality.toggle() }
                    } label: {
                        HStack(spacing: 10) {
                            EditorSymbol("sparkles.tv", size: 13).font(.system(size: 13, weight: .medium)).frame(width: 18)
                                .foregroundStyle(RecorderStyle.muted)
                            Text(appLocalized(model.configuration.captureResolutionLimit.rawValue))
                            Spacer()
                            EditorSymbol("chevron.down", size: 9).font(.system(size: 9, weight: .bold))
                                .foregroundStyle(RecorderStyle.faint)
                                .rotationEffect(.degrees(expandedQuality ? 180 : 0))
                        }
                        .font(.appUI(size: 13)).padding(.horizontal, 8).frame(height: 36)
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(RecorderPlainPressButtonStyle())
                    .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityLabel(appLocalized("画质"))
                    if expandedQuality {
                        VStack(spacing: 2) {
                            ForEach(CaptureResolutionLimit.allCases) { limit in
                                RecorderChoiceRow(title: limit.rawValue, selected: model.configuration.captureResolutionLimit == limit, isAlternative: true) {
                                    model.captureSetup.setResolutionLimit(limit)
                                    withAnimation(Self.expand) { expandedQuality = false }
                                }
                            }
                        }
                        .padding(.leading, 20)
                        // Rows fade in place while the rows below make room;
                        // nothing slides over the label above (EDT-065).
                        .transition(.asymmetric(
                            insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.08)),
                            removal: .opacity.animation(.easeOut(duration: 0.08))))
                    }
                    RecorderSaveToggleRow(title: "隐藏桌面文件", symbol: "menubar.dock.rectangle", isOn: Binding(get: { model.configuration.hidesDesktopFiles }, set: { model.setHidesDesktopFiles($0) }))
                    RecorderSaveToggleRow(title: "隐藏 Dock", symbol: "dock.rectangle", isOn: Binding(get: { model.configuration.hidesDock }, set: { model.setHidesDock($0) }))
                }
                rule
                projectAction("项目管理", symbol: "folder") {
                    ProjectManagerWindow.shared.show(model)
                }
                if !model.recentProjects.isEmpty {
                    projectAction("继续上次项目", symbol: "clock.arrow.circlepath") { model.openMostRecentProject() }
                }
                if !model.recoverableProjects.isEmpty {
                    RecorderSaveActionRow(title: "恢复中断录制", symbol: "arrow.counterclockwise") {
                        withAnimation(RecorderMotion.settle) { expandedRecovery.toggle() }
                    }
                    if expandedRecovery {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(model.recoverableProjects, id: \.self) { package in
                                    HStack(spacing: 6) {
                                        Button {
                                            RecorderPopoverPresenter.shared.dismissAndPerform { model.requestOpenProject(at: package) }
                                        } label: {
                                            Text(package.deletingPathExtension().lastPathComponent)
                                                .lineLimit(1).truncationMode(.middle)
                                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                        }
                                        .help(appLocalized("恢复并打开"))
                                        .accessibilityIdentifier("recovery.open." + package.lastPathComponent)
                                        Button {
                                            NSWorkspace.shared.activateFileViewerSelecting([package])
                                        } label: { Image(systemName: "magnifyingglass") }
                                        .help(appLocalized("在 Finder 中显示")).accessibilityLabel(appLocalized("在 Finder 中显示"))
                                    }.buttonStyle(.plain).font(.appUI(size: 12)).padding(.horizontal, 10).frame(height: 26)
                                }
                            }
                        }.frame(height: CGFloat(min(model.recoverableProjects.count, 4)) * 30)
                    }
                }
                if !model.captureReadiness.hasScreenRecordingPermission {
                    projectAction("打开录屏权限设置", symbol: "lock.shield") { model.openScreenRecordingSettings() }
                }
                RecorderSaveActionRow(title: teleprompter.isVisible ? "收起刘海隐形提词器" : "打开刘海隐形提词器", symbol: "text.viewfinder", showsChevron: false) {
                    RecorderPopoverPresenter.shared.dismissAndPerform { NotchTeleprompterController.shared.toggle() }
                }
                RecorderSaveActionRow(title: memo.isVisible ? "收起备忘录" : "打开备忘录", symbol: "text.alignleft", showsChevron: false) {
                    RecorderPopoverPresenter.shared.dismissAndPerform { WindowCoordinator.toggleRecorderMemo() }
                }
                rule
                RecorderSaveActionRow(title: "退出SREC", symbol: "power", showsChevron: false) {
                    RecorderPopoverPresenter.shared.dismissAndPerform { NSApplication.shared.terminate(nil) }
                }
                if let warning = model.captureReadiness.frameRateWarningText {
                    Text(warning).font(.appUI(size: 11)).foregroundStyle(RecorderStyle.muted)
                        .padding(.horizontal, 8).padding(.top, 4)
                }
            }
        }
    }

    private var rule: some View {
        Rectangle().fill(RecorderStyle.line).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 6)
    }

    private func projectAction(_ title: String, symbol: String, enabled: Bool = true, action: @escaping @MainActor () -> Void) -> some View {
        RecorderSaveActionRow(title: title, symbol: symbol, enabled: enabled, showsChevron: false) {
            RecorderPopoverPresenter.shared.dismissAndPerform(action)
        }
    }
}

struct RecorderCameraPreview: NSViewRepresentable {
    let sink: ImmediateCameraPreviewFrameSink
    let mirrored: Bool
    func makeNSView(context: Context) -> RecorderCameraPreviewView { RecorderCameraPreviewView(sink: sink) }
    func updateNSView(_ view: RecorderCameraPreviewView, context: Context) { view.mirrored = mirrored; view.needsLayout = true }
    static func dismantleNSView(_ view: RecorderCameraPreviewView, coordinator: ()) { view.releasePreview() }
}
final class RecorderCameraPreviewView: NSView {
    private let sink: ImmediateCameraPreviewFrameSink
    private let displayLayer = AVSampleBufferDisplayLayer()
    var mirrored = true
    init(sink: ImmediateCameraPreviewFrameSink) {
        self.sink = sink
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.06).cgColor
        displayLayer.videoGravity = .resizeAspectFill
        layer?.addSublayer(displayLayer)
        sink.attach(displayLayer.sampleBufferRenderer)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.06).cgColor
        }
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        displayLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        displayLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        displayLayer.setAffineTransform(CGAffineTransform(scaleX: mirrored ? -1 : 1, y: 1))
        CATransaction.commit()
    }
    func releasePreview() { sink.attach(nil); displayLayer.flushAndRemoveImage() }
}
