import Foundation
import RecorderCore
import XCTest

final class CameraBeautySettingsTests: XCTestCase {
    func testLegacyBeautySettingsRemainEnabledWhenModeWasNotPersisted() throws {
        let legacy = Data(#"{"smoothing":0.35,"whitening":0.12}"#.utf8)
        let settings = try JSONDecoder().decode(CameraBeautySettings.self, from: legacy)

        XCTAssertEqual(settings.captureMode, .beauty)
        XCTAssertTrue(settings.isEnabled)
    }

    func testOriginalModeKeepsPreferencesWithoutApplyingThem() {
        let settings = CameraBeautySettings(captureMode: .beauty, smoothing: 0.3, whitening: 0.1)
        let original = settings.withCaptureMode(.original)

        XCTAssertEqual(original.smoothing, settings.smoothing, accuracy: 0.0001)
        XCTAssertEqual(original.whitening, settings.whitening, accuracy: 0.0001)
        XCTAssertFalse(original.isEnabled)
    }

    func testPresetsHaveTwoSimpleCaptureChoices() {
        let natural = CameraBeautyPreset.natural.settings
        let cameraReady = CameraBeautyPreset.cameraReady.settings

        XCTAssertTrue(natural.isEnabled)
        XCTAssertTrue(cameraReady.isEnabled)
        XCTAssertLessThan(natural.smoothing, cameraReady.smoothing)
        XCTAssertLessThan(natural.whitening, cameraReady.whitening)
        XCTAssertTrue(cameraReady.matches(.cameraReady))
        XCTAssertFalse(cameraReady.matches(.natural))
    }

    func testPresetsIncludeAdvancedToneControls() throws {
        let settings = CameraBeautyPreset.cameraReady.settings
        XCTAssertGreaterThan(settings.brightness, 0)
        XCTAssertGreaterThan(settings.warmth, 0)
        XCTAssertGreaterThan(settings.contrast, 0)
        XCTAssertGreaterThan(settings.clarity, 0)

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(CameraBeautySettings.self, from: data)
        XCTAssertEqual(decoded, settings)
    }

    func testCaptureConfigurationPersistsBeautyMode() throws {
        var configuration = CaptureConfiguration(recordsCamera: true)
        configuration.cameraBeautyMode = .beauty
        let encoded = try JSONEncoder().encode(configuration)
        let decoded = try JSONDecoder().decode(CaptureConfiguration.self, from: encoded)

        XCTAssertEqual(decoded.cameraBeautyMode, .beauty)
        XCTAssertTrue(decoded.recordsCamera)
    }
}
