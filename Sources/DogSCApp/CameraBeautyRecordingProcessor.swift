import AVFoundation
import CoreImage
import RecorderCore

/// Applies the selected camera look without blocking AVCapture's callback queue.
/// Vision analysis runs in a one-slot worker. The writer callback only reuses
/// the newest mesh result and renders the current frame. If analysis is late,
/// the current frame passes through unchanged rather than stalling capture.
final class CameraBeautyRecordingProcessor: @unchecked Sendable {
    private let settings: CameraBeautySettings
    private let analysisWorker: CameraBeautyAnalysisWorker
    private let luminaSession = LuminaBeautySession(label: "local.srec.lumina.recording")
    private var luminaSnapshot = CameraBeautyDiagnosticsSnapshot(provider: "Lumina Beauty · 478")
    private var usesLuminaTelemetry = false
    private var diagnosticsHandler: (@Sendable (CameraBeautyDiagnosticsSnapshot) -> Void)?
    private let lock = NSLock()
    private var pool: CVPixelBufferPool?
    private var poolSize = CGSize.zero
    private lazy var profile = try? CoreImageFrameColorProfile(contract: .sdrDesktop)
    private lazy var context = profile?.makeContext(cacheIntermediates: false)

    init(settings: CameraBeautySettings, provider: CameraBeautyFaceProvider? = nil) {
        self.settings = settings
        let resolvedProvider = settings.engineMode == .vision ? nil : provider
        self.analysisWorker = CameraBeautyAnalysisWorker(maxResultAge: 0.15, provider: resolvedProvider)
    }

    func diagnosticsSnapshot() -> CameraBeautyDiagnosticsSnapshot {
        lock.lock()
        let useLumina = usesLuminaTelemetry
        let snap = luminaSnapshot
        lock.unlock()
        return useLumina ? snap : analysisWorker.currentSnapshot()
    }

    func setDiagnosticsHandler(_ handler: (@Sendable (CameraBeautyDiagnosticsSnapshot) -> Void)?) {
        lock.lock()
        diagnosticsHandler = handler
        lock.unlock()
        analysisWorker.setDiagnosticsHandler(handler)
    }

    func reset() {
        lock.lock()
        pool = nil
        poolSize = .zero
        usesLuminaTelemetry = false
        luminaSnapshot = CameraBeautyDiagnosticsSnapshot(provider: "Lumina Beauty · 478")
        lock.unlock()
        analysisWorker.reset()
        luminaSession.reset()
    }

    func process(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard settings.isEnabled,
              let source = CMSampleBufferGetImageBuffer(sample) else { return nil }

        if (settings.engineMode == .automatic || settings.engineMode == .lumina),
           luminaSession.isAvailable,
           let out = luminaSession.process(sample, settings: settings) {
            let hasGlobalSceneEffect = settings.backgroundMode != .none
                || (settings.filter != .none && settings.filterIntensity > 0.001)
                || abs(settings.tintAdjust) > 0.001
                || abs(settings.saturationAdjust) > 0.001
            let shouldBypassNoFace = out.neededFace && out.faceCount == 0 && !hasGlobalSceneEffect

            lock.lock()
            usesLuminaTelemetry = true
            luminaSnapshot.provider = "Lumina Beauty · 478"
            luminaSnapshot.processedFrames += 1
            luminaSnapshot.analysisMilliseconds = out.detectMilliseconds
            luminaSnapshot.renderMilliseconds = out.renderMilliseconds
            luminaSnapshot.analysisFramesPerSecond = out.totalMilliseconds > 0 ? 1000.0 / out.totalMilliseconds : 0
            luminaSnapshot.resultAgeMilliseconds = 0
            if shouldBypassNoFace {
                luminaSnapshot.bypassedFrames += 1
                luminaSnapshot.faceCount = 0
                luminaSnapshot.meshPointCount = 0
                luminaSnapshot.lastBypassReason = .noFaceDetected
                luminaSnapshot.state = .noFace
            } else {
                luminaSnapshot.appliedFrames += 1
                luminaSnapshot.faceCount = out.faceCount
                luminaSnapshot.meshPointCount = out.faceCount * 478
                luminaSnapshot.lastAppliedTime = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                luminaSnapshot.lastBypassReason = out.faceCount == 0 && out.neededFace ? .noFaceDetected : .none
                luminaSnapshot.state = out.faceCount > 0 ? .ready : (out.neededFace ? .noFace : .ready)
            }
            let emitted = luminaSnapshot
            let handler = diagnosticsHandler
            lock.unlock()
            handler?(emitted)
            return shouldBypassNoFace ? nil : out.sampleBuffer
        }

        guard let profile, let context else { return nil }
        let size = CGSize(width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source))
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        analysisWorker.seedIfNeeded(sample, time: time)
        let evaluation = analysisWorker.evaluateFrame(for: CGRect(origin: .zero, size: size), time: time)
        guard !evaluation.regions.isEmpty else {
            analysisWorker.recordFrameOutcome(
                evaluation,
                rendered: false,
                delivered: true,
                renderMilliseconds: 0
            )
            return nil
        }

