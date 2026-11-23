import XCTest
@testable import RecorderCore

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
}
