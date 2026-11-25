import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import LuminaBeautyBridge
import RecorderCore

enum LuminaResourceLocator {
    struct Resources: Sendable {
        let onnxRuntimeLibraryURL: URL
        let modelsDirectoryURL: URL
        let looksDirectoryURL: URL
    }

    static func resolve() -> Resources? {
        let fm = FileManager.default
        let mainBundleURL = Bundle.main.bundleURL

        // Packaged .app runtime: strictly load from inside SREC.app bundle only.
        if mainBundleURL.pathExtension == "app" {
            guard let frameworksURL = Bundle.main.privateFrameworksURL,
                  let resourceURL = Bundle.main.resourceURL else {
                return nil
            }
            let dylib = frameworksURL.appendingPathComponent("libonnxruntime.1.dylib")
            let luminaRoot = resourceURL.appendingPathComponent("LuminaBeauty", isDirectory: true)
            let models = luminaRoot.appendingPathComponent("models", isDirectory: true)
            let looks = luminaRoot.appendingPathComponent("looks", isDirectory: true)
            guard fm.fileExists(atPath: dylib.path),
                  fm.fileExists(atPath: models.appendingPathComponent("face_detector.onnx").path),
                  fm.fileExists(atPath: models.appendingPathComponent("face_landmarks.onnx").path) else {
                return nil
            }
            return Resources(
                onnxRuntimeLibraryURL: dylib,
                modelsDirectoryURL: models,
                looksDirectoryURL: looks
            )
        }

        // SwiftPM test / CLI environment: resolve repo Resources/LuminaBeauty.
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let luminaRoot = sourceRoot.appendingPathComponent("Resources/LuminaBeauty", isDirectory: true)
        let dylib = luminaRoot.appendingPathComponent("lib/libonnxruntime.1.dylib")
        let models = luminaRoot.appendingPathComponent("models", isDirectory: true)
        let looks = luminaRoot.appendingPathComponent("looks", isDirectory: true)
        guard fm.fileExists(atPath: dylib.path),
              fm.fileExists(atPath: models.appendingPathComponent("face_detector.onnx").path),
              fm.fileExists(atPath: models.appendingPathComponent("face_landmarks.onnx").path) else {
            return nil
        }
        return Resources(
            onnxRuntimeLibraryURL: dylib,
            modelsDirectoryURL: models,
            looksDirectoryURL: looks
        )
    }

    static var isAvailable: Bool {
        resolve() != nil
    }
}

/// Pins all `lumina_engine` lifecycle and frame-processing calls onto one single
/// dedicated OS thread (`pthread_t`), satisfying Lumina's OpenGL/CGL thread contract.
private final class LuminaDedicatedThread: @unchecked Sendable {
    private let condition = NSCondition()
    private var tasks: [() -> Void] = []
    private var started = false
    private var stopped = false
    private var exited = false
    private var workerThread: Thread?
    private(set) var workerThreadID: UInt64 = 0

    init(name: String) {
        let thread = Thread { [weak self] in
            guard let self else { return }
            var tid: UInt64 = 0
            pthread_threadid_np(nil, &tid)
            self.condition.lock()
            self.workerThreadID = tid
            self.started = true
            self.condition.broadcast()
            self.condition.unlock()
            self.runLoop()
        }
        thread.name = name
        thread.qualityOfService = .userInteractive
        self.workerThread = thread
        thread.start()

        condition.lock()
        while !started {
            condition.wait()
        }
        condition.unlock()
    }

    private final class SyncBox<T>: @unchecked Sendable {
        let condition = NSCondition()
        var finished = false
        var value: T?
    }

    func performSync<T>(_ work: @escaping () -> T) -> T {
        var tid: UInt64 = 0
        pthread_threadid_np(nil, &tid)
        if tid != 0 && tid == workerThreadID {
            return work()
        }
        let box = SyncBox<T>()
        condition.lock()
        tasks.append {
            let output = work()
            box.condition.lock()
            box.value = output
            box.finished = true
            box.condition.signal()
            box.condition.unlock()
        }
        condition.signal()
        condition.unlock()

        box.condition.lock()
        while !box.finished {
            box.condition.wait()
        }
        let output = box.value!
        box.condition.unlock()
        return output
    }