        let renderStarted = CACurrentMediaTime()
        lock.lock()
        defer { lock.unlock() }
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
            guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess else {
                analysisWorker.recordFrameOutcome(
                    evaluation,
                    rendered: false,
                    delivered: true,
                    renderMilliseconds: (CACurrentMediaTime() - renderStarted) * 1000
                )
                return nil
            }
        }
        guard let pool else {
            analysisWorker.recordFrameOutcome(
                evaluation,
                rendered: false,
                delivered: true,
                renderMilliseconds: (CACurrentMediaTime() - renderStarted) * 1000
            )
            return nil
        }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let buffer else {
            analysisWorker.recordFrameOutcome(
                evaluation,
                rendered: false,
                delivered: true,
                renderMilliseconds: (CACurrentMediaTime() - renderStarted) * 1000
            )
            return nil
        }
        for key in [kCVImageBufferCleanApertureKey, kCVImageBufferPixelAspectRatioKey] {
            if let value = CVBufferCopyAttachment(source, key, nil) {
                CVBufferSetAttachment(buffer, key, value, .shouldPropagate)
            }
        }
        profile.applyAttachments(to: buffer)
        let image = CameraBeautyRenderer.apply(
            to: CIImage(cvPixelBuffer: source),
            settings: settings,
            regions: evaluation.regions
        )
        context.render(
            image,
            to: buffer,
            bounds: CGRect(origin: .zero, size: size),
            colorSpace: profile.outputColorSpace
        )
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: nil,
            imageBuffer: buffer,
            formatDescriptionOut: &format
        ) == noErr, let format else {
            analysisWorker.recordFrameOutcome(
                evaluation,
                rendered: false,
                delivered: true,
                renderMilliseconds: (CACurrentMediaTime() - renderStarted) * 1000
            )
            return nil
        }
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing) == noErr else {
            analysisWorker.recordFrameOutcome(
                evaluation,
                rendered: false,
                delivered: true,
                renderMilliseconds: (CACurrentMediaTime() - renderStarted) * 1000
            )
            return nil
        }
        var output: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil,
            imageBuffer: buffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &output
        ) == noErr, let output else {
            analysisWorker.recordFrameOutcome(
                evaluation,
                rendered: false,
                delivered: true,
                renderMilliseconds: (CACurrentMediaTime() - renderStarted) * 1000
            )
            return nil
        }
        analysisWorker.recordFrameOutcome(
            evaluation,
            rendered: true,
            delivered: true,
            renderMilliseconds: (CACurrentMediaTime() - renderStarted) * 1000
        )
        return output
    }

    func recordQueueOverloadBypass(for sample: CMSampleBuffer, ageMilliseconds: Double) {
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let eval = CameraBeautyAnalysisWorker.FrameEvaluation(
            time: time,
            decision: .bypassed(.staleResult, ageMilliseconds: max(0, ageMilliseconds))
        )
        analysisWorker.recordFrameOutcome(eval, rendered: false, delivered: true, renderMilliseconds: 0)
    }
}

/// Dedicated serial recording render scheduler that decouples GPU/CPU beauty
/// rendering from `AVCaptureVideoDataOutput`'s `sessionQueue`.
///
/// Frames enter and leave in strict FIFO presentation order so recording PTS
/// stays monotonic and zero frames are dropped. Whenever backlog > 1 frame or
/// queue residence exceeds `maxQueueResidence`, the frame immediately bypasses
/// beauty rendering in 0 ms and passes through unmodified.
final class CameraRecordingRenderPipeline: @unchecked Sendable {
    struct DeliveredFrame: @unchecked Sendable {
        let sampleBuffer: CMSampleBuffer
        let imageBuffer: CVPixelBuffer
        let layout: CameraPixelBufferLayout
        let rawTime: TimeInterval
        let requestID: UUID
        let wasBypassedForBacklog: Bool
    }

