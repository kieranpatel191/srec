import Foundation

/// Runtime storage policy for an active recording.
///
/// The preflight check protects the first minute. This policy keeps sampling
/// the volume while the recording is running so a long take can end cleanly
/// before the writer reaches ENOSPC.
struct RecordingStorageHealth: Equatable, Sendable {
    enum Level: Equatable, Sendable {
        case healthy
        case warning
        case critical
        case unavailable
    }

    static let defaultWarningFloor: Int64 = 512 * 1024 * 1024
    static let defaultCriticalFloor: Int64 = 128 * 1024 * 1024

    let level: Level
    let availableBytes: Int64?
    let estimatedBytesPerMinute: Int64
    let estimatedRemainingMinutes: Double?
    let warningThresholdBytes: Int64
    let criticalThresholdBytes: Int64

    static func evaluate(
        availableBytes: Int64?,
        estimatedBytesPerMinute: Int64,
        warningFloor: Int64 = defaultWarningFloor,
        criticalFloor: Int64 = defaultCriticalFloor
    ) -> Self {
        let bytesPerMinute = max(estimatedBytesPerMinute, 1)
        let warningThreshold = max(
            safeMultiply(bytesPerMinute, 2),
            max(warningFloor, 0)
        )
        let criticalThreshold = max(
            bytesPerMinute,
            max(criticalFloor, 0)
        )
        guard let availableBytes else {
            return Self(
                level: .unavailable,
                availableBytes: nil,
                estimatedBytesPerMinute: bytesPerMinute,
                estimatedRemainingMinutes: nil,
                warningThresholdBytes: warningThreshold,
                criticalThresholdBytes: criticalThreshold
            )
        }

        let available = max(availableBytes, 0)
        let level: Level
        if available < criticalThreshold {
            level = .critical
        } else if available < warningThreshold {
            level = .warning
        } else {
            level = .healthy
        }
        return Self(
            level: level,
            availableBytes: available,
            estimatedBytesPerMinute: bytesPerMinute,
            estimatedRemainingMinutes: Double(available) / Double(bytesPerMinute),
            warningThresholdBytes: warningThreshold,
            criticalThresholdBytes: criticalThreshold
        )
    }

    var shouldStop: Bool { level == .critical }

    var userMessage: String? {
        switch level {
        case .healthy, .unavailable:
            return nil
        case .warning:
            let minutes = estimatedRemainingMinutes ?? 0
            return String(
                format: appLocalized("录制磁盘空间偏低，预计还可录制 %.1f 分钟。SREC 会继续保存，并在空间不足前安全结束。"),
                minutes
            )
        case .critical:
            return appLocalized("录制磁盘空间即将用尽，SREC 正在安全结束并保留已写入内容。请释放空间后再试。")
        }
    }

    /// AVAssetWriter and JSON journal writes can surface either POSIX ENOSPC
    /// or Cocoa's fileWriteOutOfSpace. Walk the underlying-error chain because
    /// both frameworks commonly wrap the original filesystem error.
    static func isOutOfSpaceError(_ error: any Error) -> Bool {
        var current: NSError? = error as NSError
        var visited = Set<ObjectIdentifier>()
        while let candidate = current {
            let identity = ObjectIdentifier(candidate)
            guard visited.insert(identity).inserted else { return false }
            if candidate.domain == NSPOSIXErrorDomain, candidate.code == ENOSPC {
                return true
            }
            if candidate.domain == NSCocoaErrorDomain,
               candidate.code == CocoaError.fileWriteOutOfSpace.rawValue {
                return true
            }
            current = candidate.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    private static func safeMultiply(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let result = lhs.multipliedReportingOverflow(by: rhs)
        return result.overflow ? Int64.max : result.partialValue
    }
}
