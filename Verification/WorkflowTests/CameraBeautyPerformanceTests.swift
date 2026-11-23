import AVFoundation
import CoreImage
import XCTest
@testable import SRECApp
@testable import RecorderCore

final class CameraBeautyPerformanceTests: XCTestCase {
    func testRecordingBeautyFrameBudgetOnRealCameraFixture() throws {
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

        let processor = CameraBeautyRecordingProcessor(settings: CameraBeautyPreset.cameraReady.settings)
        var durations: [Double] = []
        var changedFrames = 0
        var count = 0
        while let sample = output.copyNextSampleBuffer(), count < 30 {
            let started = CACurrentMediaTime()
            let processed = processor.process(sample)
            durations.append((CACurrentMediaTime() - started) * 1000)
            if let source = CMSampleBufferGetImageBuffer(sample),
               let beauty = processed.flatMap(CMSampleBufferGetImageBuffer),
               pixelsDiffer(source, beauty) {
                changedFrames += 1
            }
            count += 1
            // Exercise the same cadence as the 28–30 fps capture callback so
            // the asynchronous analysis worker has a realistic chance to
            // deliver a mesh result.
            Thread.sleep(forTimeInterval: 1.0 / 30.0)
        }
        XCTAssertGreaterThanOrEqual(durations.count, 12)
        let sorted = durations.sorted()
        let p50 = sorted[sorted.count / 2]
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.95))]
        print(String(format: "camera beauty recording budget: frames=%d p50=%.1fms p95=%.1fms max=%.1fms",
                     durations.count, p50, p95, sorted.last ?? 0))
        print("camera beauty recording changed frames: \(changedFrames)/\(count)")
        XCTAssertLessThan(p95, 100, "同步录制美颜超过 100ms/帧，应回退到异步最新帧路径")
        XCTAssertGreaterThan(Double(changedFrames) / Double(max(count, 1)), 0.50,
                             "录制节奏下美颜没有持续作用于输出帧")
    }

    private func pixelsDiffer(_ first: CVPixelBuffer, _ second: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPixelFormatType(first) == CVPixelBufferGetPixelFormatType(second),
              CVPixelBufferGetWidth(first) == CVPixelBufferGetWidth(second),
              CVPixelBufferGetHeight(first) == CVPixelBufferGetHeight(second) else { return true }
        CVPixelBufferLockBaseAddress(first, .readOnly)
        CVPixelBufferLockBaseAddress(second, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(second, .readOnly)
            CVPixelBufferUnlockBaseAddress(first, .readOnly)
        }
        guard let a = CVPixelBufferGetBaseAddress(first), let b = CVPixelBufferGetBaseAddress(second) else { return true }
        let bytes = min(CVPixelBufferGetBytesPerRow(first), CVPixelBufferGetBytesPerRow(second))
            * CVPixelBufferGetHeight(first)
        let lhs = a.assumingMemoryBound(to: UInt8.self)
        let rhs = b.assumingMemoryBound(to: UInt8.self)
        for index in stride(from: 0, to: bytes, by: 16) where abs(Int(lhs[index]) - Int(rhs[index])) > 1 {
            return true
        }
        return false
    }
}
