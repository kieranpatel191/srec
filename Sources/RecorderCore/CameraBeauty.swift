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

public enum CameraBeautyEngineMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case lumina
    case mediapipe
    case vision

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .automatic: "智能优选 (Lumina)"
        case .lumina: "Lumina 实时美颜引擎"
        case .mediapipe: "MediaPipe 原生局部网格"
        case .vision: "Apple Vision 轻量兼容"
        }
    }
}

public enum CameraBeautyFilter: Int, Codable, CaseIterable, Identifiable, Sendable {
    case none = 0
    case sunny = 1
    case film = 2
    case oxygen = 3
    case bellflower = 4
    case fair = 5
    case gentle = 6
    case firstSight = 7
    case gray = 8
    case island = 9
    case summer = 10
    case clear = 11
    case icy = 12
    case natural = 13
    case glow = 14
    case porcelain = 15

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .none: "无滤镜"
        case .sunny: "暖阳"
        case .film: "胶片"
        case .oxygen: "氧气"
        case .bellflower: "桔梗"
        case .fair: "白皙"
        case .gentle: "温柔"
        case .firstSight: "初见"
        case .gray: "高级灰"
        case .island: "海岛"
        case .summer: "浅夏"
        case .clear: "清透"
        case .icy: "冷白"
        case .natural: "自然"
        case .glow: "焕肤"
        case .porcelain: "粉瓷"
        }
    }
}

public enum CameraBeautyStyleMakeup: Int, Codable, CaseIterable, Identifiable, Sendable {
    case none = 0
    case fair = 1
    case korean = 2
    case energetic = 3
    case warm = 4
    case western = 5
    case elegant = 6
    case sweet = 7
    case deep = 8
    case bareFace = 9
    case senior = 10
    case junior = 11

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .none: "无风格妆"
        case .fair: "白皙"
        case .korean: "韩系"
        case .energetic: "元气"
        case .warm: "温暖"
        case .western: "欧美"
        case .elegant: "优雅"
        case .sweet: "甜美"
        case .deep: "深邃"
        case .bareFace: "伪素颜"
        case .senior: "学姐"
        case .junior: "学妹"
        }
    }
}

public enum CameraBeautyBackgroundMode: Int, Codable, CaseIterable, Identifiable, Sendable {
    case none = 0
    case blur = 1
    case image = 2

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .none: "实景原背景"
        case .blur: "人像背景虚化"
        case .image: "自定义背景图"
        }
    }
}

public enum CameraBeautyAvatar: Int, Codable, CaseIterable, Identifiable, Sendable {
    case none = 0
    case pig = 1
    case bunny = 2
    case cat = 3
    case bear = 4
    case panda = 5
    case frog = 6

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .none: "无头像"
        case .pig: "小猪"
        case .bunny: "兔子"
        case .cat: "猫咪"
        case .bear: "小熊"
        case .panda: "熊猫"
        case .frog: "青蛙"
        }
    }
}

public enum CameraBeautyHeadAccessory: Int, Codable, CaseIterable, Identifiable, Sendable {
    case none = 0
    case catEars = 1
    case bunnyEars = 2
    case crown = 3
    case flowers = 4
    case halo = 5
    case horns = 6
    case partyHat = 7
    case santaHat = 8

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .none: "无"
        case .catEars: "猫耳"
        case .bunnyEars: "兔耳"
        case .crown: "皇冠"
        case .flowers: "花环"
        case .halo: "天使光环"
        case .horns: "小恶魔角"
        case .partyHat: "派对帽"
        case .santaHat: "圣诞帽"
        }
    }
}

public enum CameraBeautyEyeAccessory: Int, Codable, CaseIterable, Identifiable, Sendable {
    case none = 0
    case sunglasses = 1
    case roundGlasses = 2
    case thickFrames = 3
    case heartGlasses = 4
    case eyePatch = 5

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .none: "无"
        case .sunglasses: "酷黑墨镜"
        case .roundGlasses: "金丝圆框"
        case .thickFrames: "复古黑框"
        case .heartGlasses: "甜心眼镜"
        case .eyePatch: "独眼眼罩"
        }
    }
}

