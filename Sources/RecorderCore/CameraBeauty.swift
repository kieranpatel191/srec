import Foundation

public enum CameraBeautyCaptureMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case original
    case beauty

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .original: "原始画面"
        case .beauty: "实时美颜"
        }
    }
}

public enum CameraBeautyPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case natural
    case cameraReady
    case custom

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .natural: "日常自然"
        case .cameraReady: "镜头表现"
        case .custom: "我的设置"
        }
    }

    public var detail: String {
        switch self {
        case .natural: "轻度修饰，保留真实肤质"
        case .cameraReady: "更适合口播和教程录屏"
        case .custom: "沿用你上次调整的参数"
        }
    }

    public var settings: CameraBeautySettings {
        switch self {
        case .natural:
            CameraBeautySettings(captureMode: .beauty, smoothing: 0.30, whitening: 0.12)
        case .cameraReady:
            CameraBeautySettings(captureMode: .beauty, smoothing: 0.46, whitening: 0.22)
        case .custom:
            CameraBeautySettings(captureMode: .beauty)
        }
    }
}

public struct CameraBeautySettings: Codable, Equatable, Sendable {
    public var smoothing: Double { didSet { smoothing = Self.strength(smoothing) } }
    public var whitening: Double { didSet { whitening = Self.strength(whitening) } }
    public var captureMode: CameraBeautyCaptureMode
    public var isEnabled: Bool { captureMode == .beauty && (smoothing > 0 || whitening > 0) }

    public init(
        captureMode: CameraBeautyCaptureMode = .original,
        smoothing: Double = 0,
        whitening: Double = 0
    ) {
        self.captureMode = captureMode
        self.smoothing = Self.strength(smoothing)
        self.whitening = Self.strength(whitening)
    }

    private enum CodingKeys: String, CodingKey { case smoothing, whitening, captureMode }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let smoothing = try c.decodeIfPresent(Double.self, forKey: .smoothing) ?? 0
        let whitening = try c.decodeIfPresent(Double.self, forKey: .whitening) ?? 0
        let mode = try c.decodeIfPresent(CameraBeautyCaptureMode.self, forKey: .captureMode)
            ?? ((smoothing > 0 || whitening > 0) ? .beauty : .original)
        self.init(captureMode: mode, smoothing: smoothing, whitening: whitening)
    }

    public func withCaptureMode(_ mode: CameraBeautyCaptureMode) -> Self {
        Self(captureMode: mode, smoothing: smoothing, whitening: whitening)
    }

    public func matches(_ preset: CameraBeautyPreset) -> Bool {
        guard preset != .custom else { return false }
        let candidate = preset.settings
        return captureMode == .beauty
            && abs(smoothing - candidate.smoothing) < 0.0001
            && abs(whitening - candidate.whitening) < 0.0001
    }

    private static func strength(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }
}
