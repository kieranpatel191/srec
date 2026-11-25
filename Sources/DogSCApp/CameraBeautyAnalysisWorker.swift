import AVFoundation
import CoreImage
import Foundation

/// States exposed to the compact camera diagnostics row. The preview never
/// waits for this worker. A missing result simply keeps the last raw frame.
enum CameraBeautyAnalysisState: String, Sendable {
    case idle
    case analysing
    case ready
    case noFace
    case degraded

    var label: String {
        switch self {
        case .idle: "等待分析"
        case .analysing: "分析中"
        case .ready: "跟踪中"
        case .noFace: "未检测到人脸"
        case .degraded: "低延迟回退"
        }
    }
}

enum CameraBeautyBypassReason: String, Equatable, Sendable {
    case none
    case awaitingFirstAnalysis
    case extentChanged
    case nonMonotonicPTS
    case staleResult
    case noFaceDetected
    case renderFailed
    case supersededRevision

    var label: String {
        switch self {
        case .none: "无"
        case .awaitingFirstAnalysis: "等待首帧分析"
        case .extentChanged: "画面尺寸切换"
        case .nonMonotonicPTS: "时间戳跳变"
        case .staleResult: "结果超龄旁路"
        case .noFaceDetected: "未检测到人脸"
        case .renderFailed: "渲染失败旁路"
        case .supersededRevision: "配置切换丢弃"
        }
    }
}

struct CameraBeautyDiagnosticsSnapshot: Equatable, Sendable {
    var state: CameraBeautyAnalysisState = .idle
    var provider = "Vision Face Mesh"
    var faceCount = 0
    var meshPointCount = 0
    var queueDepth = 0
    var analysisMilliseconds = 0.0
    var analysisFramesPerSecond = 0.0
    var renderMilliseconds = 0.0
    var resultAgeMilliseconds = 0.0
    var processedFrames = 0
    var replacedFrames = 0
    var appliedFrames = 0
    var heldFrames = 0
    var bypassedFrames = 0
    var lastAppliedTime: TimeInterval?
    var lastBypassReason: CameraBeautyBypassReason = .none
    var lastFailure: String?

    var detail: String {
        switch state {
        case .ready:
            String(format: "%@ · %d 张脸 · 结果 %.0f ms", state.label, faceCount, resultAgeMilliseconds)
        case .analysing:
            resultAgeMilliseconds > 0
                ? String(format: "%@ · 最近结果 %.0f ms", state.label, resultAgeMilliseconds)
                : state.label
        case .degraded:
            lastBypassReason == .none
                ? state.label
                : "\(state.label) · \(lastBypassReason.label)"
        case .noFace, .idle:
            state.label
        }
    }
}

/// Runs Vision independently from the frame conversion/render queue.
///
/// The worker deliberately keeps one pending sample. Camera preview is a
/// live surface, so catching up on every old frame creates latency and makes
/// the face mesh visibly lag behind the person. The latest completed regions
/// are reused only for a short bounded interval, after which rendering falls
/// back to the unmodified frame until a fresh analysis result arrives.
final class CameraBeautyAnalysisWorker: @unchecked Sendable {
    private struct Result {
        let regions: [CameraBeautyRenderer.FaceRegion]
        let extent: CGRect
        let time: TimeInterval
        let completedAt: CFTimeInterval
    }

    struct FrameEvaluation {
        enum Decision {
            case fresh([CameraBeautyRenderer.FaceRegion], ageMilliseconds: Double, meshPoints: Int)
            case held([CameraBeautyRenderer.FaceRegion], ageMilliseconds: Double, meshPoints: Int)
            case bypassed(CameraBeautyBypassReason, ageMilliseconds: Double)
        }

        let time: TimeInterval
        let decision: Decision

        var regions: [CameraBeautyRenderer.FaceRegion] {
            switch decision {
            case let .fresh(regions, _, _), let .held(regions, _, _):
                return regions
            case .bypassed:
                return []
            }
        }