public enum CameraBeautyEarAccessory: Int, Codable, CaseIterable, Identifiable, Sendable {
    case none = 0
    case goldHoops = 1
    case pearlStuds = 2
    case tassels = 3
    case cherries = 4

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .none: "无"
        case .goldHoops: "金色圆环"
        case .pearlStuds: "珍珠耳钉"
        case .tassels: "灵动流苏"
        case .cherries: "甜美樱桃"
        }
    }
}

public enum CameraBeautyNeckAccessory: Int, Codable, CaseIterable, Identifiable, Sendable {
    case none = 0
    case goldChain = 1
    case pearls = 2
    case khata = 3
    case bowTie = 4

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .none: "无"
        case .goldChain: "金色项链"
        case .pearls: "珍珠项链"
        case .khata: "纯白哈达"
        case .bowTie: "绅士领结"
        }
    }
}

public enum CameraBeautyMouthAccessory: Int, Codable, CaseIterable, Identifiable, Sendable {
    case none = 0
    case cigar = 1
    case cigarette = 2
    case lollipop = 3
    case rose = 4

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .none: "无"
        case .cigar: "复古雪茄"
        case .cigarette: "道具香烟"
        case .lollipop: "彩虹棒棒糖"
        case .rose: "浪漫玫瑰"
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
        case .natural: "自然模式"
        case .cameraReady: "夸张模式"
        case .custom: "我的设置"
        }
    }

    public var detail: String {
        switch self {
        case .natural: "清透真实 · 保留自然肤质"
        case .cameraReady: "立体精修 · 强表现力上镜"
        case .custom: "沿用你专属微调的美颜参数"
        }
    }

    public var settings: CameraBeautySettings {
        switch self {
        case .natural:
            CameraBeautySettings(
                captureMode: .beauty,
                smoothing: 0.34,
                whitening: 0.16,
                brightness: 0.05,
                warmth: 0.10,
                contrast: 0.06,
                clarity: 0.10,
                faceSlimming: 0.10,
                jawline: 0.06,
                eyeEnlarge: 0.06,
                noseWidth: 0.08,
                lipFullness: 0.06,
                nasolabialSoftening: 0.18,
                browEyeDistance: 0.02,
                chinLength: 0.0,
                sharpen: 0.08,
                whitenTeeth: 0.12,
                removePouch: 0.22,
                faceNarrow: 0.06,
                cheekbone: 0.06,
                foreheadAdjust: 0.0,
                shrinkHead: 0.04,
                removeTearTrough: 0.28,
                removeForeheadLines: 0.12,
                brightenEyes: 0.22,
                rosy: 0.12,
                evenSkin: 0.16,
                vFace: 0.08,
                templeFullness: 0.06,
                noseBridge: 0.08,
                mouthSmile: 0.06,
                tintAdjust: 0.0,
                saturationAdjust: 0.0,
                filter: .clear,
                filterIntensity: 0.28,
                styleMakeup: .bareFace,
                styleColorIntensity: 0.18,
                styleMakeupIntensity: 0.20,
                engineMode: .automatic
            )
        case .cameraReady:
            CameraBeautySettings(
                captureMode: .beauty,
                smoothing: 0.64,
                whitening: 0.38,
                brightness: 0.10,
                warmth: 0.16,
                contrast: 0.12,
                clarity: 0.18,
                faceSlimming: 0.40,
                jawline: 0.30,
                eyeEnlarge: 0.28,
                noseWidth: 0.26,
                lipFullness: 0.20,
                nasolabialSoftening: 0.44,
                browEyeDistance: 0.06,
                chinLength: 0.0,
                sharpen: 0.14,
                whitenTeeth: 0.36,
                removePouch: 0.46,
                faceNarrow: 0.24,
                cheekbone: 0.28,
                foreheadAdjust: 0.04,
                shrinkHead: 0.18,
                removeTearTrough: 0.56,
                removeForeheadLines: 0.28,
                brightenEyes: 0.42,
                rosy: 0.24,
                evenSkin: 0.32,
                vFace: 0.28,
                templeFullness: 0.18,
                noseBridge: 0.26,
                innerEyeCorner: 0.14,
                mouthShrink: 0.12,
                mouthSmile: 0.18,
                philtrumShorten: 0.12,
                tintAdjust: 0.0,
                saturationAdjust: 0.0,
                filter: .porcelain,
                filterIntensity: 0.45,
                styleMakeup: .korean,
                styleColorIntensity: 0.36,
                styleMakeupIntensity: 0.46,
                engineMode: .automatic
            )
        case .custom:
            CameraBeautySettings(captureMode: .beauty)
        }
    }
}

