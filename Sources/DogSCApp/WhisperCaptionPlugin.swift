import AVFoundation
import CryptoKit
import Foundation
import RecorderCore
import os

enum WhisperCaptionPlugin {
    static let digest = "422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898"
    static let size = 59_707_625
    static var model: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local.srec.app/Models/ggml-base-q5_1.bin")
    }
    static var installed: Bool { (try? model.resourceValues(forKeys: [.fileSizeKey]).fileSize) == size }

    private final class ModelTransfer: NSObject, URLSessionTaskDelegate {
        let current = OSAllocatedUnfairLock(initialState: URLSessionTask?.none)
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            current.withLock { $0 = task }
        }
    }

    static func install(onProgress: @escaping @MainActor @Sendable (Int64) -> Void = { _ in }) async throws {
        let remote = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/f281eb45af861ab5e5297d23694b7d46e090c02c/ggml-base-q5_1.bin")!
        let transfer = ModelTransfer()
        let session = URLSession(configuration: .default, delegate: transfer, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let reporting = Task {
            var last: Int64 = -1
            while !Task.isCancelled {
                let bytes = transfer.current.withLock { $0?.countOfBytesReceived ?? 0 }
                if bytes != last {
                    await onProgress(min(bytes, Int64(size)))
                    last = bytes
                }
                try await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { reporting.cancel() }
        let (temp, response) = try await session.download(from: remote)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try importModel(temp)
        await onProgress(Int64(size))
    }

    static func importModel(_ url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count == size, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest else {
            throw AutoEditorEngine.ToolError(message: appLocalized("离线模型校验失败，请重试。"))
        }
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: model.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: model, options: .atomic)
    }

    @MainActor
    static func draft(media: EditorPreparedMedia, project: RecorderProject, language: String) async throws -> LocalCaptionDraft {
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: audio) }
        try await AudioOnlyExportPipeline(media: media.composition, outputURL: audio, project: project,
                                          voiceOnly: true, progressHandler: nil).run()
        return try await transcribe(audio: audio, duration: media.outputDuration, language: language)
    }

    static func transcribe(audio: URL, duration: Double, language: String) async throws -> LocalCaptionDraft {
        guard installed else { throw AutoEditorEngine.ToolError(message: appLocalized("请先在设置的扩展页安装离线语音模型。")) }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: output) }
        let lang = Locale(identifier: language).language.languageCode?.identifier ?? "auto"
        try await AutoEditorEngine.run(["whisper", audio.path, model.path, "--language", lang, "--format", "json", "-o", output.path])
        struct Line: Decodable { let start: Int; let end: Int; let text: String }
        let content = try String(contentsOf: output, encoding: .utf8)
        var cues: [SubtitleCue] = []
        let simplified = lang == "zh" && Locale(identifier: language).language.script?.identifier != "Hant"
        for line in content.split(whereSeparator: \.isNewline) {
            let entry = try JSONDecoder().decode(Line.self, from: Data(line.utf8))
            let start = max(Double(entry.start) / 1000, cues.last?.timing.endTime ?? 0)
            let end = min(Double(entry.end) / 1000, duration)
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard start < end, !text.isEmpty else { continue }
            let localized = simplified ? (text.applyingTransform(.init("Traditional-Simplified"), reverse: false) ?? text) : text
            cues.append(SubtitleCue(timing: .init(startTime: start, duration: end - start), text: localized))
        }
        return LocalCaptionDraft(cues: cues, pauses: [])
    }
}