    func shutdown(teardown: @escaping () -> Void) {
        condition.lock()
        let alreadyStopped = stopped
        if !alreadyStopped {
            tasks.append {
                teardown()
            }
            stopped = true
            condition.broadcast()
        }
        while !exited {
            condition.wait()
        }
        workerThread = nil
        condition.unlock()
    }

    private func runLoop() {
        while true {
            condition.lock()
            while tasks.isEmpty && !stopped {
                condition.wait()
            }
            if tasks.isEmpty && stopped {
                exited = true
                condition.broadcast()
                condition.unlock()
                return
            }
            let task = tasks.removeFirst()
            condition.unlock()
            autoreleasepool {
                task()
            }
        }
    }
}

/// Independent per-surface Lumina session (Preview, Recording, and Offline A/B
/// each own their own `LuminaBeautySession` and never share a `lumina_engine`).
final class LuminaBeautySession: @unchecked Sendable {
    struct FrameOutput: @unchecked Sendable {
        let sampleBuffer: CMSampleBuffer
        let pixelBuffer: CVPixelBuffer
        let faceCount: Int
        let neededFace: Bool
        let detectMilliseconds: Double
        let renderMilliseconds: Double
        let totalMilliseconds: Double
        let threadID: UInt64
    }

    private let thread: LuminaDedicatedThread
    private let lock = NSLock()
    private var engine: OpaquePointer?
    private var initAttempted = false
    private var initFailedReason: String?
    private var consecutiveProcessFailures = 0
    private var appliedSettings: CameraBeautySettings?
    private var appliedLookPath: String?
    private var appliedBackgroundPath: String?
    private var pool: CVPixelBufferPool?
    private var poolWidth = 0
    private var poolHeight = 0
    private var poolFormat: OSType = 0
    private var lastPTS: TimeInterval?

    init(label: String) {
        self.thread = LuminaDedicatedThread(name: label)
    }

    deinit {
        let currentEngine = engine
        engine = nil
        thread.shutdown {
            if let currentEngine {
                lumina_destroy(currentEngine)
            }
        }
    }

    var isAvailable: Bool {
        lock.lock()
        let failed = initFailedReason != nil
        lock.unlock()
        return LuminaResourceLocator.isAvailable && !failed
    }

    var failureReason: String? {
        lock.lock()
        defer { lock.unlock() }
        return initFailedReason
    }

    func reset() {
        thread.performSync {
            self.pool = nil
            self.poolWidth = 0
            self.poolHeight = 0
            self.poolFormat = 0
            self.lastPTS = nil
            self.consecutiveProcessFailures = 0
            if self.engine != nil {
                self.lock.lock()
                self.initFailedReason = nil
                self.lock.unlock()
            }
            if let engine = self.engine {
                lumina_reset_tracking(engine)
            }
        }
    }

