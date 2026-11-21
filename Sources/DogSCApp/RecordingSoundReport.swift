import RecorderCore
import SwiftUI

enum RecordedAudioSignal: String, Sendable {
    case present = "已录到声音"
    case quiet = "全轨未发现明显声音"
    case missing = "缺少音轨"
    case unreadable = "无法读取音轨"

    static func inspect(_ url: URL?) async throws -> Self {
        do {
            let peaks = try await MediaAnalyzer.waveform(url, sampleCount: 1, stopAtFirstSignal: true)
            return peaks.contains(where: { $0 > 0 }) ? .present : .quiet
        } catch is CancellationError {
            throw CancellationError()
        } catch MediaAnalysisError.missingAudioTrack {
            return .missing
        } catch {
            return .unreadable
        }
    }
}

/// Runs entirely on recorded media and only while the disclosure is open.
struct RecordingSoundReport: View {
    let project: RecorderProject
    let screen: URL?
    let microphone: URL?
    @State private var systemResult: RecordedAudioSignal?
    @State private var microphoneResult: RecordedAudioSignal?

    var body: some View {
        VStack(spacing: 3) {
            if project.capture.recordsSystemAudio { row("系统声音", systemResult) }
            if project.capture.recordsMicrophone { row("麦克风", microphoneResult) }
        }
        .task(id: screen) {
            if project.capture.recordsSystemAudio { systemResult = try? await RecordedAudioSignal.inspect(screen) }
        }
        .task(id: microphone) {
            if project.capture.recordsMicrophone { microphoneResult = try? await RecordedAudioSignal.inspect(microphone) }
        }
    }

    private func row(_ title: String, _ result: RecordedAudioSignal?) -> some View {
        HStack {
            Text(appLocalized(title))
            Spacer()
            Text(appLocalized(result?.rawValue ?? "检查中…")).foregroundStyle(result == .present ? .primary : .secondary)
        }
        .accessibilityElement(children: .combine)
        .help(result == .quiet ? appLocalized("已解码音轨，峰值低于约 −38 dBFS。") : "")
    }
}
