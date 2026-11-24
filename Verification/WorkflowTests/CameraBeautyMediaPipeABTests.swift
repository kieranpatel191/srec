import AVFoundation
import CoreImage
import CoreVideo
import XCTest
@testable import SRECApp

#if canImport(MediaPipeTasksVisionFaceLandmarker)
import MediaPipeTasksVisionFaceLandmarker
#endif

final class CameraBeautyMediaPipeABTests: XCTestCase {
    func testMediaPipeAndVisionOnTheSameRealCameraVideo() throws {
        guard let path = ProcessInfo.processInfo.environment["SREC_REAL_CAMERA_FIXTURE"], !path.isEmpty else {
            throw XCTSkip("SREC_REAL_CAMERA_FIXTURE required")
        }
#if canImport(MediaPipeTasksVisionFaceLandmarker)
        guard MediaPipeFaceTrackingSupport.isAvailable else {
            throw XCTSkip("MediaPipe face tracking is unavailable for this architecture")
        }

        let configuration = FaceLandmarkTrackingConfiguration(
            numberOfFaces: 1,
            minimumDetectionConfidence: 0.5,
            minimumPresenceConfidence: 0.5,
            minimumTrackingConfidence: 0.5,
            outputsBlendShapes: true,
            outputsTransform: true,
            inferenceBackend: .cpu
        )
        let mediaPipe = try MediaPipeFaceTrackingFactory.makeTracker(configuration: configuration)
        let vision = CameraBeautyTracker()
        let asset = AVAsset(url: URL(fileURLWithPath: path))
        guard let track = asset.tracks(withMediaType: .video).first else {
            return XCTFail("no video")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())

        var frameCount = 0
        var visionFaces = 0
        var mediaPipeFaces = 0
        var landmarksCount = 0
        var blendshapeCount = 0
        var transformCount = 0
        var visionDurations: [Double] = []
        var mediaPipeDurations: [Double] = []
        var mediaPipeJitter: [Double] = []
        var previousMediaPipeBounds: CGRect?
        var previousMediaPipeFrameIndex: Int?
        var meshContinuityFrames = 0
        var meshContinuityCandidates = 0
        var lastTimestampMilliseconds = -1
        var previousInputTime: TimeInterval?
        var timestampsMonotonic = true

        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if let previousInputTime, time <= previousInputTime { timestampsMonotonic = false }
            previousInputTime = time
            let timestampMilliseconds = max(lastTimestampMilliseconds + 1, Int((time * 1000).rounded()))
            if timestampMilliseconds <= lastTimestampMilliseconds { timestampsMonotonic = false }
            lastTimestampMilliseconds = timestampMilliseconds

            let visionStarted = CACurrentMediaTime()
            let visionRegions = vision.regions(
                for: CIImage(cvPixelBuffer: buffer),
                frame: CameraBeautyFrame(tracker: vision, time: time)
            )
            visionDurations.append((CACurrentMediaTime() - visionStarted) * 1000)
            if !visionRegions.isEmpty { visionFaces += 1 }

            let mediaPipeStarted = CACurrentMediaTime()
            let result = try mediaPipe.detect(
                in: buffer,
                timestampInMilliseconds: timestampMilliseconds
            )
            mediaPipeDurations.append((CACurrentMediaTime() - mediaPipeStarted) * 1000)
            guard let face = result.faces.first else {
                frameCount += 1
                previousMediaPipeBounds = nil
                previousMediaPipeFrameIndex = nil
                continue
            }
            mediaPipeFaces += 1
            landmarksCount += face.landmarks.count
            blendshapeCount = max(blendshapeCount, face.blendShapes.count)
            if face.transform != nil { transformCount += 1 }
            if previousMediaPipeFrameIndex == frameCount - 1 {
                meshContinuityCandidates += 1
                if face.landmarks.count >= 478 { meshContinuityFrames += 1 }
            }
            let bounds = face.landmarks.reduce(into: CGRect.null) { partial, point in
                let rect = CGRect(x: CGFloat(point.x), y: CGFloat(point.y), width: 0, height: 0)
                partial = partial.isNull ? rect : partial.union(rect)
            }
            if let previous = previousMediaPipeBounds, !bounds.isNull {
                let scale = max(previous.width, previous.height, bounds.width, bounds.height, 0.001)
                mediaPipeJitter.append(hypot(previous.midX - bounds.midX, previous.midY - bounds.midY) / scale)
            }
            previousMediaPipeBounds = bounds
            previousMediaPipeFrameIndex = frameCount
            frameCount += 1
        }