/// Persists each user's pre-recording two-mode filter recipes ("自然模式" & "夸张模式")
/// across launches so switching modes or starting any new recording immediately
/// restores the user's personalized setup.
public struct CameraBeautyProfileStore: Sendable {
    public enum ModeSlot: String, Codable, CaseIterable, Identifiable, Sendable {
        case natural
        case cameraReady

        public var id: String { rawValue }

        public var preset: CameraBeautyPreset {
            switch self {
            case .natural: .natural
            case .cameraReady: .cameraReady
            }
        }

        public var label: String { preset.label }
        public var detail: String { preset.detail }
        public var factoryDefault: CameraBeautySettings { preset.settings }
    }

    private static let activeSlotKey = "recording.camera-beauty.active-slot"
    private static let naturalSlotKey = "recording.camera-beauty.slot.natural"
    private static let cameraReadySlotKey = "recording.camera-beauty.slot.camera-ready"

    public static func activeSlot(in defaults: UserDefaults = .standard) -> ModeSlot {
        guard let raw = defaults.string(forKey: activeSlotKey),
              let slot = ModeSlot(rawValue: raw) else {
            return .natural
        }
        return slot
    }

    public static func setActiveSlot(_ slot: ModeSlot, in defaults: UserDefaults = .standard) {
        defaults.set(slot.rawValue, forKey: activeSlotKey)
    }

    public static func savedSettings(for slot: ModeSlot, in defaults: UserDefaults = .standard) -> CameraBeautySettings {
        let key = storageKey(for: slot)
        if let data = defaults.data(forKey: key),
           var decoded = try? JSONDecoder().decode(CameraBeautySettings.self, from: data) {
            if let rawDict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               rawDict["removeTearTrough"] == nil {
                let upgradedDefault = slot.factoryDefault
                decoded.removeTearTrough = upgradedDefault.removeTearTrough
                decoded.brightenEyes = upgradedDefault.brightenEyes
                decoded.rosy = upgradedDefault.rosy
                decoded.evenSkin = upgradedDefault.evenSkin
            }
            return decoded.withCaptureMode(.beauty)
        }
        return slot.factoryDefault
    }

    public static func save(_ settings: CameraBeautySettings, for slot: ModeSlot, in defaults: UserDefaults = .standard) {
        let normalized = settings.withCaptureMode(.beauty)
        if let data = try? JSONEncoder().encode(normalized) {
            defaults.set(data, forKey: storageKey(for: slot))
        }
    }

    @discardableResult
    public static func resetSlotToDefault(_ slot: ModeSlot, in defaults: UserDefaults = .standard) -> CameraBeautySettings {
        defaults.removeObject(forKey: storageKey(for: slot))
        return slot.factoryDefault
    }

    public static func isCustomized(_ slot: ModeSlot, in defaults: UserDefaults = .standard) -> Bool {
        savedSettings(for: slot, in: defaults) != slot.factoryDefault
    }

    private static func storageKey(for slot: ModeSlot) -> String {
        switch slot {
        case .natural: naturalSlotKey
        case .cameraReady: cameraReadySlotKey
        }
    }
}

