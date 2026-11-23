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
                }
                .frame(maxWidth: 360, alignment: .leading)
                .padding(.horizontal, 16).padding(.top, 10)
                WindowSoundCheck(model: model, windowID: window.id)
                    .padding(.horizontal, 16).padding(.top, 4)
            }
            HStack(spacing: 0) {
                sourcePicker
                    .firstUseTourTarget("recorder.source", in: .recorder, highlight: .rounded(RecorderStyle.controlRadius))

                HStack(spacing: 0) {
                    RecorderPopoverButton(id: "microphone", title: "麦克风", width: 44, height: 44,
                        accessibilityValue: model.configuration.microphoneDeviceName ?? appLocalized("已关闭")) {
                        RecorderMicrophoneGlyph(meter: model.microphoneInputLevel, enabled: model.configuration.recordsMicrophone)
                    } panel: { RecorderInputPopover(model: model, kind: .microphone, mode: mode) }
                    RecorderPopoverButton(id: "camera", title: "摄像头", width: 44, height: 44,
                        accessibilityValue: model.configuration.cameraDeviceName ?? appLocalized("已关闭")) {
                        RecorderInputGlyph(on: "video.fill", off: "video.slash.fill", enabled: model.configuration.recordsCamera)
                    } panel: { RecorderInputPopover(model: model, kind: .camera, mode: mode) }
                    RecorderPopoverButton(id: "system-audio", title: "系统声音", width: 44, height: 44,
                        accessibilityValue: model.configuration.recordsSystemAudio ? model.configuration.localizedSystemAudioSourceName : appLocalized("已关闭")) {
                        RecorderInputGlyph(on: "speaker.wave.2.fill", off: "speaker.slash.fill", enabled: model.configuration.recordsSystemAudio)
                    } panel: { RecorderInputPopover(model: model, kind: .systemAudio, mode: mode) }
                }
                .firstUseTourTarget("recorder.inputs", in: .recorder, highlight: .recorderInputs)
                .padding(.leading, 6)

                RecorderPopoverButton(id: "destination", title: "保存与录制配置", width: 44, height: 44, panelWidth: 300) {
                    EditorSymbol("ellipsis", size: 15).font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(RecorderStyle.muted)
                        .frame(width: 44, height: 44)
                } panel: { RecorderSavePopover(model: model) }
                .firstUseTourTarget("recorder.save", in: .recorder, highlight: .rounded(RecorderStyle.controlRadius))

                recordButton.padding(.leading, 4)
                RecorderDragGrip()
            }
            .padding(.horizontal, 8)
            .frame(height: 56)
        }
        .disabled(model.isStartingAfterSoundCheck)
        .foregroundStyle(RecorderStyle.ink)
        .firstUseTour(.recorder, enabled: model.phase == .setup && model.captureSetup.windowForSoundCheck == nil && !model.showsRequiredPermissionGate)
    }

    private var sourcePicker: some View {
        RecorderPopoverButton(id: "source", title: "录制范围", width: 132, height: 44,
            accessibilityValue: appLocalized(Self.label(for: mode)), accessibilityIdentifier: "recorder.source.menu", panelWidth: 190) {
            HStack(spacing: 6) {
                RecorderModeGlyph(mode: mode)
                Text(appLocalized(Self.label(for: mode)))
                Image(systemName: "chevron.down").font(.system(size: 9))
            }
            .font(.appUI(size: 13, weight: .semibold))
            .padding(.horizontal, 12).frame(width: 132, height: 40)
            .background(RecorderStyle.well, in: RoundedRectangle(cornerRadius: RecorderStyle.controlRadius))
        } panel: {
            RecorderPopoverSurface(width: 190) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(appLocalized("录制范围"))
                        .font(.appUI(size: 12, weight: .medium))
                        .foregroundStyle(RecorderStyle.muted)
                        .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 6)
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

    @ViewBuilder private var recordButton: some View {
        if let target = model.captureSetup.windowForSoundCheck {
            Button(appLocalized("开始录制")) {
                RecorderPopoverPresenter.shared.dismiss()
                model.startAfterWindowSoundCheck(windowID: target.id)
            }
            .buttonStyle(.borderedProminent).tint(RecorderStyle.recording)
            .accessibilityIdentifier("recorder.confirmed-window.start")
        } else {
            let label = String(format: appLocalized("选择录制目标：%@"), appLocalized(Self.label(for: mode)))
            RecorderNativeActionButton(accessibilityLabel: label,
                accessibilityIdentifier: RecorderCaptureSourceAccessibilityID.value(for: mode), isEnabled: true,
                width: 44, height: 44, cornerRadius: RecorderStyle.controlRadius, highlightOpacity: 0, action: {
                    RecorderPopoverPresenter.shared.dismiss()
                    model.selectCaptureSource(mode)
                }) {
                ZStack {
                    RoundedRectangle(cornerRadius: RecorderStyle.controlRadius, style: .continuous)
                        .fill(RecorderStyle.recording).frame(width: 38, height: 38)
                    Circle().fill(.white).frame(width: 12, height: 12)
                }.frame(width: 44, height: 44)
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

/// The app's own pictograms for the four things it can record, drawn on one
/// grid with one stroke so they read as a family.
/// The capture source as one of the app's icons (EDT-078).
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

/// An input says whether it will be recorded with its own shape: a filled
/// glyph when live, a struck-through one when off. No badge, no tinted disc.
struct RecorderInputGlyph: View {
    let on: String
    let off: String
    var enabled = true
    var size: CGFloat = 16

    var body: some View {
        EditorSymbol(enabled ? on : off, size: size)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(enabled ? RecorderStyle.ink : RecorderStyle.faint)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 44, height: 44)
            .animation(RecorderMotion.quick, value: enabled)
    }
}

/// The microphone also shows that it can hear: a ring that opens with the
/// live input level and rests when the room is quiet.
struct RecorderMicrophoneGlyph: View {
    @ObservedObject var meter: LiveMicrophoneLevelState
    var enabled: Bool

    var body: some View {
        let level = enabled ? min(max(meter.value, 0), 1) : 0
        ZStack {
            Circle()
                .strokeBorder(RecorderStyle.mint, lineWidth: 1.5)
                .frame(width: 30, height: 30)
                .scaleEffect(0.78 + 0.34 * level)
                .opacity(min(1, level * 4))
                .animation(RecorderMotion.reduces ? nil : .spring(response: 0.2, dampingFraction: 0.62), value: level)
            RecorderInputGlyph(on: "mic.fill", off: "mic.slash.fill", enabled: enabled)
        }
        .frame(width: 44, height: 44)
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
