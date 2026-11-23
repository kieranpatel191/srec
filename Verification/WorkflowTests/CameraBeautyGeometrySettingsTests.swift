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

    func testBlankFrameDetectionFallsBackSafely() {
        let blank = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        let result = CameraBeautyRenderer.detectFaces(in: blank, context: CIContext(options: [.cacheIntermediates: false]))
        XCTAssertTrue(result.isEmpty)
    }
}
