import XCTest
import CoreMedia
import RecorderCore
@testable import SRECApp

final class RecordingPreferencesTests: XCTestCase {
    func testOptionalPointerPermissionAndDeviceOnlyMode() {
        var flow = PermissionTourFlow(access: .init(screen: false, accessibility: false), isReview: false)
        XCTAssertEqual(flow.primaryAction, .openSettings(.screen))
        flow.openedSettings(for: .screen)
        flow.returnedFromSettings(access: .init(screen: true, accessibility: false))
        XCTAssertEqual(flow.primaryAction, .enter)
        XCTAssertFalse(CaptureSource.device.requiresScreenCapturePermission)
        XCTAssertTrue(CaptureSource.window.requiresScreenCapturePermission)
    }

    func testNewWindowAudioStaysWithTheAppAndKeepsExplicitPreferences() {
        XCTAssertEqual(AppPreferences.systemAudioScope(storedValue: nil), .selectedApplication)
        XCTAssertEqual(AppPreferences.systemAudioScope(storedValue: "Selected Window App"), .selectedApplication)
        XCTAssertEqual(AppPreferences.systemAudioScope(storedValue: "All System Audio"), .all)
        XCTAssertEqual(AppPreferences.systemAudioScope(storedValue: SystemAudioScope.all.rawValue), .all)
    }

    func testThirtyAndSixtyFPSRequestDifferentStreamIntervals() {
        XCTAssertEqual(CaptureStreamTimingPolicy.minimumFrameInterval(for: .window, frameRate: .fps30), CMTime(value: 1, timescale: 30))
        XCTAssertEqual(CaptureStreamTimingPolicy.minimumFrameInterval(for: .window, frameRate: .fps60), CMTime(value: 1, timescale: 60))
    }

    func testCappedRecordingFitsWhenFullDisplayWouldBeRejected() {
        let config = CaptureConfiguration(captureFrameRate: .fps60, captureCodec: .hevc, captureResolutionLimit: .fullHD)
        let native = CaptureDimensions(width: 5120, height: 2880)
        let limited = config.captureResolutionLimit.applying(to: native)
        let required = CaptureReadiness.estimatedOneMinuteBytes(dimensions: limited, configuration: config)
        XCTAssertEqual(limited, CaptureDimensions(width: 1920, height: 1080))
        XCTAssertNil(CaptureReadiness.insufficientSpace(available: 500_000_000, required: required))
        XCTAssertNotNil(CaptureReadiness.insufficientSpace(available: 500_000_000,
            required: CaptureReadiness.estimatedOneMinuteBytes(dimensions: native, configuration: config)))
    }
}
