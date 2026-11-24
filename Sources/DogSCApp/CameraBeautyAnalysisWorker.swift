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

struct CameraBeautyDiagnosticsSnapshot: Equatable, Sendable {
    var state: CameraBeautyAnalysisState = .idle
    var provider = "Vision Face Mesh"
    var faceCount = 0
    var meshPointCount = 0
    var queueDepth = 0
    var analysisMilliseconds = 0.0
    var analysisFramesPerSecond = 0.0
    var resultAgeMilliseconds = 0.0
    var processedFrames = 0
    var replacedFrames = 0
    var lastFailure: String?

    var detail: String {
        switch state {
        case .ready:
            String(format: "%@ · %d 张脸 · %.0f ms", state.label, faceCount, analysisMilliseconds)
        case .analysing:
            String(format: "%@ · 最近结果 %.0f ms", state.label, resultAgeMilliseconds)
        case .degraded:
            String(format: "%@ · %d 张脸", state.label, faceCount)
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
/// are reused for at most 450 ms, after which rendering falls back to the
/// unmodified frame until a fresh analysis result arrives.
final class CameraBeautyAnalysisWorker: @unchecked Sendable {
    private struct Result {
        let regions: [CameraBeautyRenderer.FaceRegion]
        let extent: CGRect
        let time: TimeInterval
        let completedAt: CFTimeInterval
    }

    private let queue = DispatchQueue(label: "local.srec.app.camera-beauty-analysis",
                                       qos: .userInitiated)
    private let maxResultAge: TimeInterval
    private let lock = NSLock()
    private var pending: (sample: CMSampleBuffer, time: TimeInterval)?
    private var scheduled = false
    private var generation: UInt64 = 0
    private var latest: Result?
    private let tracker: CameraBeautyTracker
    private var snapshot = CameraBeautyDiagnosticsSnapshot()
    private var diagnosticsHandler: (@Sendable (CameraBeautyDiagnosticsSnapshot) -> Void)?

    init(maxResultAge: TimeInterval = 0.45, provider: CameraBeautyFaceProvider? = nil) {
        self.maxResultAge = min(max(maxResultAge, 0.05), 0.45)
        self.tracker = provider.map(CameraBeautyTracker.init(provider:)) ?? CameraBeautyTracker()
        self.snapshot.provider = tracker.providerName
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

    func latestRegions(for extent: CGRect, time: TimeInterval) -> [CameraBeautyRenderer.FaceRegion] {
        lock.lock()
        let result = latest
        let handler = diagnosticsHandler
        var current = snapshot
        lock.unlock()

        guard let result, result.extent == extent,
              abs(time - result.time) <= maxResultAge else {
            if result != nil {
                current.resultAgeMilliseconds = max(0, (CACurrentMediaTime() - result!.completedAt) * 1000)
                current.state = .analysing
                handler?(current)
            }
            return []
        }
        current.resultAgeMilliseconds = max(0, (CACurrentMediaTime() - result.completedAt) * 1000)
        current.state = result.regions.isEmpty ? .noFace : .ready
        handler?(current)
        return result.regions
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
            snapshot.state = .analysing
            let starting = snapshot
            let handler = diagnosticsHandler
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

                lock.lock()
                guard generation == jobGeneration else {
                    lock.unlock()
                    return
                }
                latest = result
                snapshot.processedFrames += 1
                snapshot.faceCount = regions.count
                snapshot.meshPointCount = regions.reduce(0) { total, region in
                    total + max(region.landmarkPoints.count, region.mesh.densePoints.count,
                        region.mesh.leftEye.count + region.mesh.rightEye.count
                        + region.mesh.leftEyebrow.count + region.mesh.rightEyebrow.count
                        + region.mesh.nose.count + region.mesh.noseCrest.count
                        + region.mesh.lips.count + region.mesh.contour.count)
                }
                snapshot.analysisMilliseconds = elapsed
                snapshot.analysisFramesPerSecond = elapsed > 0 ? 1000 / elapsed : 0
                snapshot.resultAgeMilliseconds = 0
                snapshot.state = regions.isEmpty ? .noFace : .ready
                let finished = snapshot
                let finishedHandler = diagnosticsHandler
                lock.unlock()
                finishedHandler?(finished)
            }
        }
    }
}
