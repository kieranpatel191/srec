import AppKit
import RecorderCore
import SwiftUI

/// Setup and the explicit sound check share the same source and input controls.
struct RecorderSetupSurface: View {
    @ObservedObject var model: AppModel
    @AppStorage("recorder.capture-mode") private var storedMode = CaptureSource.display.rawValue

    private var mode: CaptureSource {
        model.selectedCaptureSource ?? CaptureSource(rawValue: storedMode) ?? .display
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let window = model.captureSetup.windowForSoundCheck {
                HStack {
                    Text(String(format: appLocalized("确认声音 · %@"), window.name))
                        .font(.appUI(size: 13, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Button(appLocalized("取消")) {
                        model.captureSetup.cancelWindowSoundCheck(windowID: window.id)
                    }
                    .buttonStyle(.plain).font(.appUI(size: 12))
                    .keyboardShortcut(.cancelAction)
                }
                .frame(maxWidth: 360, alignment: .leading)
                .padding(.horizontal, 16).padding(.top, 10)
                WindowSoundCheck(model: model, windowID: window.id)
                    .padding(.horizontal, 16).padding(.top, 4)
            }
            HStack(spacing: 0) {
                sourcePicker
                    .firstUseTourTarget("recorder.source", in: .recorder, highlight: .rounded(RecorderStyle.controlRadius))

                RecorderSetupZoneDivider()

                HStack(spacing: 0) {
                    RecorderPopoverButton(id: "microphone", title: "麦克风", width: 36, height: 36,
                        accessibilityValue: model.configuration.microphoneDeviceName ?? appLocalized("已关闭")) {
                        RecorderMicrophoneGlyph(meter: model.microphoneInputLevel, enabled: model.configuration.recordsMicrophone)
                    } panel: { RecorderInputPopover(model: model, kind: .microphone, mode: mode) }
                    RecorderPopoverButton(id: "camera", title: "摄像头", width: 36, height: 36,
                        accessibilityValue: model.configuration.cameraDeviceName ?? appLocalized("已关闭")) {
                        RecorderInputGlyph(on: "video.fill", off: "video.slash.fill", enabled: model.configuration.recordsCamera)
                    } panel: { RecorderInputPopover(model: model, kind: .camera, mode: mode) }
                    RecorderPopoverButton(id: "system-audio", title: "系统声音", width: 36, height: 36,
                        accessibilityValue: model.configuration.recordsSystemAudio ? model.configuration.localizedSystemAudioSourceName : appLocalized("已关闭")) {
                        RecorderInputGlyph(on: "speaker.wave.2.fill", off: "speaker.slash.fill", enabled: model.configuration.recordsSystemAudio)
                    } panel: { RecorderInputPopover(model: model, kind: .systemAudio, mode: mode) }
                }
                .firstUseTourTarget("recorder.inputs", in: .recorder, highlight: .recorderInputs)

                RecorderSetupZoneDivider()

                HStack(spacing: 0) {
                    NotchTeleprompterButton(size: 36, openStudioWhenIdle: false)

                    editorWorkspaceButton

                    RecorderPopoverButton(id: "destination", title: "更多配置", width: 36, height: 36, panelWidth: 292) {
                        EditorSymbol("ellipsis", size: 14).font(.system(size: 14, weight: .medium))
                            .foregroundStyle(RecorderStyle.muted)
                            .frame(width: 36, height: 36)
                    } panel: { RecorderSavePopover(model: model) }
                    .firstUseTourTarget("recorder.save", in: .recorder, highlight: .rounded(RecorderStyle.controlRadius))
                }

                recordButton
                    .padding(.leading, 6)

                if model.captureSetup.windowForSoundCheck == nil {
                    VStack(spacing: 0) {
                        RecorderSetupDismissButton()
                        RecorderDragGrip(height: 22, dotSpacing: 2.5, dotSize: 1.85)
                    }
                    .frame(width: 22, height: 38)
                    .padding(.leading, 3)
                } else {
                    RecorderDragGrip()
                        .padding(.leading, 2)
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .frame(height: 48)
        }
        .disabled(model.isStartingAfterSoundCheck)
        .foregroundStyle(RecorderStyle.ink)
        .firstUseTour(.recorder, enabled: model.phase == .setup && model.captureSetup.windowForSoundCheck == nil && !model.showsRequiredPermissionGate)
    }

    /// Pure typographic scope selector: no bloated grey capsule or icon box.
    /// Hover reveals a quiet native highlight; clicking opens the 4 capture modes.
    private var sourcePicker: some View {
        RecorderPopoverButton(id: "source", title: "录制范围", height: 36,
            accessibilityValue: appLocalized(Self.label(for: mode)), accessibilityIdentifier: "recorder.source.menu", panelWidth: 164) {
            HStack(spacing: 4) {
                Text(appLocalized(Self.label(for: mode)))
                    .font(.appUI(size: 13.5, weight: .semibold))
                    .foregroundStyle(RecorderStyle.ink)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(RecorderStyle.muted)
            }
            .padding(.horizontal, 9)
            .frame(height: 36)
        } panel: {
            RecorderPopoverSurface(width: 164) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(CaptureSource.allCases) { source in
                        RecorderChoiceRow(title: Self.label(for: source), selected: source == mode) {
                            storedMode = source.rawValue
                            RecorderPopoverPresenter.shared.dismissAndPerform {
                                model.selectCaptureSource(source)
                            }
                        }
                    }
                }
            }
        }
    }

    private var editorWorkspaceButton: some View {
        let tip = appLocalized("进入剪辑面板")
        return RecorderNativeActionButton(
            accessibilityLabel: tip,
            toolTip: tip,
            accessibilityIdentifier: "recorder.setup.open-editor",
            isEnabled: true,
            width: 36,
            height: 36,
            cornerRadius: RecorderStyle.controlRadius,
            highlightOpacity: 0.05,
            action: { WindowCoordinator.openEditorFromSetupBar() }
        ) {
            AppLineIcon(kind: .scissors, size: 15)
                .foregroundStyle(RecorderStyle.muted)
                .frame(width: 36, height: 36)
        }
        .help(tip)
    }

    @ViewBuilder private var recordButton: some View {
        if let target = model.captureSetup.windowForSoundCheck {
            Button(appLocalized("开始录制")) {
                RecorderPopoverPresenter.shared.dismiss()
                model.startAfterWindowSoundCheck(windowID: target.id)
            }
            .buttonStyle(.borderedProminent).tint(RecorderStyle.recording)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("recorder.confirmed-window.start")
        } else {
            let label = String(format: appLocalized("开始录制 · %@"), appLocalized(Self.label(for: mode)))
            RecorderNativeActionButton(accessibilityLabel: label,
                toolTip: label,
                accessibilityIdentifier: RecorderCaptureSourceAccessibilityID.value(for: mode), isEnabled: true,
                width: 38, height: 38, cornerRadius: 9.5, highlightOpacity: 0, action: {
                    RecorderPopoverPresenter.shared.dismiss()
                    model.selectCaptureSource(mode)
                }) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                        .fill(RecorderStyle.recording)
                        .frame(width: 34, height: 34)
                    Circle().fill(.white).frame(width: 10.5, height: 10.5)
                }.frame(width: 38, height: 38)
            }.help(label)
        }
    }

    private static func label(for mode: CaptureSource) -> String {
        switch mode {
        case .display: "显示器"
        case .window: "窗口"
        case .area: "区域"
        case .device: "设备"
        }
    }
}