public struct CameraBeautySettings: Codable, Equatable, Sendable {
    // Skin & core tone (0...1)
    public var smoothing: Double { didSet { smoothing = Self.strength(smoothing) } }
    public var whitening: Double { didSet { whitening = Self.strength(whitening) } }
    public var brightness: Double { didSet { brightness = Self.strength(brightness) } }
    public var warmth: Double { didSet { warmth = Self.strength(warmth) } }
    public var contrast: Double { didSet { contrast = Self.strength(contrast) } }
    public var clarity: Double { didSet { clarity = Self.strength(clarity) } }
    public var sharpen: Double { didSet { sharpen = Self.strength(sharpen) } }
    public var whitenTeeth: Double { didSet { whitenTeeth = Self.strength(whitenTeeth) } }
    public var removePouch: Double { didSet { removePouch = Self.strength(removePouch) } }
    public var removeTearTrough: Double { didSet { removeTearTrough = Self.strength(removeTearTrough) } }
    public var removeForeheadLines: Double { didSet { removeForeheadLines = Self.strength(removeForeheadLines) } }
    public var brightenEyes: Double { didSet { brightenEyes = Self.strength(brightenEyes) } }
    public var rosy: Double { didSet { rosy = Self.strength(rosy) } }
    public var evenSkin: Double { didSet { evenSkin = Self.strength(evenSkin) } }

    // Face reshape & Five senses (0...1, except signed adjustments in -1...1)
    public var faceSlimming: Double { didSet { faceSlimming = Self.strength(faceSlimming) } }
    public var vFace: Double { didSet { vFace = Self.strength(vFace) } }
    public var faceNarrow: Double { didSet { faceNarrow = Self.strength(faceNarrow) } }
    public var cheekbone: Double { didSet { cheekbone = Self.strength(cheekbone) } }
    public var jawline: Double { didSet { jawline = Self.strength(jawline) } }
    public var templeFullness: Double { didSet { templeFullness = Self.strength(templeFullness) } }
    public var eyeEnlarge: Double { didSet { eyeEnlarge = Self.strength(eyeEnlarge) } }
    public var innerEyeCorner: Double { didSet { innerEyeCorner = Self.strength(innerEyeCorner) } }
    public var eyeDistanceAdjust: Double { didSet { eyeDistanceAdjust = Self.bipolar(eyeDistanceAdjust) } }
    public var eyeAngleAdjust: Double { didSet { eyeAngleAdjust = Self.bipolar(eyeAngleAdjust) } }
    public var noseWidth: Double { didSet { noseWidth = Self.strength(noseWidth) } }
    public var noseBridge: Double { didSet { noseBridge = Self.strength(noseBridge) } }
    public var noseLengthAdjust: Double { didSet { noseLengthAdjust = Self.bipolar(noseLengthAdjust) } }
    public var lipFullness: Double { didSet { lipFullness = Self.strength(lipFullness) } }
    public var mouthShrink: Double { didSet { mouthShrink = Self.strength(mouthShrink) } }
    public var mouthSmile: Double { didSet { mouthSmile = Self.strength(mouthSmile) } }
    public var philtrumShorten: Double { didSet { philtrumShorten = Self.strength(philtrumShorten) } }
    public var nasolabialSoftening: Double { didSet { nasolabialSoftening = Self.strength(nasolabialSoftening) } }
    public var browEyeDistance: Double { didSet { browEyeDistance = Self.strength(browEyeDistance) } }
    public var chinLength: Double { didSet { chinLength = Self.strength(chinLength) } }
    public var chinLengthAdjust: Double { didSet { chinLengthAdjust = Self.bipolar(chinLengthAdjust) } }
    public var foreheadAdjust: Double { didSet { foreheadAdjust = Self.bipolar(foreheadAdjust) } }
    public var shrinkHead: Double { didSet { shrinkHead = Self.strength(shrinkHead) } }

    // Fine color adjustments (-1...1, 0 = neutral)
    public var tintAdjust: Double { didSet { tintAdjust = Self.bipolar(tintAdjust) } }
    public var saturationAdjust: Double { didSet { saturationAdjust = Self.bipolar(saturationAdjust) } }

    // Filter & Style Makeup
    public var filter: CameraBeautyFilter
    public var filterIntensity: Double { didSet { filterIntensity = Self.strength(filterIntensity) } }
    public var styleMakeup: CameraBeautyStyleMakeup
    public var styleColorIntensity: Double { didSet { styleColorIntensity = Self.strength(styleColorIntensity) } }
    public var styleMakeupIntensity: Double { didSet { styleMakeupIntensity = Self.strength(styleMakeupIntensity) } }
    public var customLookJSONPath: String?

