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
            CameraBeautySettings(captureMode: .beauty, smoothing: 0.30, whitening: 0.12,
                                 brightness: 0.05, warmth: 0.10, contrast: 0.06, clarity: 0.08)
        case .cameraReady:
            CameraBeautySettings(captureMode: .beauty, smoothing: 0.46, whitening: 0.22,
                                 brightness: 0.09, warmth: 0.18, contrast: 0.12, clarity: 0.12)
        case .custom:
            CameraBeautySettings(captureMode: .beauty)
        }
    }
}

public struct CameraBeautySettings: Codable, Equatable, Sendable {
    public var smoothing: Double { didSet { smoothing = Self.strength(smoothing) } }
    public var whitening: Double { didSet { whitening = Self.strength(whitening) } }
    /// Small, face-masked tonal controls. Values are normalized so the UI can
    /// stay simple while the renderer maps them to conservative image ranges.
    public var brightness: Double { didSet { brightness = Self.strength(brightness) } }
    public var warmth: Double { didSet { warmth = Self.strength(warmth) } }
    public var contrast: Double { didSet { contrast = Self.strength(contrast) } }
    public var clarity: Double { didSet { clarity = Self.strength(clarity) } }
    public var captureMode: CameraBeautyCaptureMode
    public var isEnabled: Bool {
        captureMode == .beauty
            && [smoothing, whitening, brightness, warmth, contrast, clarity].contains { $0 > 0 }
    }

    public init(
        captureMode: CameraBeautyCaptureMode = .original,
        smoothing: Double = 0,
        whitening: Double = 0,
        brightness: Double = 0,
        warmth: Double = 0,
        contrast: Double = 0,
        clarity: Double = 0
    ) {
        self.captureMode = captureMode
        self.smoothing = Self.strength(smoothing)
        self.whitening = Self.strength(whitening)
        self.brightness = Self.strength(brightness)
        self.warmth = Self.strength(warmth)
        self.contrast = Self.strength(contrast)
        self.clarity = Self.strength(clarity)
    }

    private enum CodingKeys: String, CodingKey {
        case smoothing, whitening, brightness, warmth, contrast, clarity, captureMode
    }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let smoothing = try c.decodeIfPresent(Double.self, forKey: .smoothing) ?? 0
        let whitening = try c.decodeIfPresent(Double.self, forKey: .whitening) ?? 0
        let brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 0
        let warmth = try c.decodeIfPresent(Double.self, forKey: .warmth) ?? 0
        let contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 0
        let clarity = try c.decodeIfPresent(Double.self, forKey: .clarity) ?? 0
        let mode = try c.decodeIfPresent(CameraBeautyCaptureMode.self, forKey: .captureMode)
            ?? ([smoothing, whitening, brightness, warmth, contrast, clarity].contains { $0 > 0 } ? .beauty : .original)
        self.init(captureMode: mode, smoothing: smoothing, whitening: whitening,
                  brightness: brightness, warmth: warmth, contrast: contrast, clarity: clarity)
    }

    public func withCaptureMode(_ mode: CameraBeautyCaptureMode) -> Self {
        Self(captureMode: mode, smoothing: smoothing, whitening: whitening,
             brightness: brightness, warmth: warmth, contrast: contrast, clarity: clarity)
    }

    public func matches(_ preset: CameraBeautyPreset) -> Bool {
        guard preset != .custom else { return false }
        let candidate = preset.settings
        return captureMode == .beauty
            && abs(smoothing - candidate.smoothing) < 0.0001
            && abs(whitening - candidate.whitening) < 0.0001
            && abs(brightness - candidate.brightness) < 0.0001
            && abs(warmth - candidate.warmth) < 0.0001
            && abs(contrast - candidate.contrast) < 0.0001
            && abs(clarity - candidate.clarity) < 0.0001
    }

    private static func strength(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }
}
