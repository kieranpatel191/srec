import AVFoundation
import CoreImage
import RecorderCore

/// Beauty never runs on the capture/writer queue. One pending sample replaces
/// older work; all live preview surfaces receive the same processed image.
final class CameraBeautyPreviewProcessor: @unchecked Sendable {
    private let sinks: [ImmediateCameraPreviewFrameSink]
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "local.srec.app.camera-beauty", qos: .userInteractive)
    private var settings: CameraBeautySettings
    private var comparingOriginal = false
    private var revision: UInt64 = 0
    private var pending: CMSampleBuffer?
    private var scheduled = false
    private lazy var profile = try? CoreImageFrameColorProfile(contract: .sdrDesktop)
    private lazy var context = profile?.makeContext(cacheIntermediates: false)
    private var pool: CVPixelBufferPool?
    private var poolSize = CGSize.zero
    private let analysisWorker: CameraBeautyAnalysisWorker
    private let visionWorker = CameraBeautyAnalysisWorker(provider: nil)
    private let luminaSession = LuminaBeautySession(label: "local.srec.lumina.preview")
    private var luminaSnapshot = CameraBeautyDiagnosticsSnapshot(provider: "Lumina Beauty · 478")
    private var diagnosticsHandler: (@Sendable (CameraBeautyDiagnosticsSnapshot) -> Void)?

    init(
        sinks: [ImmediateCameraPreviewFrameSink],
        settings: CameraBeautySettings,
        provider: CameraBeautyFaceProvider? = nil
    ) {
        self.sinks = sinks
        self.settings = settings
        self.analysisWorker = CameraBeautyAnalysisWorker(provider: provider)
    }

    func setDiagnosticsHandler(_ handler: (@Sendable (CameraBeautyDiagnosticsSnapshot) -> Void)?) {
        lock.lock()
        diagnosticsHandler = handler
        lock.unlock()
        analysisWorker.setDiagnosticsHandler(handler)
    }

    func diagnosticsSnapshot() -> CameraBeautyDiagnosticsSnapshot {
        lock.lock()
        let mode = settings.engineMode
        let luminaSnap = luminaSnapshot
        lock.unlock()
        if (mode == .automatic || mode == .lumina) && luminaSession.isAvailable {
            return luminaSnap
        }
        return mode == .vision ? visionWorker.currentSnapshot() : analysisWorker.currentSnapshot()
    }

    func setComparingOriginal(_ value: Bool) {
        lock.lock()
        comparingOriginal = value
        lock.unlock()
    }

    func setSettings(_ value: CameraBeautySettings) {
        lock.lock()
        let togglesProcessing = settings.isEnabled != value.isEnabled || settings.engineMode != value.engineMode
        settings = value
        if togglesProcessing {
            revision &+= 1
            pending = nil
            luminaSnapshot = CameraBeautyDiagnosticsSnapshot(provider: "Lumina Beauty · 478")
            analysisWorker.reset()
            visionWorker.reset()
        }
        lock.unlock()
        if togglesProcessing {
            queue.async { [weak self] in self?.luminaSession.reset() }
        }
    }

    func reset() {
        lock.lock()
        revision &+= 1
        pending = nil
        luminaSnapshot = CameraBeautyDiagnosticsSnapshot(provider: "Lumina Beauty · 478")
        analysisWorker.reset()
        visionWorker.reset()
        lock.unlock()
        queue.async { [weak self] in
            self?.pool = nil
            self?.luminaSession.reset()
        }
    }

    func enqueue(_ sample: CMSampleBuffer) {
        guard sinks.contains(where: \.isAttached) else { return }
        lock.lock()
        if !settings.isEnabled || comparingOriginal {
            sinks.forEach { $0.enqueue(sample) }
            lock.unlock()
            return
        }
        if scheduled {
            luminaSnapshot.replacedFrames += 1
        }
        pending = sample
        let shouldSchedule = !scheduled
        scheduled = true
        lock.unlock()
        if shouldSchedule { queue.async { [weak self] in self?.drain() } }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let sample = pending else {
                scheduled = false
                lock.unlock()
                return
            }
            pending = nil
            let settings = settings
            let revision = revision
            let compareRaw = comparingOriginal
            lock.unlock()

            autoreleasepool {
                if compareRaw || !settings.isEnabled {
                    lock.lock()
                    if self.revision == revision { sinks.forEach { $0.enqueue(sample) } }
                    lock.unlock()
                    return
                }

                // 1. Primary path: Standalone Lumina real-time engine (when automatic or explicit lumina).
                if (settings.engineMode == .automatic || settings.engineMode == .lumina),
                   luminaSession.isAvailable,
                   let luminaOut = luminaSession.process(sample, settings: settings) {
                    deliverLuminaOutput(luminaOut, rawSample: sample, settings: settings, revision: revision)
                    return
                }

                // 2. Native fallback path (MediaPipe or Vision + Core Image).
                let worker = settings.engineMode == .vision ? visionWorker : analysisWorker
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                worker.enqueue(sample, time: time)
                guard let source = CMSampleBufferGetImageBuffer(sample) else { return }
                let extent = CGRect(
                    x: 0,
                    y: 0,
                    width: CVPixelBufferGetWidth(source),
                    height: CVPixelBufferGetHeight(source)
                )
                let evaluation = worker.evaluateFrame(for: extent, time: time)
                guard !evaluation.regions.isEmpty else {
                    var delivered = false
                    lock.lock()
                    if self.revision == revision {
                        sinks.forEach { $0.enqueue(sample) }
                        delivered = true
                    }
                    lock.unlock()
                    worker.recordFrameOutcome(
                        evaluation,
                        rendered: false,
                        delivered: delivered,
                        renderMilliseconds: 0
                    )
                    return
                }

                let renderStarted = CACurrentMediaTime()
                let rendered = render(sample, settings: settings, regions: evaluation.regions)
                let renderElapsed = (CACurrentMediaTime() - renderStarted) * 1000
                guard let rendered else {
                    var deliveredFallback = false
                    lock.lock()
                    if self.revision == revision {
                        sinks.forEach { $0.enqueue(sample) }
                        deliveredFallback = true
                    }
                    lock.unlock()
                    worker.recordFrameOutcome(
                        evaluation,
                        rendered: false,
                        delivered: deliveredFallback,
                        renderMilliseconds: renderElapsed
                    )
                    return
                }
                var delivered = false
                lock.lock()
                if self.revision == revision {
                    sinks.forEach { $0.enqueue(rendered) }
                    delivered = true
                }
                lock.unlock()
                worker.recordFrameOutcome(
                    evaluation,
                    rendered: true,
                    delivered: delivered,
                    renderMilliseconds: renderElapsed
                )
            }
        }
    }

    private func deliverLuminaOutput(
        _ out: LuminaBeautySession.FrameOutput,
        rawSample: CMSampleBuffer,
        settings: CameraBeautySettings,
        revision: UInt64
    ) {
        let hasGlobalSceneEffect = settings.backgroundMode != .none
            || (settings.filter != .none && settings.filterIntensity > 0.001)
            || abs(settings.tintAdjust) > 0.001
            || abs(settings.saturationAdjust) > 0.001
        let shouldBypassNoFace = out.neededFace && out.faceCount == 0 && !hasGlobalSceneEffect
        let sampleToEnqueue = shouldBypassNoFace ? rawSample : out.sampleBuffer

        lock.lock()
        let delivered = self.revision == revision
        if delivered {
            sinks.forEach { $0.enqueue(sampleToEnqueue) }
        }
        luminaSnapshot.provider = "Lumina Beauty · 478"
        luminaSnapshot.processedFrames += 1
        luminaSnapshot.analysisMilliseconds = out.detectMilliseconds
        luminaSnapshot.renderMilliseconds = out.renderMilliseconds
        luminaSnapshot.analysisFramesPerSecond = out.totalMilliseconds > 0 ? 1000.0 / out.totalMilliseconds : 0
        luminaSnapshot.resultAgeMilliseconds = 0
        luminaSnapshot.queueDepth = pending == nil ? 0 : 1
        if !delivered {
            luminaSnapshot.bypassedFrames += 1
            luminaSnapshot.lastBypassReason = .supersededRevision
            luminaSnapshot.state = .analysing
        } else if shouldBypassNoFace {
            luminaSnapshot.bypassedFrames += 1
            luminaSnapshot.faceCount = 0
            luminaSnapshot.meshPointCount = 0
            luminaSnapshot.lastBypassReason = .noFaceDetected
            luminaSnapshot.state = .noFace
        } else {
            luminaSnapshot.appliedFrames += 1
            luminaSnapshot.faceCount = out.faceCount
            luminaSnapshot.meshPointCount = out.faceCount * 478
            luminaSnapshot.lastAppliedTime = CMSampleBufferGetPresentationTimeStamp(rawSample).seconds
            luminaSnapshot.lastBypassReason = out.faceCount == 0 && out.neededFace ? .noFaceDetected : .none
            luminaSnapshot.state = out.faceCount > 0 ? .ready : (out.neededFace ? .noFace : .ready)
        }
        let emitted = luminaSnapshot
        let handler = diagnosticsHandler
        lock.unlock()
        handler?(emitted)
    }

    private func render(
        _ sample: CMSampleBuffer,
        settings: CameraBeautySettings,
        regions: [CameraBeautyRenderer.FaceRegion]
    ) -> CMSampleBuffer? {
        guard let source = CMSampleBufferGetImageBuffer(sample), let context, let profile else { return nil }
        let size = CGSize(width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source))
        if pool == nil || poolSize != size {
            pool = nil
            poolSize = size
            let attributes: [String: Any] = [
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess else { return nil }
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        let limit = [kCVPixelBufferPoolAllocationThresholdKey as String: 6] as CFDictionary
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limit, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        for key in [kCVImageBufferCleanApertureKey, kCVImageBufferPixelAspectRatioKey] {
            if let value = CVBufferCopyAttachment(source, key, nil) {
                CVBufferSetAttachment(buffer, key, value, .shouldPropagate)
            }
        }
        profile.applyAttachments(to: buffer)
        let image = CameraBeautyRenderer.apply(
            to: CIImage(cvPixelBuffer: source),
            settings: settings,
            regions: regions
        )
        context.render(image, to: buffer, bounds: CGRect(origin: .zero, size: size), colorSpace: profile.outputColorSpace)
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: nil,
            imageBuffer: buffer,
            formatDescriptionOut: &format
        ) == noErr, let format else { return nil }
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing) == noErr else { return nil }
        var output: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil,
            imageBuffer: buffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &output
        ) == noErr else { return nil }
        return output
    }
}