    // Virtual Background & Fun Effects
    public var backgroundMode: CameraBeautyBackgroundMode
    public var backgroundImagePath: String?
    public var avatar: CameraBeautyAvatar
    public var accessoryHead: CameraBeautyHeadAccessory
    public var accessoryEyes: CameraBeautyEyeAccessory
    public var accessoryEars: CameraBeautyEarAccessory
    public var accessoryNeck: CameraBeautyNeckAccessory
    public var accessoryMouth: CameraBeautyMouthAccessory

    // Engine & Lifecycle metadata
    public var engineMode: CameraBeautyEngineMode
    public var captureMode: CameraBeautyCaptureMode
    /// Marks that the recorded camera media file already had real-time beauty rendered into its frames,
    /// preventing Editor playback and MP4 export from applying beauty a second time unless overridden.
    public var bakedDuringCapture: Bool

    public var hasActiveParameters: Bool {
        let positiveControls = [
            smoothing, whitening, brightness, warmth, contrast, clarity,
            sharpen, whitenTeeth, removePouch, removeTearTrough, removeForeheadLines,
            brightenEyes, rosy, evenSkin,
            faceSlimming, vFace, faceNarrow, cheekbone, jawline, templeFullness,
            eyeEnlarge, innerEyeCorner, noseWidth, noseBridge,
            lipFullness, mouthShrink, mouthSmile, philtrumShorten,
            nasolabialSoftening, browEyeDistance, chinLength, shrinkHead,
        ]
        if positiveControls.contains(where: { $0 > 0.0001 }) { return true }
        let signedControls = [
            foreheadAdjust, chinLengthAdjust, noseLengthAdjust,
            eyeDistanceAdjust, eyeAngleAdjust, tintAdjust, saturationAdjust,
        ]
        if signedControls.contains(where: { abs($0) > 0.001 }) {
            return true
        }
        if filter != .none && filterIntensity > 0.001 { return true }
        if (styleMakeup != .none || !(customLookJSONPath ?? "").isEmpty)
            && (styleColorIntensity > 0.001 || styleMakeupIntensity > 0.001) {
            return true
        }
        if backgroundMode != .none { return true }
        if avatar != .none { return true }
        if accessoryHead != .none || accessoryEyes != .none || accessoryEars != .none
            || accessoryNeck != .none || accessoryMouth != .none {
            return true
        }
        return false
    }

    public var isEnabled: Bool {
        captureMode == .beauty && hasActiveParameters
    }

