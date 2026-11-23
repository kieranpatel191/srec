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
                                 brightness: 0.05, warmth: 0.10, contrast: 0.06, clarity: 0.08,
                                 faceSlimming: 0.08, jawline: 0.04, eyeEnlarge: 0.03,
                                 noseWidth: 0.02, lipFullness: 0.02, nasolabialSoftening: 0.10,
                                 browEyeDistance: 0.02, chinLength: 0.03)
        case .cameraReady:
            CameraBeautySettings(captureMode: .beauty, smoothing: 0.46, whitening: 0.22,
                                 brightness: 0.09, warmth: 0.18, contrast: 0.12, clarity: 0.12,
                                 faceSlimming: 0.15, jawline: 0.08, eyeEnlarge: 0.06,
                                 noseWidth: 0.04, lipFullness: 0.05, nasolabialSoftening: 0.16,
                                 browEyeDistance: 0.05, chinLength: 0.06)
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
    public var faceSlimming: Double { didSet { faceSlimming = Self.strength(faceSlimming) } }
    public var jawline: Double { didSet { jawline = Self.strength(jawline) } }
    public var eyeEnlarge: Double { didSet { eyeEnlarge = Self.strength(eyeEnlarge) } }
    public var noseWidth: Double { didSet { noseWidth = Self.strength(noseWidth) } }
    public var lipFullness: Double { didSet { lipFullness = Self.strength(lipFullness) } }
    public var nasolabialSoftening: Double { didSet { nasolabialSoftening = Self.strength(nasolabialSoftening) } }
    public var browEyeDistance: Double { didSet { browEyeDistance = Self.strength(browEyeDistance) } }
    public var chinLength: Double { didSet { chinLength = Self.strength(chinLength) } }
    public var captureMode: CameraBeautyCaptureMode
    public var isEnabled: Bool {
        captureMode == .beauty
            && [smoothing, whitening, brightness, warmth, contrast, clarity,
                faceSlimming, jawline, eyeEnlarge, noseWidth, lipFullness,
                nasolabialSoftening, browEyeDistance, chinLength].contains { $0 > 0 }
    }

    public init(
        captureMode: CameraBeautyCaptureMode = .original,
        smoothing: Double = 0,
        whitening: Double = 0,
        brightness: Double = 0,
        warmth: Double = 0,
        contrast: Double = 0,
        clarity: Double = 0,
        faceSlimming: Double = 0,
        jawline: Double = 0,
        eyeEnlarge: Double = 0,
        noseWidth: Double = 0,
        lipFullness: Double = 0,
        nasolabialSoftening: Double = 0,
        browEyeDistance: Double = 0,
        chinLength: Double = 0
    ) {
        self.captureMode = captureMode
        self.smoothing = Self.strength(smoothing)
        self.whitening = Self.strength(whitening)
        self.brightness = Self.strength(brightness)
        self.warmth = Self.strength(warmth)
        self.contrast = Self.strength(contrast)
        self.clarity = Self.strength(clarity)
        self.faceSlimming = Self.strength(faceSlimming)
        self.jawline = Self.strength(jawline)
        self.eyeEnlarge = Self.strength(eyeEnlarge)
        self.noseWidth = Self.strength(noseWidth)
        self.lipFullness = Self.strength(lipFullness)
        self.nasolabialSoftening = Self.strength(nasolabialSoftening)
        self.browEyeDistance = Self.strength(browEyeDistance)
        self.chinLength = Self.strength(chinLength)
    }

    private enum CodingKeys: String, CodingKey {
        case smoothing, whitening, brightness, warmth, contrast, clarity
        case faceSlimming, jawline, eyeEnlarge, noseWidth, lipFullness, nasolabialSoftening
        case browEyeDistance, chinLength
        case captureMode
    }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let smoothing = try c.decodeIfPresent(Double.self, forKey: .smoothing) ?? 0
        let whitening = try c.decodeIfPresent(Double.self, forKey: .whitening) ?? 0
        let brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 0
        let warmth = try c.decodeIfPresent(Double.self, forKey: .warmth) ?? 0
        let contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 0
        let clarity = try c.decodeIfPresent(Double.self, forKey: .clarity) ?? 0
        let faceSlimming = try c.decodeIfPresent(Double.self, forKey: .faceSlimming) ?? 0
        let jawline = try c.decodeIfPresent(Double.self, forKey: .jawline) ?? 0
        let eyeEnlarge = try c.decodeIfPresent(Double.self, forKey: .eyeEnlarge) ?? 0
        let noseWidth = try c.decodeIfPresent(Double.self, forKey: .noseWidth) ?? 0
        let lipFullness = try c.decodeIfPresent(Double.self, forKey: .lipFullness) ?? 0
        let nasolabialSoftening = try c.decodeIfPresent(Double.self, forKey: .nasolabialSoftening) ?? 0
        let browEyeDistance = try c.decodeIfPresent(Double.self, forKey: .browEyeDistance) ?? 0
        let chinLength = try c.decodeIfPresent(Double.self, forKey: .chinLength) ?? 0
        let mode = try c.decodeIfPresent(CameraBeautyCaptureMode.self, forKey: .captureMode)
            ?? ([smoothing, whitening, brightness, warmth, contrast, clarity,
                 faceSlimming, jawline, eyeEnlarge, noseWidth, lipFullness,
                 nasolabialSoftening, browEyeDistance, chinLength].contains { $0 > 0 } ? .beauty : .original)
        self.init(captureMode: mode, smoothing: smoothing, whitening: whitening,
                  brightness: brightness, warmth: warmth, contrast: contrast, clarity: clarity,
                  faceSlimming: faceSlimming, jawline: jawline, eyeEnlarge: eyeEnlarge,
                  noseWidth: noseWidth, lipFullness: lipFullness,
                  nasolabialSoftening: nasolabialSoftening, browEyeDistance: browEyeDistance,
                  chinLength: chinLength)
    }

    public func withCaptureMode(_ mode: CameraBeautyCaptureMode) -> Self {
        Self(captureMode: mode, smoothing: smoothing, whitening: whitening,
             brightness: brightness, warmth: warmth, contrast: contrast, clarity: clarity,
             faceSlimming: faceSlimming, jawline: jawline, eyeEnlarge: eyeEnlarge,
             noseWidth: noseWidth, lipFullness: lipFullness,
             nasolabialSoftening: nasolabialSoftening, browEyeDistance: browEyeDistance,
             chinLength: chinLength)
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
            && abs(faceSlimming - candidate.faceSlimming) < 0.0001
            && abs(jawline - candidate.jawline) < 0.0001
            && abs(eyeEnlarge - candidate.eyeEnlarge) < 0.0001
            && abs(noseWidth - candidate.noseWidth) < 0.0001
            && abs(lipFullness - candidate.lipFullness) < 0.0001
            && abs(nasolabialSoftening - candidate.nasolabialSoftening) < 0.0001
            && abs(browEyeDistance - candidate.browEyeDistance) < 0.0001
            && abs(chinLength - candidate.chinLength) < 0.0001
    }

    private static func strength(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }
}
