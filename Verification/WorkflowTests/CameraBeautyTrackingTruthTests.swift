import AVFoundation
import CoreImage
import CoreVideo
import XCTest
@testable import RecorderCore
@testable import SRECApp

private final class StubFaceProvider: CameraBeautyFaceProvider, @unchecked Sendable {
    let name = "Stub Face Provider"
    let isAvailable = true
    private let lock = NSLock()
    var returnedRegions: [CameraBeautyRenderer.FaceRegion] = []

    func detect(in image: CIImage, context: CIContext, time: TimeInterval) -> [CameraBeautyRenderer.FaceRegion] {
        lock.lock()
        defer { lock.unlock() }
        return returnedRegions
    }

    func reset() {}
}

final class CameraBeautyTrackingTruthTests: XCTestCase {
    func testResultAgeUsesSignedInputPTSAndReflectsTrueFrameStates() throws {
        let provider = StubFaceProvider()
        let faceRegion = CameraBeautyRenderer.FaceRegion(
            bounds: CGRect(x: 0.32, y: 0.25, width: 0.36, height: 0.48),
            faceContour: [
                CGPoint(x: 0.32, y: 0.45),
                CGPoint(x: 0.50, y: 0.25),
                CGPoint(x: 0.68, y: 0.45),
                CGPoint(x: 0.50, y: 0.73),
            ],
            opacity: 1.0
        )
        provider.returnedRegions = [faceRegion]

        let worker = CameraBeautyAnalysisWorker(maxResultAge: 0.12, provider: provider)
        let extent = CGRect(x: 0, y: 0, width: 640, height: 480)
        let sample10 = try makeSolidSampleBuffer(width: 640, height: 480, seconds: 10.0)

        // Frame 0 before any analysis completes -> bypassed (awaitingFirstAnalysis), NOT ready.
        let initialEval = worker.evaluateFrame(for: extent, time: 10.0)
        XCTAssertTrue(initialEval.regions.isEmpty)
        worker.recordFrameOutcome(initialEval, rendered: false, delivered: true, renderMilliseconds: 0)
        XCTAssertNotEqual(worker.currentSnapshot().state, .ready)
        XCTAssertEqual(worker.currentSnapshot().bypassedFrames, 1)
        XCTAssertEqual(worker.currentSnapshot().lastBypassReason, .awaitingFirstAnalysis)

        // Enqueue analysis at PTS = 10.000s and wait until worker completes it.
        worker.enqueue(sample10, time: 10.0)
        let deadline = Date().addingTimeInterval(2.0)
        while worker.currentSnapshot().processedFrames == 0 && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.005)
        }
        XCTAssertEqual(worker.currentSnapshot().processedFrames, 1)
        // Crucial: completing background analysis alone MUST NOT mark UI state as `.ready` before a frame applies it.
        XCTAssertNotEqual(worker.currentSnapshot().state, .ready)

        // Sleep 180 ms wall-clock so wall-clock age > 120 ms, then evaluate PTS = 10.020s (20 ms PTS age).
        Thread.sleep(forTimeInterval: 0.18)
        let freshEval = worker.evaluateFrame(for: extent, time: 10.020)
        XCTAssertEqual(freshEval.regions.count, 1)
        XCTAssertEqual(freshEval.ageMilliseconds, 20.0, accuracy: 0.5, "结果年龄必须按输入 PTS 计算而非墙上时钟")
        worker.recordFrameOutcome(freshEval, rendered: true, delivered: true, renderMilliseconds: 2.5)
        var snap = worker.currentSnapshot()
        XCTAssertEqual(snap.state, .ready)
        XCTAssertEqual(snap.appliedFrames, 1)
        XCTAssertEqual(snap.heldFrames, 0)
        XCTAssertEqual(snap.resultAgeMilliseconds, 20.0, accuracy: 0.5)

        // PTS = 10.085s (85 ms PTS age, between 40 ms and 120 ms) -> held + applied, state == .ready.
        let heldEval = worker.evaluateFrame(for: extent, time: 10.085)
        XCTAssertEqual(heldEval.regions.count, 1)
        worker.recordFrameOutcome(heldEval, rendered: true, delivered: true, renderMilliseconds: 2.2)
        snap = worker.currentSnapshot()
        XCTAssertEqual(snap.state, .ready)
        XCTAssertEqual(snap.appliedFrames, 2)
        XCTAssertEqual(snap.heldFrames, 1)
        XCTAssertEqual(snap.resultAgeMilliseconds, 85.0, accuracy: 0.5)

        // PTS = 10.160s (160 ms PTS age > 120 ms limit) -> bypassed (.staleResult), state == .degraded (NOT .ready!).
        let staleEval = worker.evaluateFrame(for: extent, time: 10.160)
        XCTAssertTrue(staleEval.regions.isEmpty)
        worker.recordFrameOutcome(staleEval, rendered: false, delivered: true, renderMilliseconds: 0)
        snap = worker.currentSnapshot()
        XCTAssertEqual(snap.state, .degraded, "结果超龄旁路后严禁继续显示跟踪中")
        XCTAssertEqual(snap.appliedFrames, 2)
        XCTAssertEqual(snap.heldFrames, 1, "后续帧更新不得把 heldFrames 清零")
        XCTAssertEqual(snap.bypassedFrames, 2)
        XCTAssertEqual(snap.lastBypassReason, .staleResult)
        XCTAssertEqual(snap.resultAgeMilliseconds, 160.0, accuracy: 0.5)

        // Backward PTS = 9.950s (< 10.000s) -> rejected as .nonMonotonicPTS (not accepted via abs).
        let backwardEval = worker.evaluateFrame(for: extent, time: 9.950)
        XCTAssertTrue(backwardEval.regions.isEmpty)
        worker.recordFrameOutcome(backwardEval, rendered: false, delivered: true, renderMilliseconds: 0)
        snap = worker.currentSnapshot()
        XCTAssertNotEqual(snap.state, .ready)
        XCTAssertEqual(snap.lastBypassReason, .nonMonotonicPTS)
        XCTAssertEqual(snap.bypassedFrames, 3)
    }

    func testRealHumanRapidMoveOcclusionExitAndReentryMatchDiagnosticsAndPixels() throws {
        guard let path = ProcessInfo.processInfo.environment["SREC_REAL_CAMERA_FIXTURE"], !path.isEmpty else {
            throw XCTSkip("SREC_REAL_CAMERA_FIXTURE required")
        }
        let baseFrames = try loadFixturePixelBuffers(path: path, maxFrames: 30)
        XCTAssertGreaterThanOrEqual(baseFrames.count, 15)

        var faceOnlySettings = CameraBeautyPreset.cameraReady.settings
        faceOnlySettings.filter = .none
        faceOnlySettings.filterIntensity = 0
        let processor = CameraBeautyRecordingProcessor(
            settings: faceOnlySettings,
            provider: CameraBeautyFaceProviderFactory.make()
        )
        let ciContext = CIContext(options: [.cacheIntermediates: false])

        // Scenario timeline at 30 FPS (80 frames = 2.67s):
        //   0..<18: Normal real human camera frames
        //  18..<34: Fast head movement / rapid horizontal shift (+28% width across 8 frames)
        //  34..<50: Full face occlusion (opaque block covering face center)
        //  50..<64: Person leaves frame completely (background crop only)
        //  64..<80: Person re-enters frame normally
        struct FrameRecord: Codable {
            let index: Int
            let phase: String
            let pts: Double
            let state: String
            let resultAgeMs: Double
            let appliedFrames: Int
            let heldFrames: Int
            let bypassedFrames: Int
            let bypassReason: String
            let pixelsChanged: Bool
            let meanDiff: Double
        }

        var records: [FrameRecord] = []
        var normalApplied = 0
        var rapidMoveApplied = 0
        var occlusionClearedCount = 0
        var exitClearedCount = 0
        var reentryApplied = 0

        for i in 0..<80 {
            let pts = Double(i) / 30.0
            let sourceBase = baseFrames[i % baseFrames.count]
            let phase: String
            let frameBuffer: CVPixelBuffer

            switch i {
            case 0..<18:
                phase = "normal"
                frameBuffer = sourceBase
            case 18..<34:
                phase = "rapid_move"
                let progress = min(Double(i - 18) / 6.0, 1.0)
                frameBuffer = try transformFrame(
                    sourceBase,
                    dxFraction: 0.24 * progress,
                    occludeFace: false,
                    backgroundOnly: false,
                    context: ciContext
                )
            case 34..<50:
                phase = "occlusion"
                frameBuffer = try transformFrame(
                    sourceBase,
                    dxFraction: 0,
                    occludeFace: true,
                    backgroundOnly: false,
                    context: ciContext
                )
            case 50..<64:
                phase = "left_frame"
                frameBuffer = try transformFrame(
                    sourceBase,
                    dxFraction: 0,
                    occludeFace: false,
                    backgroundOnly: true,
                    context: ciContext
                )
            default:
                phase = "reentry"
                frameBuffer = sourceBase
            }

            let inputSample = try wrapSampleBuffer(frameBuffer, seconds: pts)
            let outputSample = processor.process(inputSample)
            let snap = processor.diagnosticsSnapshot()

            let outputBuffer = outputSample.flatMap(CMSampleBufferGetImageBuffer) ?? frameBuffer
            let diff = pixelDifferenceStats(frameBuffer, outputBuffer)
            let pixelsChanged = outputSample != nil && diff.changedPixels > 64

            // Core invariant: diagnostics panel MUST agree with actual frame pixels!
            if snap.state == .ready {
                XCTAssertNotNil(outputSample, "诊断显示跟踪中时，当前帧必须实际输出美颜帧 (frame \(i))")
                XCTAssertTrue(pixelsChanged, "诊断显示跟踪中时，当前画面像素必须真实生效 (frame \(i))")
                XCTAssertLessThanOrEqual(snap.resultAgeMilliseconds, 150.0)
            } else {
                XCTAssertNil(outputSample, "非跟踪状态时必须零拷贝旁路原始帧 (frame \(i), state=\(snap.state))")
                XCTAssertFalse(pixelsChanged, "旁路帧不得残留过期美颜网格 (frame \(i))")
            }
            XCTAssertEqual(
                snap.appliedFrames + snap.bypassedFrames,
                i + 1,
                "每帧必须严格计入 applied 或 bypassed 之一"
            )

            switch phase {
            case "normal" where snap.state == .ready:
                normalApplied += 1
            case "rapid_move" where snap.state == .ready:
                rapidMoveApplied += 1
            case "occlusion" where i >= 41 && snap.state != .ready:
                occlusionClearedCount += 1
            case "left_frame" where i >= 54 && snap.state == .noFace:
                exitClearedCount += 1
            case "reentry" where snap.state == .ready:
                reentryApplied += 1
            default:
                break
            }

            records.append(FrameRecord(
                index: i,
                phase: phase,
                pts: pts,
                state: snap.state.rawValue,
                resultAgeMs: snap.resultAgeMilliseconds,
                appliedFrames: snap.appliedFrames,
                heldFrames: snap.heldFrames,
                bypassedFrames: snap.bypassedFrames,
                bypassReason: snap.lastBypassReason.rawValue,
                pixelsChanged: pixelsChanged,
                meanDiff: diff.meanDiff
            ))

            // Pace at ~30 FPS so async analysis worker runs realistically.
            Thread.sleep(forTimeInterval: 1.0 / 30.0)
        }

        let reportDir = URL(fileURLWithPath: "/tmp/srec-tracking-truth-report", isDirectory: true)
        try FileManager.default.createDirectory(at: reportDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(records).write(to: reportDir.appendingPathComponent("report.json"), options: .atomic)

        XCTAssertGreaterThanOrEqual(normalApplied, 12, "正常真人画面应稳定进入跟踪并实际套用美颜")
        XCTAssertGreaterThanOrEqual(rapidMoveApplied, 10, "快速转头/位移期间应持续跟脸套用美颜")
        XCTAssertGreaterThanOrEqual(occlusionClearedCount, 6, "遮挡人脸后应在短时间内停止假跟踪并旁路原画")
        XCTAssertGreaterThanOrEqual(exitClearedCount, 8, "离开画面后应切为未检测到人脸并零拷贝旁路")
        XCTAssertGreaterThanOrEqual(reentryApplied, 12, "重新进入画面后应迅速恢复跟踪并套用美颜")
    }

    func testRecordingRenderPipelineDecouplesCaptureQueueAndPreservesMonotonicOrder() throws {
        let captureQueueKey = DispatchSpecificKey<UInt8>()
        let captureQueue = DispatchQueue(label: "test.capture.session-queue")
        captureQueue.setSpecific(key: captureQueueKey, value: 1)

        final class SlowFaceProvider: CameraBeautyFaceProvider, @unchecked Sendable {
            let name = "Slow Stub Provider"
            let isAvailable = true
            func detect(in image: CIImage, context: CIContext, time: TimeInterval) -> [CameraBeautyRenderer.FaceRegion] {
                XCTAssertNil(DispatchQueue.getSpecific(key: captureQueueKeyForAssertion))
                return [
                    CameraBeautyRenderer.FaceRegion(
                        bounds: CGRect(x: 0.3, y: 0.25, width: 0.4, height: 0.5),
                        faceContour: [
                            CGPoint(x: 0.3, y: 0.5),
                            CGPoint(x: 0.5, y: 0.25),
                            CGPoint(x: 0.7, y: 0.5),
                            CGPoint(x: 0.5, y: 0.75),
                        ],
                        opacity: 1
                    ),
                ]
            }
            func reset() {}
            var captureQueueKeyForAssertion = DispatchSpecificKey<UInt8>()
        }

        let slowProvider = SlowFaceProvider()
        slowProvider.captureQueueKeyForAssertion = captureQueueKey
        let processor = CameraBeautyRecordingProcessor(
            settings: CameraBeautyPreset.cameraReady.settings,
            provider: slowProvider
        )
        let pipeline = CameraRecordingRenderPipeline(maxQueueResidence: 0.085)
        let requestID = UUID()

        final class DeliveryBox: @unchecked Sendable {
            private let lock = NSLock()
            var times: [TimeInterval] = []
            var renderedOffCaptureQueue = true
            func record(rawTime: TimeInterval, onRenderQueue: Bool) {
                lock.lock()
                if !onRenderQueue { renderedOffCaptureQueue = false }
                times.append(rawTime)
                lock.unlock()
            }
        }

        let deliveryBox = DeliveryBox()
        let flushed = expectation(description: "pipeline flushed on stop")

        var maxEnqueueLatencyMs = 0.0
        for index in 0..<24 {
            let pts = Double(index) / 30.0
            let sample = try makeSolidSampleBuffer(width: 640, height: 480, seconds: pts)
            let pb = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
            let layout = CameraPixelBufferLayout(pb)

            captureQueue.sync {
                let start = CACurrentMediaTime()
                pipeline.enqueue(
                    sampleBuffer: sample,
                    fallbackImageBuffer: pb,
                    fallbackLayout: layout,
                    rawTime: pts,
                    requestID: requestID,
                    processor: processor
                ) { delivered in
                    deliveryBox.record(
                        rawTime: delivered.rawTime,
                        onRenderQueue: CameraRecordingRenderPipeline.isOnRenderQueue
                    )
                }
                let elapsedMs = (CACurrentMediaTime() - start) * 1000
                maxEnqueueLatencyMs = max(maxEnqueueLatencyMs, elapsedMs)
            }
            Thread.sleep(forTimeInterval: 0.015)
        }

        pipeline.flushForStop(requestID: requestID) {
            flushed.fulfill()
        }
        wait(for: [flushed], timeout: 5.0)

        XCTAssertLessThan(maxEnqueueLatencyMs, 5.0, "采集队列入队不得同步等待美颜渲染")
        XCTAssertTrue(deliveryBox.renderedOffCaptureQueue, "录制美颜渲染必须在独立渲染队列执行")
        XCTAssertEqual(deliveryBox.times.count, 24, "拆出采集队列后不得丢帧")
        for i in 1..<deliveryBox.times.count {
            XCTAssertGreaterThan(deliveryBox.times[i], deliveryBox.times[i - 1], "录制输出时间戳必须严格单调递增")
        }
    }

    // MARK: - Helpers

    private func makeSolidSampleBuffer(width: Int, height: Int, seconds: TimeInterval) throws -> CMSampleBuffer {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        XCTAssertEqual(
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb),
            kCVReturnSuccess
        )
        let buffer = try XCTUnwrap(pb)
        return try wrapSampleBuffer(buffer, seconds: seconds)
    }

    private func wrapSampleBuffer(_ buffer: CVPixelBuffer, seconds: TimeInterval) throws -> CMSampleBuffer {
        var format: CMVideoFormatDescription?
        XCTAssertEqual(
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format),
            noErr
        )
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 90_000),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        XCTAssertEqual(
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: nil,
                imageBuffer: buffer,
                formatDescription: try XCTUnwrap(format),
                sampleTiming: &timing,
                sampleBufferOut: &sample
            ),
            noErr
        )
        return try XCTUnwrap(sample)
    }

    private func loadFixturePixelBuffers(path: String, maxFrames: Int) throws -> [CVPixelBuffer] {
        let asset = AVAsset(url: URL(fileURLWithPath: path))
        let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var buffers: [CVPixelBuffer] = []
        while let sample = output.copyNextSampleBuffer(), buffers.count < maxFrames {
            if let pb = CMSampleBufferGetImageBuffer(sample) {
                buffers.append(pb)
            }
        }
        return buffers
    }

    private func transformFrame(
        _ source: CVPixelBuffer,
        dxFraction: Double,
        occludeFace: Bool,
        backgroundOnly: Bool,
        context: CIContext
    ) throws -> CVPixelBuffer {
        let width = CVPixelBufferGetWidth(source)
        let height = CVPixelBufferGetHeight(source)
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        let base = CIImage(cvPixelBuffer: source)
        let composed: CIImage

        if backgroundOnly {
            // Crop left background strip and stretch to canvas so no human face exists.
            let strip = CGRect(x: 0, y: 0, width: max(Double(width) * 0.14, 16), height: Double(height))
            composed = base
                .cropped(to: strip)
                .clampedToExtent()
                .transformed(by: CGAffineTransform(scaleX: Double(width) / strip.width, y: 1))
                .cropped(to: extent)
        } else {
            let dx = Double(width) * dxFraction
            var shifted = base
                .clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: dx, y: 0))
                .cropped(to: extent)
            if occludeFace {
                // Cover the central face zone with a neutral gray card.
                let block = CGRect(
                    x: Double(width) * 0.25,
                    y: Double(height) * 0.05,
                    width: Double(width) * 0.55,
                    height: Double(height) * 0.85
                )
                let card = CIImage(color: CIColor(red: 0.22, green: 0.23, blue: 0.25, alpha: 1))
                    .cropped(to: block)
                shifted = card.composited(over: shifted).cropped(to: extent)
            }
            composed = shifted
        }

        var out: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        XCTAssertEqual(
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &out),
            kCVReturnSuccess
        )
        let target = try XCTUnwrap(out)
        context.render(composed, to: target, bounds: extent, colorSpace: CGColorSpaceCreateDeviceRGB())
        return target
    }

    private func pixelDifferenceStats(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> (changedPixels: Int, meanDiff: Double) {
        if a === b { return (0, 0) }
        CVPixelBufferLockBaseAddress(a, .readOnly)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
            CVPixelBufferUnlockBaseAddress(a, .readOnly)
        }
        guard let pa = CVPixelBufferGetBaseAddress(a)?.assumingMemoryBound(to: UInt8.self),
              let pb = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else {
            return (0, 0)
        }
        let width = min(CVPixelBufferGetWidth(a), CVPixelBufferGetWidth(b))
        let height = min(CVPixelBufferGetHeight(a), CVPixelBufferGetHeight(b))
        let strideA = CVPixelBufferGetBytesPerRow(a)
        let strideB = CVPixelBufferGetBytesPerRow(b)
        var changed = 0
        var sum = 0.0
        for y in 0..<height {
            let rowA = pa + y * strideA
            let rowB = pb + y * strideB
            for x in 0..<width {
                let idx = x * 4
                let d = max(
                    abs(Int(rowA[idx]) - Int(rowB[idx])),
                    abs(Int(rowA[idx + 1]) - Int(rowB[idx + 1])),
                    abs(Int(rowA[idx + 2]) - Int(rowB[idx + 2]))
                )
                if d > 1 { changed += 1 }
                sum += Double(d)
            }
        }
        return (changed, sum / Double(max(width * height, 1)))
    }
}
