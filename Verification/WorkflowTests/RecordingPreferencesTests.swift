import XCTest
import CoreMedia
import AVFoundation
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

    func testSetupMicrophoneUsesRememberedDeviceAcrossAvailabilityChanges() {
        let builtIn = CaptureDeviceInfo(id: "mac", name: "Built-in microphone")
        let usb = CaptureDeviceInfo(id: "usb", name: "USB microphone")
        let other = CaptureDeviceInfo(id: "other", name: "Other input")
        func selected(_ devices: [CaptureDeviceInfo], preferred: String?) -> CaptureDeviceInfo? {
            CaptureDeviceCatalog.preferredMicrophone(in: devices, preferredID: preferred, systemDefaultID: builtIn.id)
        }
        XCTAssertEqual(selected([other, builtIn], preferred: nil), builtIn)
        XCTAssertEqual(selected([other, builtIn], preferred: usb.id), builtIn)
        XCTAssertEqual(selected([other, builtIn, usb], preferred: usb.id), usb)
        XCTAssertNil(selected([], preferred: usb.id))
    }

    func testRequestedMicrophoneCannotDisappearFromThePlanSilently() {
        XCTAssertNil(MicrophoneRecorderError.setupError(requested: false, hasInput: false, permission: .denied))
        XCTAssertNil(MicrophoneRecorderError.setupError(requested: true, hasInput: true, permission: .authorized))
        XCTAssertNil(MicrophoneRecorderError.setupError(requested: true, hasInput: true, permission: .notDetermined))
        let denied = MicrophoneRecorderError.setupError(requested: true, hasInput: true, permission: .denied)
        let missing = MicrophoneRecorderError.setupError(requested: true, hasInput: false, permission: .authorized)
        XCTAssertEqual(denied.map { RecorderSetupErrorRecovery.forMessage($0.localizedDescription) }, .microphone)
        XCTAssertEqual(missing.map { RecorderSetupErrorRecovery.forMessage($0.localizedDescription) }, .missingMicrophone)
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