    public var hasAccessories: Bool {
        accessoryHead != .none || accessoryEyes != .none || accessoryEars != .none
            || accessoryNeck != .none || accessoryMouth != .none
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
        chinLength: Double = 0,
        sharpen: Double = 0,
        whitenTeeth: Double = 0,
        removePouch: Double = 0,
        faceNarrow: Double = 0,
        cheekbone: Double = 0,
        foreheadAdjust: Double = 0,
        shrinkHead: Double = 0,
        removeTearTrough: Double = 0,
        removeForeheadLines: Double = 0,
        brightenEyes: Double = 0,
        rosy: Double = 0,
        evenSkin: Double = 0,
        vFace: Double = 0,
        templeFullness: Double = 0,
        chinLengthAdjust: Double = 0,
        noseBridge: Double = 0,
        noseLengthAdjust: Double = 0,
        innerEyeCorner: Double = 0,
        eyeDistanceAdjust: Double = 0,
        eyeAngleAdjust: Double = 0,
        mouthShrink: Double = 0,
        mouthSmile: Double = 0,
        philtrumShorten: Double = 0,
        tintAdjust: Double = 0,
        saturationAdjust: Double = 0,
        filter: CameraBeautyFilter = .none,
        filterIntensity: Double = 0,
        styleMakeup: CameraBeautyStyleMakeup = .none,
        styleColorIntensity: Double = 0,
        styleMakeupIntensity: Double = 0,
        customLookJSONPath: String? = nil,
        backgroundMode: CameraBeautyBackgroundMode = .none,
        backgroundImagePath: String? = nil,
        avatar: CameraBeautyAvatar = .none,
        accessoryHead: CameraBeautyHeadAccessory = .none,
        accessoryEyes: CameraBeautyEyeAccessory = .none,
        accessoryEars: CameraBeautyEarAccessory = .none,
        accessoryNeck: CameraBeautyNeckAccessory = .none,
        accessoryMouth: CameraBeautyMouthAccessory = .none,
        engineMode: CameraBeautyEngineMode = .automatic,
        bakedDuringCapture: Bool = false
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
        self.sharpen = Self.strength(sharpen)
        self.whitenTeeth = Self.strength(whitenTeeth)
        self.removePouch = Self.strength(removePouch)
        self.faceNarrow = Self.strength(faceNarrow)
        self.cheekbone = Self.strength(cheekbone)
        self.foreheadAdjust = Self.bipolar(foreheadAdjust)
        self.shrinkHead = Self.strength(shrinkHead)
        self.removeTearTrough = Self.strength(removeTearTrough)
        self.removeForeheadLines = Self.strength(removeForeheadLines)
        self.brightenEyes = Self.strength(brightenEyes)
        self.rosy = Self.strength(rosy)
        self.evenSkin = Self.strength(evenSkin)
        self.vFace = Self.strength(vFace)
        self.templeFullness = Self.strength(templeFullness)
        self.chinLengthAdjust = Self.bipolar(chinLengthAdjust)
        self.noseBridge = Self.strength(noseBridge)
        self.noseLengthAdjust = Self.bipolar(noseLengthAdjust)
        self.innerEyeCorner = Self.strength(innerEyeCorner)
        self.eyeDistanceAdjust = Self.bipolar(eyeDistanceAdjust)
        self.eyeAngleAdjust = Self.bipolar(eyeAngleAdjust)
        self.mouthShrink = Self.strength(mouthShrink)
        self.mouthSmile = Self.strength(mouthSmile)
        self.philtrumShorten = Self.strength(philtrumShorten)
        self.tintAdjust = Self.bipolar(tintAdjust)
        self.saturationAdjust = Self.bipolar(saturationAdjust)
        self.filter = filter
        self.filterIntensity = Self.strength(filterIntensity)
        self.styleMakeup = styleMakeup
        self.styleColorIntensity = Self.strength(styleColorIntensity)
        self.styleMakeupIntensity = Self.strength(styleMakeupIntensity)
        self.customLookJSONPath = customLookJSONPath
        self.backgroundMode = backgroundMode
        self.backgroundImagePath = backgroundImagePath
        self.avatar = avatar
        self.accessoryHead = accessoryHead
        self.accessoryEyes = accessoryEyes
        self.accessoryEars = accessoryEars
        self.accessoryNeck = accessoryNeck
        self.accessoryMouth = accessoryMouth
        self.engineMode = engineMode
        self.bakedDuringCapture = bakedDuringCapture
    }

