import AVFoundation
import CoreImage
import XCTest
@testable import SRECApp

final class CameraBeautyVideoQualityTests: XCTestCase {
    func testRealCameraVideoContinuityAndTimestampContract() throws {
        guard let path = ProcessInfo.processInfo.environment["SREC_REAL_CAMERA_FIXTURE"], !path.isEmpty else {
            throw XCTSkip("SREC_REAL_CAMERA_FIXTURE required")
        }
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

        let tracker = CameraBeautyTracker()
        var frameCount = 0
        var faceFrames = 0
        var meshFrames = 0
        var meshPoints = 0
        var movements: [Double] = []
        var previousBounds: CGRect?
        var previousTime: TimeInterval?
        var timestampsMonotonic = true
        var analysisDurations: [Double] = []

        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let image = CIImage(cvPixelBuffer: buffer)
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if let previousTime, time <= previousTime { timestampsMonotonic = false }
            previousTime = time

            let started = CACurrentMediaTime()
            let regions = tracker.regions(
                for: image,
                frame: CameraBeautyFrame(tracker: tracker, time: time)
            )
            analysisDurations.append((CACurrentMediaTime() - started) * 1000)
            frameCount += 1
            guard let region = regions.max(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }) else {
                previousBounds = nil
                continue
            }
            faceFrames += 1
            let pointCount = region.mesh.leftEye.count + region.mesh.rightEye.count
                + region.mesh.leftEyebrow.count + region.mesh.rightEyebrow.count
                + region.mesh.nose.count + region.mesh.noseCrest.count
                + region.mesh.lips.count + region.mesh.contour.count
            meshPoints += pointCount
            if pointCount >= 50 { meshFrames += 1 }
            if let previousBounds {
                let size = max(previousBounds.width, previousBounds.height, region.bounds.width,
                               region.bounds.height, 0.001)
                movements.append(hypot(region.bounds.midX - previousBounds.midX,
                                       region.bounds.midY - previousBounds.midY) / size)
            }
            previousBounds = region.bounds
        }

        let hitRate = Double(faceFrames) / Double(max(frameCount, 1))
        let meshContinuity = Double(meshFrames) / Double(max(faceFrames, 1))
        let sortedMovements = movements.sorted()
        let jitterP95 = sortedMovements.isEmpty
            ? 0
            : sortedMovements[min(sortedMovements.count - 1,
                                  Int(Double(sortedMovements.count - 1) * 0.95))]
        let sortedAnalysis = analysisDurations.sorted()
        let analysisP95 = sortedAnalysis.isEmpty
            ? 0
            : sortedAnalysis[min(sortedAnalysis.count - 1,
                                 Int(Double(sortedAnalysis.count - 1) * 0.95))]
        let report: [String: Any] = [
            "fixture": path,
            "frameCount": frameCount,
            "faceHitRate": hitRate,
            "meshContinuity": meshContinuity,
            "averageMeshPoints": Double(meshPoints) / Double(max(faceFrames, 1)),
            "bboxJitterP95": jitterP95,
            "analysisP95Milliseconds": analysisP95,
            "timestampsMonotonic": timestampsMonotonic,
        ]
        let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
            .appendingPathComponent("srec-real-camera-aaa", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let json = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try json.write(to: directory.appendingPathComponent("quality-report.json"), options: .atomic)
        print(String(data: json, encoding: .utf8) ?? "")

        XCTAssertGreaterThanOrEqual(frameCount, 50)
        XCTAssertGreaterThan(hitRate, 0.85, "真人视频人脸连续命中率过低")
        XCTAssertGreaterThan(meshContinuity, 0.80, "Face Mesh 连续率过低")
        XCTAssertLessThan(jitterP95, 0.15, "人脸框抖动超过实时美颜可接受范围")
        XCTAssertTrue(timestampsMonotonic, "输入视频时间戳不连续")
    }
}