    func process(_ sample: CMSampleBuffer, settings: CameraBeautySettings) -> FrameOutput? {
        guard settings.isEnabled,
              let srcBuffer = CMSampleBufferGetImageBuffer(sample) else {
            return nil
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        return thread.performSync { () -> FrameOutput? in
            guard let engine = self.ensureEngineOnWorkerThread() else {
                return nil
            }
            if let last = self.lastPTS, (!pts.isFinite || pts < last - 0.001 || pts - last > 0.5) {
                lumina_reset_tracking(engine)
            }
            self.lastPTS = pts

            self.syncParametersOnWorkerThread(engine: engine, settings: settings)

            let width = CVPixelBufferGetWidth(srcBuffer) & ~1
            let height = CVPixelBufferGetHeight(srcBuffer) & ~1
            let format = CVPixelBufferGetPixelFormatType(srcBuffer)
            guard let dstBuffer = self.dequeueOutputBuffer(width: width, height: height, format: format) else {
                return nil
            }

            var stats = LuminaBridgeFrameStats()
            let ok = lumina_bridge_process_pixel_buffer(engine, srcBuffer, dstBuffer, &stats)
            guard ok != 0, stats.succeeded != 0 else {
                self.consecutiveProcessFailures += 1
                if self.consecutiveProcessFailures >= 3 {
                    self.lock.lock()
                    self.initFailedReason = "Lumina GPU 连续渲染失败，已自动回退原生路径"
                    self.lock.unlock()
                }
                return nil
            }
            self.consecutiveProcessFailures = 0

            guard let outputSample = Self.wrapSample(dstBuffer, timingFrom: sample) else {
                return nil
            }
            return FrameOutput(
                sampleBuffer: outputSample,
                pixelBuffer: dstBuffer,
                faceCount: Int(stats.face_count),
                neededFace: stats.needed_face != 0,
                detectMilliseconds: stats.detect_ms,
                renderMilliseconds: stats.render_ms,
                totalMilliseconds: stats.total_ms,
                threadID: self.thread.workerThreadID
            )
        }
    }

    private func ensureEngineOnWorkerThread() -> OpaquePointer? {
        if let engine {
            return engine
        }
        if initAttempted {
            return nil
        }
        initAttempted = true
        guard let resources = LuminaResourceLocator.resolve() else {
            lock.lock()
            initFailedReason = "未找到随包 Lumina 模型或 ONNX Runtime"
            lock.unlock()
            return nil
        }
        resources.onnxRuntimeLibraryURL.path.withCString { cPath in
            lumina_set_onnxruntime_path(cPath)
        }
        let created = resources.modelsDirectoryURL.path.withCString { modelPath in
            lumina_create(modelPath)
        }
        guard let created, lumina_is_detector_ready(created) != 0 else {
            if let created {
                lumina_destroy(created)
            }
            lock.lock()
            initFailedReason = "Lumina 人脸关键点模型初始化失败"
            lock.unlock()
            return nil
        }
        engine = created
        return created
    }

    private func syncParametersOnWorkerThread(engine: OpaquePointer, settings: CameraBeautySettings) {
        if appliedSettings == settings {
            return
        }
        appliedSettings = settings

        // 1. Skin & Facial Line Retouching
        lumina_set_param(engine, LUMINA_SMOOTH, Float(settings.smoothing))
        lumina_set_param(engine, LUMINA_WHITEN, Float(settings.whitening))
        lumina_set_param(engine, LUMINA_ROSY, Float(settings.rosy))
        lumina_set_param(engine, LUMINA_EVEN_SKIN, Float(settings.evenSkin))
        lumina_set_param(engine, LUMINA_SHARPEN, Float(settings.sharpen))
        lumina_set_param(engine, LUMINA_CLARITY, Float(settings.clarity))
        lumina_set_param(engine, LUMINA_WHITEN_TEETH, Float(settings.whitenTeeth))
        lumina_set_param(engine, LUMINA_REMOVE_POUCH, Float(settings.removePouch))
        lumina_set_param(engine, LUMINA_REMOVE_TEAR_TROUGH, Float(settings.removeTearTrough))
        lumina_set_param(engine, LUMINA_REMOVE_SMILE_FOLDS, Float(settings.nasolabialSoftening))
        lumina_set_param(engine, LUMINA_REMOVE_FOREHEAD_LINES, Float(settings.removeForeheadLines))
        lumina_set_param(engine, LUMINA_BRIGHTEN_EYES, Float(settings.brightenEyes))

        // 2. Contour & Five Senses (Jianying / CapCut pro retouching)
        lumina_set_param(engine, LUMINA_FACE_SLIM, Float(settings.faceSlimming))
        lumina_set_param(engine, LUMINA_V_FACE, Float(settings.vFace))
        lumina_set_param(engine, LUMINA_FACE_NARROW, Float(settings.faceNarrow))
        lumina_set_param(engine, LUMINA_CHEEKBONE, Float(settings.cheekbone))
        lumina_set_param(engine, LUMINA_JAW, Float(settings.jawline))
        lumina_set_param(engine, LUMINA_TEMPLE, Float(settings.templeFullness))
        lumina_set_param(engine, LUMINA_SHRINK_HEAD, Float(settings.shrinkHead))

        let chinDelta = abs(settings.chinLengthAdjust) > 0.001 ? settings.chinLengthAdjust : settings.chinLength * 0.5
        let chinParam = max(0.0, min(1.0, 0.5 + chinDelta * 0.5))
        lumina_set_param(engine, LUMINA_CHIN_LENGTH, Float(chinParam))

        let foreheadDelta = abs(settings.foreheadAdjust) > 0.001 ? settings.foreheadAdjust : settings.browEyeDistance * 0.5
        let foreheadParam = max(0.0, min(1.0, 0.5 + foreheadDelta * 0.5))
        lumina_set_param(engine, LUMINA_FOREHEAD, Float(foreheadParam))

        // Nose: 0.5 = unchanged, >0.5 = slimmer/smaller nose wings (dragging slider right shrinks nose!)
        let noseParam = max(0.0, min(1.0, 0.5 + settings.noseWidth * 0.5))
        lumina_set_param(engine, LUMINA_NOSE, Float(noseParam))
        lumina_set_param(engine, LUMINA_NOSE_BRIDGE, Float(settings.noseBridge))
        let noseLenParam = max(0.0, min(1.0, 0.5 + settings.noseLengthAdjust * 0.5))
        lumina_set_param(engine, LUMINA_NOSE_LENGTH, Float(noseLenParam))

        // Eyes
        lumina_set_param(engine, LUMINA_EYE_SIZE, Float(settings.eyeEnlarge))
        lumina_set_param(engine, LUMINA_INNER_EYE_CORNER, Float(settings.innerEyeCorner))
        let eyeDistParam = max(0.0, min(1.0, 0.5 + settings.eyeDistanceAdjust * 0.5))
        lumina_set_param(engine, LUMINA_EYE_DISTANCE, Float(eyeDistParam))
        let eyeAngleParam = max(0.0, min(1.0, 0.5 + settings.eyeAngleAdjust * 0.5))
        lumina_set_param(engine, LUMINA_EYE_ANGLE, Float(eyeAngleParam))

        // Lips & Philtrum
        lumina_set_param(engine, LUMINA_MOUTH_SHRINK, Float(settings.mouthShrink))
        lumina_set_param(engine, LUMINA_LIP_PLUMP, Float(settings.lipFullness))
        lumina_set_param(engine, LUMINA_MOUTH_SMILE, Float(settings.mouthSmile))
        lumina_set_param(engine, LUMINA_PHILTRUM_SHORTEN, Float(settings.philtrumShorten))

        // 3. Picture Quality (0.5 = unchanged)
        let tempParam = max(0.0, min(1.0, 0.5 + settings.warmth * 0.35))
        let tintParam = max(0.0, min(1.0, 0.5 + settings.tintAdjust * 0.5))
        let satParam = max(0.0, min(1.0, 0.5 + settings.saturationAdjust * 0.5))
        let brightParam = max(0.0, min(1.0, 0.5 + settings.brightness * 0.35))
        let contrastParam = max(0.0, min(1.0, 0.5 + settings.contrast * 0.35))
        lumina_set_param(engine, LUMINA_TEMPERATURE, Float(tempParam))
        lumina_set_param(engine, LUMINA_TINT, Float(tintParam))
        lumina_set_param(engine, LUMINA_SATURATION, Float(satParam))
        lumina_set_param(engine, LUMINA_BRIGHTNESS, Float(brightParam))
        lumina_set_param(engine, LUMINA_CONTRAST, Float(contrastParam))

        // 4. Color Filter & Style Makeup
        lumina_set_param(engine, LUMINA_FILTER, Float(settings.filter.rawValue))
        lumina_set_param(engine, LUMINA_FILTER_INTENSITY, Float(settings.filter == .none ? 0 : settings.filterIntensity))
        lumina_set_param(engine, LUMINA_STYLE, Float(settings.styleMakeup.rawValue))

        // Support lipFullness gently boosting makeup if no explicit style chosen
        let effectiveStyleColor = settings.styleColorIntensity
        let effectiveStyleMakeup = settings.styleMakeupIntensity
        lumina_set_param(engine, LUMINA_STYLE_COLOR, Float(effectiveStyleColor))
        lumina_set_param(engine, LUMINA_STYLE_MAKEUP, Float(effectiveStyleMakeup))

        let normalizedLookPath = (settings.customLookJSONPath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if appliedLookPath != normalizedLookPath {
            appliedLookPath = normalizedLookPath
            if normalizedLookPath.isEmpty {
                _ = lumina_set_look_file(engine, nil)
            } else {
                _ = normalizedLookPath.withCString { lumina_set_look_file(engine, $0) }
            }
        }

        // 5. Virtual Background
        let bgPath = (settings.backgroundImagePath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.backgroundMode == .image, !bgPath.isEmpty {
            if appliedBackgroundPath != bgPath {
                appliedBackgroundPath = bgPath
                _ = bgPath.withCString { lumina_set_background_image(engine, $0) }
            }
            lumina_set_param(engine, LUMINA_BACKGROUND, Float(LUMINA_BACKGROUND_IMAGE.rawValue))
        } else if settings.backgroundMode == .blur {
            lumina_set_param(engine, LUMINA_BACKGROUND, Float(LUMINA_BACKGROUND_BLUR.rawValue))
        } else {
            lumina_set_param(engine, LUMINA_BACKGROUND, Float(LUMINA_BACKGROUND_NONE.rawValue))
        }

        // 6. Avatar & 5 Accessory Slots
        lumina_set_param(engine, LUMINA_AVATAR, Float(settings.avatar.rawValue))
        lumina_set_param(engine, LUMINA_ACC_HEAD, Float(settings.accessoryHead.rawValue))
        lumina_set_param(engine, LUMINA_ACC_EYES, Float(settings.accessoryEyes.rawValue))
        lumina_set_param(engine, LUMINA_ACC_EARS, Float(settings.accessoryEars.rawValue))
        lumina_set_param(engine, LUMINA_ACC_NECK, Float(settings.accessoryNeck.rawValue))
        lumina_set_param(engine, LUMINA_ACC_MOUTH, Float(settings.accessoryMouth.rawValue))
    }

    private func dequeueOutputBuffer(width: Int, height: Int, format: OSType) -> CVPixelBuffer? {
        guard format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            || format == kCVPixelFormatType_32BGRA else {
            return nil
        }
        if pool == nil || poolWidth != width || poolHeight != height || poolFormat != format {
            pool = nil
            poolWidth = width
            poolHeight = height
            poolFormat = format
            let attrs: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            guard CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool) == kCVReturnSuccess else {
                return nil
            }
        }
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        let aux = [kCVPixelBufferPoolAllocationThresholdKey as String: 8] as CFDictionary
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, aux, &out) == kCVReturnSuccess else {
            return nil
        }
        return out
    }

    private static func wrapSample(_ imageBuffer: CVPixelBuffer, timingFrom sourceSample: CMSampleBuffer) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: nil,
            imageBuffer: imageBuffer,
            formatDescriptionOut: &format
        ) == noErr, let format else {
            return nil
        }
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sourceSample, at: 0, timingInfoOut: &timing) == noErr else {
            return nil
        }
        var output: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil,
            imageBuffer: imageBuffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &output
        ) == noErr else {
            return nil
        }
        return output
    }
}