    private enum CodingKeys: String, CodingKey {
        case smoothing, whitening, brightness, warmth, contrast, clarity
        case faceSlimming, jawline, eyeEnlarge, noseWidth, lipFullness, nasolabialSoftening
        case browEyeDistance, chinLength
        case sharpen, whitenTeeth, removePouch, faceNarrow, cheekbone, foreheadAdjust, shrinkHead
        case removeTearTrough, removeForeheadLines, brightenEyes, rosy, evenSkin
        case vFace, templeFullness, chinLengthAdjust
        case noseBridge, noseLengthAdjust, innerEyeCorner, eyeDistanceAdjust, eyeAngleAdjust
        case mouthShrink, mouthSmile, philtrumShorten
        case tintAdjust, saturationAdjust
        case filter, filterIntensity, styleMakeup, styleColorIntensity, styleMakeupIntensity, customLookJSONPath
        case backgroundMode, backgroundImagePath
        case avatar, accessoryHead, accessoryEyes, accessoryEars, accessoryNeck, accessoryMouth
        case engineMode, captureMode, bakedDuringCapture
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
        let sharpen = try c.decodeIfPresent(Double.self, forKey: .sharpen) ?? 0
        let whitenTeeth = try c.decodeIfPresent(Double.self, forKey: .whitenTeeth) ?? 0
        let removePouch = try c.decodeIfPresent(Double.self, forKey: .removePouch) ?? 0
        let faceNarrow = try c.decodeIfPresent(Double.self, forKey: .faceNarrow) ?? 0
        let cheekbone = try c.decodeIfPresent(Double.self, forKey: .cheekbone) ?? 0
        let foreheadAdjust = try c.decodeIfPresent(Double.self, forKey: .foreheadAdjust) ?? 0
        let shrinkHead = try c.decodeIfPresent(Double.self, forKey: .shrinkHead) ?? 0
        let removeTearTrough = try c.decodeIfPresent(Double.self, forKey: .removeTearTrough) ?? 0
        let removeForeheadLines = try c.decodeIfPresent(Double.self, forKey: .removeForeheadLines) ?? 0
        let brightenEyes = try c.decodeIfPresent(Double.self, forKey: .brightenEyes) ?? 0
        let rosy = try c.decodeIfPresent(Double.self, forKey: .rosy) ?? 0
        let evenSkin = try c.decodeIfPresent(Double.self, forKey: .evenSkin) ?? 0
        let vFace = try c.decodeIfPresent(Double.self, forKey: .vFace) ?? 0
        let templeFullness = try c.decodeIfPresent(Double.self, forKey: .templeFullness) ?? 0
        let chinLengthAdjust = try c.decodeIfPresent(Double.self, forKey: .chinLengthAdjust) ?? 0
        let noseBridge = try c.decodeIfPresent(Double.self, forKey: .noseBridge) ?? 0
        let noseLengthAdjust = try c.decodeIfPresent(Double.self, forKey: .noseLengthAdjust) ?? 0
        let innerEyeCorner = try c.decodeIfPresent(Double.self, forKey: .innerEyeCorner) ?? 0
        let eyeDistanceAdjust = try c.decodeIfPresent(Double.self, forKey: .eyeDistanceAdjust) ?? 0
        let eyeAngleAdjust = try c.decodeIfPresent(Double.self, forKey: .eyeAngleAdjust) ?? 0
        let mouthShrink = try c.decodeIfPresent(Double.self, forKey: .mouthShrink) ?? 0
        let mouthSmile = try c.decodeIfPresent(Double.self, forKey: .mouthSmile) ?? 0
        let philtrumShorten = try c.decodeIfPresent(Double.self, forKey: .philtrumShorten) ?? 0
        let tintAdjust = try c.decodeIfPresent(Double.self, forKey: .tintAdjust) ?? 0
        let saturationAdjust = try c.decodeIfPresent(Double.self, forKey: .saturationAdjust) ?? 0
        let filter = try c.decodeIfPresent(CameraBeautyFilter.self, forKey: .filter) ?? .none
        let filterIntensity = try c.decodeIfPresent(Double.self, forKey: .filterIntensity) ?? 0
        let styleMakeup = try c.decodeIfPresent(CameraBeautyStyleMakeup.self, forKey: .styleMakeup) ?? .none
        let styleColorIntensity = try c.decodeIfPresent(Double.self, forKey: .styleColorIntensity) ?? 0
        let styleMakeupIntensity = try c.decodeIfPresent(Double.self, forKey: .styleMakeupIntensity) ?? 0
        let customLookJSONPath = try c.decodeIfPresent(String.self, forKey: .customLookJSONPath)
        let backgroundMode = try c.decodeIfPresent(CameraBeautyBackgroundMode.self, forKey: .backgroundMode) ?? .none
        let backgroundImagePath = try c.decodeIfPresent(String.self, forKey: .backgroundImagePath)
        let avatar = try c.decodeIfPresent(CameraBeautyAvatar.self, forKey: .avatar) ?? .none
        let accessoryHead = try c.decodeIfPresent(CameraBeautyHeadAccessory.self, forKey: .accessoryHead) ?? .none
        let accessoryEyes = try c.decodeIfPresent(CameraBeautyEyeAccessory.self, forKey: .accessoryEyes) ?? .none
        let accessoryEars = try c.decodeIfPresent(CameraBeautyEarAccessory.self, forKey: .accessoryEars) ?? .none
        let accessoryNeck = try c.decodeIfPresent(CameraBeautyNeckAccessory.self, forKey: .accessoryNeck) ?? .none
        let accessoryMouth = try c.decodeIfPresent(CameraBeautyMouthAccessory.self, forKey: .accessoryMouth) ?? .none
        let engineMode = try c.decodeIfPresent(CameraBeautyEngineMode.self, forKey: .engineMode) ?? .automatic
        let bakedDuringCapture = try c.decodeIfPresent(Bool.self, forKey: .bakedDuringCapture) ?? false

