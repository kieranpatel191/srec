import Foundation
import RecorderCore
import os

/// Both operations use the same pinned native executable. Auto-Editor carries
/// whisper.cpp, so the optional recognizer does not require a second runtime.
enum AutoEditorEngine {
    struct ToolError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    @discardableResult
    static func run(_ arguments: [String], acceptsEmptyTimeline: Bool = false) async throws -> Bool {
        let executable = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/auto-editor")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw ToolError(message: appLocalized("随应用提供的剪辑引擎缺失，请重新安装 SREC。"))
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let errorLog = OSAllocatedUnfairLock(initialState: Data())
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                do {
                    try Task.checkCancellation()
                    try AgentCLICommand.start(process, consume: { _ in }, consumeError: { data in
                        errorLog.withLock { bytes in
                            bytes.append(data)
                            if bytes.count > 4096 { bytes.removeFirst(bytes.count - 4096) }
                        }
                    }, finished: { continuation.resume(returning: $0.terminationStatus) })
                    if Task.isCancelled { AgentProcessCancellation.request(process) }
                } catch { continuation.resume(throwing: error) }
            }
        } onCancel: { AgentProcessCancellation.request(process) }
        try Task.checkCancellation()
        guard status == 0 else {
            let reason = String(decoding: errorLog.withLock { $0 }, as: UTF8.self)
            if acceptsEmptyTimeline && reason.contains("Timeline is empty, nothing to do.") { return false }
            throw ToolError(message: appLocalized("本地分析未完成。") + " " + String(reason.suffix(1000)))
        }
        return true
    }

    static func quietRanges(audioURL: URL, duration: Double) async throws -> [MediaTimeRange] {
        let result = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".v3")
        defer { try? FileManager.default.removeItem(at: result) }
        // Request a decision list. The tool never renders, opens, or replaces a video.
        let hasTimeline = try await run([audioURL.path, "--edit", "audio:threshold=0.025", "--margin", "0", "--smooth", "0",
                       "--no-cache", "--progress", "none", "--no-open", "--time-base", "100",
                       "--export", "v3", "-o", result.path], acceptsEmptyTimeline: true)
        guard hasTimeline else { return [] }
        return try quietRanges(decisionList: Data(contentsOf: result), duration: duration)
    }

    static func quietRanges(decisionList: Data, duration: Double) throws -> [MediaTimeRange] {
        struct DecisionList: Decodable {
            struct Clip: Decodable { let offset: Int; let dur: Int }
            let version: String; let timebase: String; let a: [[Clip]]
        }
        let plan = try JSONDecoder().decode(DecisionList.self, from: decisionList)
        guard duration.isFinite, duration > 0, plan.version == "3", plan.timebase == "100/1", plan.a.count <= 1 else {
            throw ToolError(message: appLocalized("剪点格式无法读取，请重新分析。"))
        }
        // offset is in the original audio's clock. start is in Auto-Editor's
        // shortened clock and cannot be used to locate the cut in SREC.
        let retained = plan.a.first ?? []
        guard !retained.isEmpty else { return [] }
        var cursor = 0.0
        var gaps: [MediaTimeRange] = []
        for clip in retained {
            let start = Double(clip.offset) / 100
            let end = start + Double(clip.dur) / 100
            guard clip.offset >= 0, clip.dur > 0, start >= cursor - 0.00001, end <= duration + 0.12 else {
                throw ToolError(message: appLocalized("剪点时间与当前工程不一致，请重新分析。"))
            }
            if let gap = MediaTimeRange(start: cursor, duration: min(start, duration) - cursor) { gaps.append(gap) }
            cursor = min(duration, end)
        }
        if let gap = MediaTimeRange(start: cursor, duration: duration - cursor) { gaps.append(gap) }
        return gaps
    }
}
