import AVFoundation
import CoreImage
import ImageIO
import XCTest
@testable import SRECApp
@testable import RecorderCore

final class CameraBeautyRealFixtureTests: XCTestCase {
    func testRealCameraFixtureRunsThroughMeshMaskAndTexturePipeline() throws {
        guard let fixturePath = ProcessInfo.processInfo.environment["SREC_REAL_CAMERA_FIXTURE"],
              !fixturePath.isEmpty else {
            throw XCTSkip("设置 SREC_REAL_CAMERA_FIXTURE 后运行真人镜头验收")
        }
        let fixture = URL(fileURLWithPath: fixturePath)
        let asset = AVAsset(url: fixture)
        guard let track = asset.tracks(withMediaType: .video).first else {
            return XCTFail("真人镜头没有视频轨道")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        XCTAssertTrue(reader.startReading())

        let context = CIContext(options: [.cacheIntermediates: false])
        let tracker = CameraBeautyTracker()
        let settings = CameraBeautySettings(captureMode: .beauty, smoothing: 0.22,
                                            whitening: 0.08, faceSlimming: 0.18,
                                            eyeEnlarge: 0.10, nasolabialSoftening: 0.12)
        let reportDirectory = URL(fileURLWithPath: fixturePath).deletingLastPathComponent()
            .appendingPathComponent("srec-real-camera-0.13", isDirectory: true)
        try? FileManager.default.createDirectory(at: reportDirectory, withIntermediateDirectories: true)

        var frameCount = 0
        var faceFrames = 0
        var meshPoints = 0
        var savedDetectedFrame = false
        while let sample = output.copyNextSampleBuffer(), frameCount < 12 {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let image = CIImage(cvPixelBuffer: pixelBuffer)
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let regions = tracker.regions(for: image, frame: CameraBeautyFrame(tracker: tracker, time: time))
            faceFrames += regions.isEmpty ? 0 : 1
            meshPoints = max(meshPoints, regions.reduce(0) { total, region in
                total + region.mesh.leftEye.count + region.mesh.rightEye.count
                    + region.mesh.leftEyebrow.count + region.mesh.rightEyebrow.count
                    + region.mesh.nose.count + region.mesh.noseCrest.count
                    + region.mesh.lips.count + region.mesh.contour.count
            })
            let beauty = CameraBeautyRenderer.apply(to: image, settings: settings, regions: regions)
            if frameCount == 0 {
                try writePNG(context.createCGImage(image, from: image.extent),
                             to: reportDirectory.appendingPathComponent("original.png"))
                try writePNG(context.createCGImage(beauty, from: beauty.extent),
                             to: reportDirectory.appendingPathComponent("beauty.png"))
            }
            if !regions.isEmpty && !savedDetectedFrame {
                try writePNG(context.createCGImage(image, from: image.extent),
                             to: reportDirectory.appendingPathComponent("original-detected.png"))
                try writePNG(context.createCGImage(beauty, from: beauty.extent),
                             to: reportDirectory.appendingPathComponent("beauty-detected.png"))
                savedDetectedFrame = true
            }
            frameCount += 1
        }

        XCTAssertGreaterThan(frameCount, 0)
        XCTAssertGreaterThan(faceFrames, 0, "真人镜头应至少有一帧检测到人脸")
        XCTAssertGreaterThan(meshPoints, 0, "真人镜头应输出 Face Mesh 点集")
        let report: [String: Any] = [
            "fixture": fixture.path,
            "frames": frameCount,
            "faceFrames": faceFrames,
            "meshPoints": meshPoints,
            "status": "passed"
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: reportDirectory.appendingPathComponent("report.json"), options: .atomic)
    }

    private func writePNG(_ image: CGImage?, to url: URL) throws {
        guard let image else { throw NSError(domain: "SRECRealCameraFixture", code: 1) }
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw NSError(domain: "SRECRealCameraFixture", code: 2)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "SRECRealCameraFixture", code: 3)
        }
    }
}