        var candidate = Self(
            captureMode: .beauty,
            smoothing: smoothing, whitening: whitening,
            brightness: brightness, warmth: warmth, contrast: contrast, clarity: clarity,
            faceSlimming: faceSlimming, jawline: jawline, eyeEnlarge: eyeEnlarge,
            noseWidth: noseWidth, lipFullness: lipFullness,
            nasolabialSoftening: nasolabialSoftening, browEyeDistance: browEyeDistance,
            chinLength: chinLength,
            sharpen: sharpen, whitenTeeth: whitenTeeth, removePouch: removePouch,
            faceNarrow: faceNarrow, cheekbone: cheekbone, foreheadAdjust: foreheadAdjust,
            shrinkHead: shrinkHead,
            removeTearTrough: removeTearTrough, removeForeheadLines: removeForeheadLines,
            brightenEyes: brightenEyes, rosy: rosy, evenSkin: evenSkin,
            vFace: vFace, templeFullness: templeFullness, chinLengthAdjust: chinLengthAdjust,
            noseBridge: noseBridge, noseLengthAdjust: noseLengthAdjust,
            innerEyeCorner: innerEyeCorner, eyeDistanceAdjust: eyeDistanceAdjust,
            eyeAngleAdjust: eyeAngleAdjust,
            mouthShrink: mouthShrink, mouthSmile: mouthSmile, philtrumShorten: philtrumShorten,
            tintAdjust: tintAdjust, saturationAdjust: saturationAdjust,
            filter: filter, filterIntensity: filterIntensity,
            styleMakeup: styleMakeup, styleColorIntensity: styleColorIntensity,
            styleMakeupIntensity: styleMakeupIntensity, customLookJSONPath: customLookJSONPath,
            backgroundMode: backgroundMode, backgroundImagePath: backgroundImagePath,
            avatar: avatar, accessoryHead: accessoryHead, accessoryEyes: accessoryEyes,
            accessoryEars: accessoryEars, accessoryNeck: accessoryNeck, accessoryMouth: accessoryMouth,
            engineMode: engineMode, bakedDuringCapture: bakedDuringCapture
        )
        let explicitMode = try c.decodeIfPresent(CameraBeautyCaptureMode.self, forKey: .captureMode)
        candidate.captureMode = explicitMode ?? (candidate.hasActiveParameters ? .beauty : .original)
        self = candidate
    }

    public func withCaptureMode(_ mode: CameraBeautyCaptureMode) -> Self {
        var copy = self
        copy.captureMode = mode
        return copy
    }

    public func withBakedDuringCapture(_ baked: Bool) -> Self {
        var copy = self
        copy.bakedDuringCapture = baked
        return copy
    }

    public func matches(_ preset: CameraBeautyPreset) -> Bool {
        guard preset != .custom else { return false }
        var lhs = self
        var rhs = preset.settings
        lhs.bakedDuringCapture = false
        rhs.bakedDuringCapture = false
        lhs.engineMode = rhs.engineMode
        return lhs == rhs
    }

    private static func strength(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }

    private static func bipolar(_ value: Double) -> Double {
        value.isFinite ? min(max(value, -1), 1) : 0
    }
}