        var ageMilliseconds: Double {
            switch decision {
            case let .fresh(_, age, _), let .held(_, age, _), let .bypassed(_, age):
                return age
            }
        }
    }

    private let queue = DispatchQueue(label: "local.srec.app.camera-beauty-analysis",
                                       qos: .userInitiated)
    private let maxResultAge: TimeInterval
    private let heldThresholdMilliseconds: Double = 40.0
    private let lock = NSLock()
    private var pending: (sample: CMSampleBuffer, time: TimeInterval)?
    private var scheduled = false
    private var hasFrameConsumer = false
    private var generation: UInt64 = 0
    private var latest: Result?
    private let tracker: CameraBeautyTracker
    private var snapshot = CameraBeautyDiagnosticsSnapshot()
    private var diagnosticsHandler: (@Sendable (CameraBeautyDiagnosticsSnapshot) -> Void)?

    init(maxResultAge: TimeInterval = 0.12, provider: CameraBeautyFaceProvider? = nil) {
        self.maxResultAge = min(max(maxResultAge, 0.05), 0.20)
        self.tracker = provider.map(CameraBeautyTracker.init(provider:)) ?? CameraBeautyTracker()
        self.snapshot.provider = tracker.providerName
    }

    func currentSnapshot() -> CameraBeautyDiagnosticsSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return snapshot
    }

    func setDiagnosticsHandler(_ handler: (@Sendable (CameraBeautyDiagnosticsSnapshot) -> Void)?) {
        lock.lock()
        diagnosticsHandler = handler
        let current = snapshot
        lock.unlock()
        handler?(current)
    }

    func reset() {
        lock.lock()
        generation &+= 1
        pending = nil
        latest = nil
        scheduled = false
        snapshot = CameraBeautyDiagnosticsSnapshot()
        snapshot.provider = tracker.providerName
        let handler = diagnosticsHandler
        lock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            self.tracker.reset()
            var resetSnapshot = CameraBeautyDiagnosticsSnapshot()
            resetSnapshot.provider = self.tracker.providerName
            handler?(resetSnapshot)
        }
    }

    func seedIfNeeded(_ sample: CMSampleBuffer, time: TimeInterval) {
        guard time.isFinite else { return }
        lock.lock()
        let needsSeed = !scheduled && (latest == nil || (latest?.regions.isEmpty == true && snapshot.processedFrames < 4))
        let seedGeneration = generation
        if needsSeed {
            scheduled = true
            snapshot.queueDepth = 1
        }
        lock.unlock()

        guard needsSeed else {
            enqueue(sample, time: time)
            return
        }

        autoreleasepool {
            guard let source = CMSampleBufferGetImageBuffer(sample) else {
                lock.lock()
                scheduled = false
                snapshot.queueDepth = 0
                lock.unlock()
                return
            }
            let image = CIImage(cvPixelBuffer: source)
            let startedAt = CACurrentMediaTime()
            let regions = tracker.regions(
                for: image,
                frame: CameraBeautyFrame(tracker: tracker, time: time)
            )
            let elapsed = (CACurrentMediaTime() - startedAt) * 1000
            let result = Result(
                regions: regions,
                extent: image.extent,
                time: time,
                completedAt: CACurrentMediaTime()
            )
            var shouldDrainPending = false
            lock.lock()
            if generation == seedGeneration {
                latest = result
                snapshot.processedFrames += 1
                snapshot.analysisMilliseconds = elapsed
                snapshot.analysisFramesPerSecond = elapsed > 0 ? 1000 / elapsed : 0
            }
            snapshot.queueDepth = pending == nil ? 0 : 1
            if pending != nil {
                shouldDrainPending = true
            } else {
                scheduled = false
            }
            lock.unlock()
            if shouldDrainPending {
                queue.async { [weak self] in self?.drain() }
            }
        }
    }

    func enqueue(_ sample: CMSampleBuffer, time: TimeInterval) {
        guard time.isFinite else { return }
        lock.lock()
        pending = (sample, time)
        let shouldSchedule = !scheduled
        if scheduled { snapshot.replacedFrames += 1 }
        snapshot.queueDepth = 1
        scheduled = true
        lock.unlock()
        if shouldSchedule { queue.async { [weak self] in self?.drain() } }
    }

    func evaluateFrame(for extent: CGRect, time: TimeInterval) -> FrameEvaluation {
        lock.lock()
        hasFrameConsumer = true
        let result = latest
        lock.unlock()

        guard time.isFinite else {
            return FrameEvaluation(time: time, decision: .bypassed(.nonMonotonicPTS, ageMilliseconds: 0))
        }
        guard let result else {
            return FrameEvaluation(time: time, decision: .bypassed(.awaitingFirstAnalysis, ageMilliseconds: 0))
        }
        let signedDeltaSeconds = time - result.time
        if signedDeltaSeconds < -0.001 {
            return FrameEvaluation(
                time: time,
                decision: .bypassed(.nonMonotonicPTS, ageMilliseconds: abs(signedDeltaSeconds) * 1000)
            )
        }
        let ageMilliseconds = max(0, signedDeltaSeconds * 1000)
        guard result.extent == extent else {
            return FrameEvaluation(time: time, decision: .bypassed(.extentChanged, ageMilliseconds: ageMilliseconds))
        }
        guard ageMilliseconds <= maxResultAge * 1000 else {
            return FrameEvaluation(time: time, decision: .bypassed(.staleResult, ageMilliseconds: ageMilliseconds))
        }
        let activeRegions = result.regions.filter { $0.opacity >= 0.18 }
        guard !activeRegions.isEmpty else {
            return FrameEvaluation(time: time, decision: .bypassed(.noFaceDetected, ageMilliseconds: ageMilliseconds))
        }
        let points = Self.meshPointCount(for: activeRegions)
        if ageMilliseconds > heldThresholdMilliseconds {
            return FrameEvaluation(
                time: time,
                decision: .held(activeRegions, ageMilliseconds: ageMilliseconds, meshPoints: points)
            )
        }
        return FrameEvaluation(
            time: time,
            decision: .fresh(activeRegions, ageMilliseconds: ageMilliseconds, meshPoints: points)
        )
    }

    func recordFrameOutcome(
        _ evaluation: FrameEvaluation,
        rendered: Bool,
        delivered: Bool,
        renderMilliseconds: Double
    ) {
        lock.lock()
        snapshot.resultAgeMilliseconds = evaluation.ageMilliseconds
        snapshot.renderMilliseconds = max(0, renderMilliseconds)

        switch evaluation.decision {
        case let .fresh(regions, _, meshPoints) where rendered && delivered:
            snapshot.appliedFrames += 1
            snapshot.faceCount = regions.count
            snapshot.meshPointCount = meshPoints
            snapshot.lastAppliedTime = evaluation.time
            snapshot.lastBypassReason = .none
            snapshot.state = .ready

        case let .held(regions, _, meshPoints) where rendered && delivered:
            snapshot.appliedFrames += 1
            snapshot.heldFrames += 1
            snapshot.faceCount = regions.count
            snapshot.meshPointCount = meshPoints
            snapshot.lastAppliedTime = evaluation.time
            snapshot.lastBypassReason = .none
            snapshot.state = .ready

        case let .fresh(_, _, _), let .held(_, _, _):
            let reason: CameraBeautyBypassReason = !delivered ? .supersededRevision : .renderFailed
            snapshot.bypassedFrames += 1
            snapshot.lastBypassReason = reason
            snapshot.state = reason == .renderFailed ? .degraded : .analysing

        case let .bypassed(reason, _):
            let effectiveReason: CameraBeautyBypassReason = !delivered ? .supersededRevision : reason
            snapshot.bypassedFrames += 1
            snapshot.lastBypassReason = effectiveReason
            switch effectiveReason {
            case .noFaceDetected:
                snapshot.faceCount = 0
                snapshot.meshPointCount = 0
                snapshot.state = .noFace
            case .staleResult, .renderFailed:
                snapshot.state = .degraded
            case .awaitingFirstAnalysis, .extentChanged, .nonMonotonicPTS, .supersededRevision, .none:
                snapshot.state = .analysing
            }
        }

        let current = snapshot
        let handler = diagnosticsHandler
        lock.unlock()
        handler?(current)
    }

    func latestRegions(for extent: CGRect, time: TimeInterval) -> [CameraBeautyRenderer.FaceRegion] {
        evaluateFrame(for: extent, time: time).regions
    }

    func noteRendered(regions: [CameraBeautyRenderer.FaceRegion]) {
        let now = latest?.time ?? 0
        let evaluation: FrameEvaluation = regions.isEmpty
            ? FrameEvaluation(time: now, decision: .bypassed(.noFaceDetected, ageMilliseconds: 0))
            : FrameEvaluation(
                time: now,
                decision: .fresh(regions, ageMilliseconds: 0, meshPoints: Self.meshPointCount(for: regions))
            )
        recordFrameOutcome(evaluation, rendered: !regions.isEmpty, delivered: true, renderMilliseconds: 0)
    }

    private static func meshPointCount(for regions: [CameraBeautyRenderer.FaceRegion]) -> Int {
        regions.reduce(0) { total, region in
            total + max(
                region.landmarkPoints.count,
                region.mesh.densePoints.count,
                region.mesh.leftEye.count + region.mesh.rightEye.count
                    + region.mesh.leftEyebrow.count + region.mesh.rightEyebrow.count
                    + region.mesh.nose.count + region.mesh.noseCrest.count
                    + region.mesh.lips.count + region.mesh.contour.count
            )
        }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let job = pending else {
                scheduled = false
                lock.unlock()
                return
            }
            pending = nil
            snapshot.queueDepth = 0
            let jobGeneration = generation
            let consumerAttached = hasFrameConsumer
            if !consumerAttached {
                snapshot.state = .analysing
            }
            let starting = snapshot
            let handler = consumerAttached ? nil : diagnosticsHandler
            lock.unlock()
            handler?(starting)

            autoreleasepool {
                guard let source = CMSampleBufferGetImageBuffer(job.sample) else { return }
                let image = CIImage(cvPixelBuffer: source)
                let startedAt = CACurrentMediaTime()
                let regions = tracker.regions(
                    for: image,
                    frame: CameraBeautyFrame(tracker: tracker, time: job.time)
                )
                let elapsed = (CACurrentMediaTime() - startedAt) * 1000
                let result = Result(regions: regions, extent: image.extent,
                                    time: job.time, completedAt: CACurrentMediaTime())
                let activeRegions = regions.filter { $0.opacity >= 0.18 }

                lock.lock()
                guard generation == jobGeneration else {
                    lock.unlock()
                    return
                }
                latest = result
                snapshot.processedFrames += 1
                snapshot.analysisMilliseconds = elapsed
                snapshot.analysisFramesPerSecond = elapsed > 0 ? 1000 / elapsed : 0
                let shouldEmitStandalone = !hasFrameConsumer
                if shouldEmitStandalone {
                    snapshot.faceCount = activeRegions.count
                    snapshot.meshPointCount = Self.meshPointCount(for: activeRegions)
                    snapshot.resultAgeMilliseconds = 0
                    snapshot.state = activeRegions.isEmpty ? .noFace : .analysing
                }
                let finished = snapshot
                let finishedHandler = shouldEmitStandalone ? diagnosticsHandler : nil
                lock.unlock()
                finishedHandler?(finished)
            }
        }
    }
}