        let visionHitRate = Double(visionFaces) / Double(max(frameCount, 1))
        let mediaPipeHitRate = Double(mediaPipeFaces) / Double(max(frameCount, 1))
        let averageLandmarks = Double(landmarksCount) / Double(max(mediaPipeFaces, 1))
        let meshContinuityRate = Double(meshContinuityFrames) / Double(max(meshContinuityCandidates, 1))
        let p50Vision = percentile(visionDurations, 0.50)
        let p95Vision = percentile(visionDurations, 0.95)
        let p50MediaPipe = percentile(mediaPipeDurations, 0.50)
        let p95MediaPipe = percentile(mediaPipeDurations, 0.95)
        let p95Jitter = percentile(mediaPipeJitter, 0.95)
        let report: [String: Any] = [
            "fixture": path,
            "frameCount": frameCount,
            "vision": [
                "faceHitRate": visionHitRate,
                "analysisP50Milliseconds": p50Vision,
                "analysisP95Milliseconds": p95Vision,
            ],
            "mediaPipe": [
                "faceHitRate": mediaPipeHitRate,
                "averageLandmarks": averageLandmarks,
                "blendshapeCount": blendshapeCount,
                "transformFrames": transformCount,
                "meshContinuityRate": meshContinuityRate,
                "meshContinuityFrames": meshContinuityFrames,
                "meshContinuityCandidates": meshContinuityCandidates,
                "analysisP50Milliseconds": p50MediaPipe,
                "analysisP95Milliseconds": p95MediaPipe,
                "bboxJitterP95": p95Jitter,
                "realtimeAt30FPS": p95MediaPipe <= 33.3,
            ],
            "timestampsMonotonic": timestampsMonotonic,
            "visionFallbackAvailable": CameraBeautyFaceProviderFactory.make(mode: .vision) == nil,
        ]
        let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
            .appendingPathComponent("srec-real-camera-mediapipe-ab", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let json = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try json.write(to: directory.appendingPathComponent("report.json"), options: .atomic)
        print(String(data: json, encoding: .utf8) ?? "")

        XCTAssertGreaterThanOrEqual(frameCount, 50)
        XCTAssertGreaterThan(mediaPipeHitRate, 0.85, "MediaPipe 真人视频人脸命中率过低")
        XCTAssertGreaterThanOrEqual(averageLandmarks, 470, "没有得到 478 点 Face Mesh")
        XCTAssertGreaterThanOrEqual(blendshapeCount, 52, "没有得到完整 blendshape 输出")
        XCTAssertEqual(transformCount, mediaPipeFaces, "Face Landmarker 变换矩阵输出不完整")
        XCTAssertGreaterThanOrEqual(meshContinuityRate, 0.95, "Face Mesh 连续率过低")
        XCTAssertLessThan(p50MediaPipe, 33.3, "MediaPipe CPU 中位分析超过 30fps 帧预算")
        XCTAssertLessThan(p95MediaPipe, 100, "MediaPipe CPU 分析超过实时回退预算")
        XCTAssertLessThan(p95Jitter, 0.15, "MediaPipe 人脸框抖动过大")
        XCTAssertTrue(timestampsMonotonic)
        XCTAssertTrue(CameraBeautyFaceProviderFactory.make(mode: .vision) == nil,
                      "Vision 回退路径没有保留")
#else
        throw XCTSkip("MediaPipeTasksVisionFaceLandmarker is not linked in this build")
#endif
    }

    func testSRECProviderPathPreservesHighDensityFaceRegion() throws {
        guard let path = ProcessInfo.processInfo.environment["SREC_REAL_CAMERA_FIXTURE"], !path.isEmpty else {
            throw XCTSkip("SREC_REAL_CAMERA_FIXTURE required")
        }
#if canImport(MediaPipeTasksVisionFaceLandmarker)
        guard MediaPipeFaceTrackingSupport.isAvailable else {
            throw XCTSkip("MediaPipe face tracking is unavailable for this architecture")
        }
        XCTAssertEqual(CameraBeautyFaceProviderFactory.make(mode: .vision)?.name, nil)
        XCTAssertEqual(CameraBeautyFaceProviderFactory.make(mode: .automatic)?.name,
                       "MediaPipe Face Mesh · 478")
        XCTAssertEqual(CameraBeautyFaceProviderFactory.make(mode: .mediapipe)?.name,
                       "MediaPipe Face Mesh · 478")
        let provider = CameraBeautyMediaPipeProvider()
        XCTAssertTrue(provider.isAvailable)
        let asset = AVAsset(url: URL(fileURLWithPath: path))
        guard let track = asset.tracks(withMediaType: .video).first else { return XCTFail("no video") }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        let context = CIContext(options: [.cacheIntermediates: false])
        var frameCount = 0
        var faceCount = 0
        var maxLandmarks = 0
        var maxBlendShapes = 0
        var durations: [Double] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let started = CACurrentMediaTime()
            let regions = provider.detect(
                in: CIImage(cvPixelBuffer: buffer),
                context: context,
                time: CMSampleBufferGetPresentationTimeStamp(sample).seconds
            )
            durations.append((CACurrentMediaTime() - started) * 1000)
            frameCount += 1
            faceCount += regions.count
            for region in regions {
                maxLandmarks = max(maxLandmarks, region.landmarkPoints.count)
                maxLandmarks = max(maxLandmarks, region.mesh.densePoints.count)
                maxBlendShapes = max(maxBlendShapes, region.blendShapes.count)
            }
        }
        XCTAssertGreaterThanOrEqual(frameCount, 50)
        XCTAssertGreaterThan(Double(faceCount) / Double(max(frameCount, 1)), 0.85)
        XCTAssertEqual(maxLandmarks, 478)
        XCTAssertGreaterThanOrEqual(maxBlendShapes, 52)
        XCTAssertLessThan(percentile(durations, 0.95), 100)
#else
        throw XCTSkip("MediaPipeTasksVisionFaceLandmarker is not linked in this build")
#endif
    }

    private func percentile(_ values: [Double], _ fraction: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * fraction))]
    }
}
