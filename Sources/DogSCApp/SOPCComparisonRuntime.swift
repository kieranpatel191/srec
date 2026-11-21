import Foundation
import os

/// The app-owned runtime exposes the same operations in development and in a
/// signed installation. Keep shell interpretation outside all user input.
struct SOPCComparisonRuntime: Sendable {
    var directory: URL

    static var bundled: Self {
        Self(directory: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/PackagingRuntime"))
    }

    func run(_ arguments: [String]) async throws -> Data {
        try Task.checkCancellation()
        let bridge = directory.appendingPathComponent("bridge.sh")
        guard FileManager.default.isReadableFile(atPath: bridge.path) else {
            throw SOPCComparisonError("内置包装组件不完整，请重新安装 SREC。")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [bridge.path] + arguments
        process.standardInput = FileHandle.nullDevice
        let output = OSAllocatedUnfairLock(initialState: Data())
        let errors = OSAllocatedUnfairLock(initialState: Data())
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                do {
                    try Task.checkCancellation()
                    try AgentCLICommand.start(process, consume: { data in
                        output.withLock { $0.append(data) }
                    }, consumeError: { data in
                        errors.withLock { buffer in
                            buffer.append(data)
                            if buffer.count > 8192 { buffer.removeFirst(buffer.count - 8192) }
                        }
                    }, finished: { task in
                        continuation.resume(returning: task.terminationStatus)
                    })
                    if Task.isCancelled { AgentProcessCancellation.request(process) }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            AgentProcessCancellation.request(process)
        }
        try Task.checkCancellation()
        guard status == 0 else {
            let detail = String(decoding: errors.withLock { $0 }, as: UTF8.self)
            throw SOPCComparisonError("包装组件未能完成操作。\n" + String(detail.suffix(1200)))
        }
        return output.withLock { $0 }
    }
}