private struct RecorderSetupZoneDivider: View {
    var body: some View {
        Rectangle()
            .fill(RecorderStyle.line.opacity(0.65))
            .frame(width: 1, height: 14)
            .padding(.horizontal, 4)
            .accessibilityHidden(true)
    }
}

/// Compact horizontal minimize cap perched right above the 6-dot drag grip:
/// keeps the leading edge completely pure while grouping window controls together.
private struct RecorderSetupDismissButton: View {
    @State private var isHovered = false

    var body: some View {
        let tip = appLocalized("收起导航栏（⌘W）")
        RecorderNativeActionButton(
            accessibilityLabel: appLocalized("最小化收起导航栏"),
            toolTip: tip,
            accessibilityIdentifier: "recorder.setup.minimize",
            isEnabled: true,
            width: 22,
            height: 15,
            cornerRadius: 5,
            highlightOpacity: 0.06,
            action: {
                RecorderPopoverPresenter.shared.dismiss()
                WindowCoordinator.minimizeSetupBar()
            }
        ) {
            Capsule(style: .continuous)
                .fill(isHovered ? RecorderStyle.ink : RecorderStyle.faint.opacity(0.62))
                .frame(width: 8.5, height: 1.5)
                .frame(width: 22, height: 15)
        }
        .onHover { hovering in
            withAnimation(RecorderMotion.quick) {
                isHovered = hovering
            }
        }
        .help(tip)
    }
}