    private struct Job: @unchecked Sendable {
        let sampleBuffer: CMSampleBuffer
        let fallbackImageBuffer: CVPixelBuffer
        let fallbackLayout: CameraPixelBufferLayout
        let rawTime: TimeInterval
        let enqueuedAt: CFTimeInterval
        let requestID: UUID
        let processor: CameraBeautyRecordingProcessor
        let deliver: @Sendable (DeliveredFrame) -> Void
    }

    static let renderQueueKey = DispatchSpecificKey<UInt8>()
    private let renderQueue = DispatchQueue(
        label: "local.srec.app.camera-recording-render",
        qos: .userInitiated
    )
    private let maxQueueResidence: CFTimeInterval
    private let lock = NSLock()
    private var pending: [Job] = []
    private var scheduled = false
    private var inFlightCount = 0
    private var drainingRequestIDs: Set<UUID> = []

    init(maxQueueResidence: CFTimeInterval = 0.085) {
        self.maxQueueResidence = maxQueueResidence
        renderQueue.setSpecific(key: Self.renderQueueKey, value: 1)
    }

    static var isOnRenderQueue: Bool {
        DispatchQueue.getSpecific(key: renderQueueKey) != nil
    }

    func enqueue(
        sampleBuffer: CMSampleBuffer,
        fallbackImageBuffer: CVPixelBuffer,
        fallbackLayout: CameraPixelBufferLayout,
        rawTime: TimeInterval,
        requestID: UUID,
        processor: CameraBeautyRecordingProcessor,
        deliver: @escaping @Sendable (DeliveredFrame) -> Void
    ) {
        let job = Job(
            sampleBuffer: sampleBuffer,
            fallbackImageBuffer: fallbackImageBuffer,
            fallbackLayout: fallbackLayout,
            rawTime: rawTime,
            enqueuedAt: CACurrentMediaTime(),
            requestID: requestID,
            processor: processor,
            deliver: deliver
        )
        lock.lock()
        pending.append(job)
        let shouldSchedule = !scheduled
        scheduled = true
        lock.unlock()

        if shouldSchedule {
            renderQueue.async { [weak self] in
                self?.drain()
            }
        }
    }

    func flushForStop(requestID: UUID, completion: @escaping @Sendable () -> Void) {
        lock.lock()
        drainingRequestIDs.insert(requestID)
        let hasWork = inFlightCount > 0 || pending.contains(where: { $0.requestID == requestID })
        lock.unlock()

        guard hasWork else {
            lock.lock()
            drainingRequestIDs.remove(requestID)
            lock.unlock()
            completion()
            return
        }
        renderQueue.async { [weak self] in
            self?.lock.lock()
            self?.drainingRequestIDs.remove(requestID)
            self?.lock.unlock()
            completion()
        }
    }

    func reset() {
        lock.lock()
        pending.removeAll()
        drainingRequestIDs.removeAll()
        lock.unlock()
    }

    private func drain() {
        while true {
            lock.lock()
            guard !pending.isEmpty else {
                scheduled = false
                inFlightCount = 0
                lock.unlock()
                return
            }
            let job = pending.removeFirst()
            let remainingBacklog = pending.count
            let isDraining = drainingRequestIDs.contains(job.requestID)
            inFlightCount = 1
            lock.unlock()

            autoreleasepool {
                let residence = CACurrentMediaTime() - job.enqueuedAt
                let shouldBypass = isDraining || remainingBacklog > 1 || residence > maxQueueResidence
                if shouldBypass {
                    job.processor.recordQueueOverloadBypass(
                        for: job.sampleBuffer,
                        ageMilliseconds: residence * 1000
                    )
                    job.deliver(DeliveredFrame(
                        sampleBuffer: job.sampleBuffer,
                        imageBuffer: job.fallbackImageBuffer,
                        layout: job.fallbackLayout,
                        rawTime: job.rawTime,
                        requestID: job.requestID,
                        wasBypassedForBacklog: true
                    ))
                    return
                }

                if let processed = job.processor.process(job.sampleBuffer),
                   let processedBuffer = CMSampleBufferGetImageBuffer(processed) {
                    job.deliver(DeliveredFrame(
                        sampleBuffer: processed,
                        imageBuffer: processedBuffer,
                        layout: CameraPixelBufferLayout(processedBuffer),
                        rawTime: job.rawTime,
                        requestID: job.requestID,
                        wasBypassedForBacklog: false
                    ))
                } else {
                    job.deliver(DeliveredFrame(
                        sampleBuffer: job.sampleBuffer,
                        imageBuffer: job.fallbackImageBuffer,
                        layout: job.fallbackLayout,
                        rawTime: job.rawTime,
                        requestID: job.requestID,
                        wasBypassedForBacklog: false
                    ))
                }
            }
        }
    }
}
