import AVFoundation
import CoreImage
import XCTest
@testable import RecorderCore
@testable import SRECApp

final class CameraBeautyGeometrySettingsTests: XCTestCase {
    func testGeometryValuesRoundTripAndEnableBeautyMode() throws {
        let settings = CameraBeautySettings(
            captureMode: .beauty,
            faceSlimming: 0.35,
            jawline: 0.2,
            eyeEnlarge: 0.15,
            noseWidth: 0.1,
            lipFullness: 0.12,
            nasolabialSoftening: 0.25,
            browEyeDistance: 0.1,
            chinLength: 0.2
        )
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(CameraBeautySettings.self, from: data)
        XCTAssertEqual(decoded, settings)
        XCTAssertTrue(decoded.isEnabled)
    }

    func testLegacyBeautyPayloadKeepsNewGeometryNeutral() throws {
        let data = Data(#"{"smoothing":0.3,"whitening":0.1}"#.utf8)
        let settings = try JSONDecoder().decode(CameraBeautySettings.self, from: data)
        XCTAssertEqual(settings.captureMode, .beauty)
        XCTAssertEqual(settings.faceSlimming, 0)
        XCTAssertEqual(settings.nasolabialSoftening, 0)
        XCTAssertEqual(settings.browEyeDistance, 0)
        XCTAssertEqual(settings.chinLength, 0)
    }

    func testPresetsIncludeSubtleGeometry() {
        XCTAssertGreaterThan(CameraBeautyPreset.natural.settings.faceSlimming, 0)
        XCTAssertGreaterThan(CameraBeautyPreset.cameraReady.settings.eyeEnlarge, 0)
        XCTAssertTrue(CameraBeautyPreset.cameraReady.settings.matches(.cameraReady))
    }

    func testRendererKeepsFiniteNonZeroOriginExtent() {
        let sourceExtent = CGRect(x: 10, y: 20, width: 120, height: 96)
        let source = CIImage(color: CIColor(red: 0.45, green: 0.35, blue: 0.3)).cropped(to: sourceExtent)
        let region = CameraBeautyRenderer.FaceRegion(
            bounds: CGRect(x: 0.2, y: 0.18, width: 0.6, height: 0.68),
            protectedRegions: [
                CGRect(x: 0.30, y: 0.58, width: 0.12, height: 0.06),
                CGRect(x: 0.58, y: 0.58, width: 0.12, height: 0.06),
                CGRect(x: 0.29, y: 0.67, width: 0.13, height: 0.04),
                CGRect(x: 0.58, y: 0.67, width: 0.13, height: 0.04),
                CGRect(x: 0.42, y: 0.35, width: 0.16, height: 0.08),
            ],
            landmarks: [CGRect(x: 0.44, y: 0.48, width: 0.08, height: 0.08)],
            faceContour: [
                CGPoint(x: 0.24, y: 0.48), CGPoint(x: 0.28, y: 0.72),
                CGPoint(x: 0.40, y: 0.84), CGPoint(x: 0.60, y: 0.84),
                CGPoint(x: 0.72, y: 0.72), CGPoint(x: 0.76, y: 0.48),
                CGPoint(x: 0.60, y: 0.20), CGPoint(x: 0.40, y: 0.20)
            ]
        )
        let settings = CameraBeautySettings(captureMode: .beauty, faceSlimming: 0.25,
                                            eyeEnlarge: 0.2, noseWidth: 0.15,
                                            lipFullness: 0.18, chinLength: 0.12)
        let output = CameraBeautyRenderer.apply(to: source, settings: settings, regions: [region])
        XCTAssertEqual(output.extent, sourceExtent)
        XCTAssertNotNil(CIContext(options: [.cacheIntermediates: false]).createCGImage(output, from: sourceExtent))
    }

    func testRendererAcceptsLocalMeshFeaturePoints() {
        let extent = CGRect(x: 0, y: 0, width: 160, height: 120)
        let source = CIImage(color: CIColor(red: 0.55, green: 0.39, blue: 0.31)).cropped(to: extent)
        let bounds = CGRect(x: 0.20, y: 0.16, width: 0.60, height: 0.70)
        let mesh = CameraBeautyRenderer.FacialMesh(
            leftEye: [CGPoint(x: 0.31, y: 0.57), CGPoint(x: 0.36, y: 0.57), CGPoint(x: 0.335, y: 0.59)],
            rightEye: [CGPoint(x: 0.64, y: 0.57), CGPoint(x: 0.69, y: 0.57), CGPoint(x: 0.665, y: 0.59)],
            leftEyebrow: [CGPoint(x: 0.30, y: 0.65), CGPoint(x: 0.37, y: 0.66)],
            rightEyebrow: [CGPoint(x: 0.63, y: 0.66), CGPoint(x: 0.70, y: 0.65)],
            nose: [CGPoint(x: 0.47, y: 0.46), CGPoint(x: 0.53, y: 0.46)],
            lips: [CGPoint(x: 0.44, y: 0.35), CGPoint(x: 0.56, y: 0.35)],
            contour: [CGPoint(x: 0.24, y: 0.46), CGPoint(x: 0.31, y: 0.22),
                      CGPoint(x: 0.50, y: 0.16), CGPoint(x: 0.69, y: 0.22),
                      CGPoint(x: 0.76, y: 0.46), CGPoint(x: 0.68, y: 0.78),
                      CGPoint(x: 0.32, y: 0.78)])
        let region = CameraBeautyRenderer.FaceRegion(bounds: bounds,
                                                     faceContour: mesh.contour,
                                                     mesh: mesh)
        let settings = CameraBeautySettings(captureMode: .beauty, faceSlimming: 0.3,
                                            eyeEnlarge: 0.25, noseWidth: 0.15,
                                            lipFullness: 0.2, browEyeDistance: 0.1)
        let output = CameraBeautyRenderer.apply(to: source, settings: settings, regions: [region])
        XCTAssertEqual(output.extent, extent)
        XCTAssertNotNil(CIContext(options: [.cacheIntermediates: false]).createCGImage(output, from: extent))
    }

    func testAnalysisPreviewUses640PixelLongSide() {
        let source = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 900))
        let preview = CameraBeautyRenderer.analysisImage(source)
        XCTAssertEqual(preview.extent.width, 640, accuracy: 0.5)
        XCTAssertEqual(preview.extent.height, 360, accuracy: 0.5)
    }

    func testRectangleFallbackAddsOnlyMissingFaceRegions() {
        let known = CameraBeautyRenderer.FaceRegion(bounds: CGRect(x: 0.1, y: 0.1, width: 0.25, height: 0.25))
        let merged = CameraBeautyRenderer.mergeRectangleFallback([
            CGRect(x: 0.11, y: 0.11, width: 0.24, height: 0.24),
            CGRect(x: 0.62, y: 0.2, width: 0.2, height: 0.3)
        ], with: [known])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[1].protectedRegions.count, 0)
        XCTAssertEqual(merged[1].faceContour.count, 0)
    }

    func testMeshTrackingFollowsFaceBoundsAndStaysFinite() {
        var continuity = CameraBeautyContinuity()
        let firstBounds = CGRect(x: 0.20, y: 0.20, width: 0.40, height: 0.56)
        let firstMesh = CameraBeautyRenderer.FacialMesh(
            leftEye: [CGPoint(x: 0.30, y: 0.52), CGPoint(x: 0.34, y: 0.52)],
            rightEye: [CGPoint(x: 0.46, y: 0.52), CGPoint(x: 0.50, y: 0.52)],
            contour: [CGPoint(x: 0.24, y: 0.28), CGPoint(x: 0.56, y: 0.28)])
        _ = continuity.update(at: 0, detected: [
            CameraBeautyRenderer.FaceRegion(bounds: firstBounds, mesh: firstMesh)
        ])

        let nextBounds = CGRect(x: 0.30, y: 0.22, width: 0.36, height: 0.50)
        let nextMesh = CameraBeautyRenderer.FacialMesh(
            leftEye: [CGPoint(x: 0.38, y: 0.55), CGPoint(x: 0.42, y: 0.55)],
            rightEye: [CGPoint(x: 0.52, y: 0.55), CGPoint(x: 0.56, y: 0.55)],
            contour: [CGPoint(x: 0.33, y: 0.30), CGPoint(x: 0.63, y: 0.30)])
        let tracks = continuity.update(at: 1.0 / 30.0, detected: [
            CameraBeautyRenderer.FaceRegion(bounds: nextBounds, mesh: nextMesh)
        ])
        guard let region = tracks.first?.region else {
            return XCTFail("mesh track should survive a normal detection update")
        }
        XCTAssertEqual(region.mesh.leftEye.count, 2)
        XCTAssertEqual(region.mesh.contour.count, 2)
        for point in region.mesh.leftEye + region.mesh.rightEye + region.mesh.contour {
            XCTAssertTrue(point.x.isFinite && point.y.isFinite)
            XCTAssertGreaterThanOrEqual(point.x, nextBounds.minX - 0.05)
            XCTAssertLessThanOrEqual(point.x, nextBounds.maxX + 0.05)
            XCTAssertGreaterThanOrEqual(point.y, nextBounds.minY - 0.05)
            XCTAssertLessThanOrEqual(point.y, nextBounds.maxY + 0.05)
        }
    }

    func testBlankFrameDetectionFallsBackSafely() {
        let blank = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        let result = CameraBeautyRenderer.detectFaces(in: blank, context: CIContext(options: [.cacheIntermediates: false]))
        XCTAssertTrue(result.isEmpty)
    }

    func testAnalysisWorkerPublishesNoFaceDiagnostics() throws {
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        var pixelBuffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 320, 180,
                                           kCVPixelFormatType_32BGRA,
                                           attributes as CFDictionary, &pixelBuffer), kCVReturnSuccess)
        guard let pixelBuffer else { return XCTFail("pixel buffer") }
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil,
                                                                      imageBuffer: pixelBuffer,
                                                                      formatDescriptionOut: &format), noErr)
        guard let format else { return XCTFail("format") }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: .zero,
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: nil,
                                                                 imageBuffer: pixelBuffer,
                                                                 formatDescription: format,
                                                                 sampleTiming: &timing,
                                                                 sampleBufferOut: &sample), noErr)
        guard let sample else { return XCTFail("sample") }

        let worker = CameraBeautyAnalysisWorker()
        let expectation = expectation(description: "worker diagnostics")
        worker.setDiagnosticsHandler { snapshot in
            if snapshot.state == .noFace && snapshot.processedFrames > 0 { expectation.fulfill() }
        }
        worker.enqueue(sample, time: 0)
        wait(for: [expectation], timeout: 2)
    }
}