/// The app's own pictograms for the four things it can record, drawn on one
/// grid with one stroke so they read as a family.
struct RecorderModeGlyph: View {
    let mode: CaptureSource
    var size: CGFloat = 18
    var body: some View {
        AppLineIcon(kind: Self.kind(mode), size: size)
    }

    static func kind(_ mode: CaptureSource) -> AppLineIcon.Kind {
        switch mode {
        case .display: .display
        case .window: .window
        case .area: .spotlight
        case .device: .portrait
        }
    }
}

/// Soft ambient breathing mist + crisp ink contrast: when enabled, a slow,
/// tranquil radial halo gently breathes behind the deep-ink glyph (zero dots,
/// zero hard borders); when muted, a clean slashed outline recedes softly.
struct RecorderInputGlyph: View {
    let on: String
    let off: String
    var enabled = true
    var size: CGFloat = 15.5
    var breathesAura = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var auraExhaling = false

    var body: some View {
        let shouldBreathe = enabled && breathesAura && !reduceMotion
        ZStack {
            if enabled && breathesAura {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                RecorderStyle.mint.opacity(0.22),
                                RecorderStyle.mint.opacity(0.07),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 2,
                            endRadius: 16
                        )
                    )
                    .frame(width: 32, height: 32)
                    .scaleEffect(shouldBreathe && auraExhaling ? 0.86 : 1.05)
                    .opacity(shouldBreathe && auraExhaling ? 0.28 : 1.0)
                    .animation(
                        shouldBreathe
                            ? .easeInOut(duration: 2.8).repeatForever(autoreverses: true)
                            : .easeOut(duration: 0.2),
                        value: auraExhaling
                    )
            }
            EditorSymbol(enabled ? on : off, size: size)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(enabled ? RecorderStyle.ink : RecorderStyle.faint.opacity(0.46))
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 36, height: 36)
        .animation(RecorderMotion.quick, value: enabled)
        .onAppear {
            auraExhaling = shouldBreathe
        }
        .onChange(of: shouldBreathe) { _, active in
            auraExhaling = active
        }
    }
}

/// Restores the original living microphone micro-interaction: a delicate ring
/// that subtly flutters and opens with live ambient voice and rests cleanly
/// when the room is completely quiet.
struct RecorderMicrophoneGlyph: View {
    @ObservedObject var meter: LiveMicrophoneLevelState
    var enabled: Bool

    var body: some View {
        let level = enabled ? min(max(meter.value, 0), 1) : 0
        ZStack {
            Circle()
                .strokeBorder(RecorderStyle.mint, lineWidth: 1.45)
                .frame(width: 28, height: 28)
                .scaleEffect(0.78 + 0.34 * level)
                .opacity(min(1, level * 4))
                .animation(RecorderMotion.reduces ? nil : .spring(response: 0.2, dampingFraction: 0.62), value: level)
            RecorderInputGlyph(on: "mic.fill", off: "mic.slash.fill", enabled: enabled, breathesAura: false)
        }
        .frame(width: 36, height: 36)
        .accessibilityLabel(appLocalized("输入电平"))
        .accessibilityValue("\(Int(meter.value * 100))%")
    }
}

/// A handful of bars that move with the microphone. Used wherever a compact
/// "this is being heard" signal is enough.
struct RecorderLevelBars: View {
    @ObservedObject var meter: LiveMicrophoneLevelState
    var active = true
    var count = 4
    var height: CGFloat = 14
    private static let response: [Double] = [0.62, 1, 0.8, 0.5, 0.9, 0.7, 0.55, 0.95]

    var body: some View {
        let level = active ? min(max(meter.value, 0), 1) : 0
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<count, id: \.self) { index in
                let reach = min(1, level * 1.6 * Self.response[index % Self.response.count])
                Capsule()
                    .fill(level > 0.02 ? RecorderStyle.mint : RecorderStyle.faint)
                    .frame(width: 2.5, height: 3 + (height - 3) * reach)
            }
        }
        .frame(height: height)
        .animation(RecorderMotion.reduces ? nil : .spring(response: 0.18, dampingFraction: 0.6), value: level)
        .accessibilityHidden(true)
    }
}
