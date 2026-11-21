import AVFoundation
import RecorderCore
import XCTest
@testable import SRECApp

final class WindowSoundCheckTests: XCTestCase {
    func testPreviewAndWriterUseDifferentEvidence() throws {
        let meter = RecorderAudioMeter()
        func state(_ recording: Bool) -> RecorderAudioEvidence.Status {
            meter.snapshot.status(at: ProcessInfo.processInfo.systemUptime, enabled: true, recording: recording)
        }
        XCTAssertEqual(state(false), .noData)
        meter.received(try pcmSample(amplitude: 0))
        XCTAssertEqual(state(false), .silent)
        XCTAssertEqual(state(true), .waitingWriter)
        meter.wrote()
        XCTAssertEqual(state(true), .writingQuiet)
        meter.reset()
        meter.received(try pcmSample(amplitude: 0.2))
        XCTAssertEqual(state(false), .signal)
        XCTAssertEqual(state(true), .waitingWriter)
        meter.wrote()
        XCTAssertEqual(state(true), .writing)
        let snapshot = meter.snapshot
        let now = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(snapshot.status(at: now, enabled: true, recording: true, paused: true), .paused)
        XCTAssertEqual(snapshot.status(at: now + 2, enabled: true, recording: true), .noData)
        XCTAssertEqual(snapshot.status(at: now, enabled: false, recording: true, interrupted: true), .interrupted)
        meter.reset()
        XCTAssertEqual(state(true), .noData)
        meter.received(level: nil)
        meter.wrote()
        XCTAssertEqual(state(false), .received)
        XCTAssertEqual(state(true), .writingUnmeasured)
    }

    func testMissingWindowNeverExpandsVideoOrAudioScope() throws {
        let target = CaptureSelectionTarget.window(id: 42, name: "Demo", applicationBundleIdentifier: nil, applicationName: "Demo")
        let configuration = target.materializing(in: CaptureConfiguration(recordsSystemAudio: true, systemAudioScope: .selectedApplication))
        XCTAssertFalse(configuration.recordsSystemAudio)
        XCTAssertEqual(configuration.systemAudioScope, .selectedApplication)
        let plan = try RecordingPlan(target: target, configuration: configuration, pointerCaptureFrame: CGRect(x: 0, y: 0, width: 400, height: 200))
        XCTAssertThrowsError(try plan.validateAvailability(displayIDs: [1], windowIDs: [43], deviceIDs: [])) {
            XCTAssertEqual($0 as? RecordingPlanError, .windowUnavailable)
        }
    }

    @MainActor func testChoosingAWindowWaitsForExplicitStartAndRejectsOldTokens() throws {
        let presenter = SoundCheckSelector()
        let window = CaptureWindowInfo(id: 42, title: "Fixture", applicationName: "Example",
            applicationBundleIdentifier: "test.fixture", applicationProcessID: 1, frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        let controller = CaptureSetupController(presenter: presenter, providers: CaptureSetupProviders(
            displays: { [] }, windows: { [window] }, screenDevices: { [] },
            readiness: { configuration in .init(hasScreenRecordingPermission: true, availableDiskBytes: nil,
                estimatedOneMinuteBytes: 1, displayRefreshRate: nil, targetFrameRate: configuration.captureFrameRate) },
            hasScreenRecordingPermission: { true }), isDesignReview: false)
        var starts = 0
        controller.onStartRequested = { starts += 1 }
        controller.selectSource(.window)
        let old = try XCTUnwrap(controller.selectionToken)
        controller.selectSource(.window)
        let current = try XCTUnwrap(controller.selectionToken)
        presenter.onWindowSelect?(window, old)
        XCTAssertNil(controller.windowForSoundCheck)
        presenter.onWindowSelect?(window, current)
        XCTAssertEqual(controller.windowForSoundCheck?.id, window.id)
        XCTAssertFalse(controller.isPresentingSelection)
        XCTAssertEqual(starts, 0)
        controller.startConfirmedWindow(windowID: 43)
        XCTAssertEqual(starts, 0)
        controller.startConfirmedWindow(windowID: window.id)
        controller.startConfirmedWindow(windowID: window.id)
        XCTAssertEqual(starts, 1)
        controller.cancelWindowSoundCheck(windowID: window.id)
        XCTAssertNil(controller.windowForSoundCheck)
        controller.startConfirmedWindow(windowID: window.id)
        XCTAssertEqual(starts, 1)
    }

    @MainActor func testStopWaitsForAudioPreviewTeardown() async {
        let session = WindowSoundCheckSession()
        let (events, producer) = AsyncStream<Void>.makeStream()
        var didRelease = false
        let preview = Task { @MainActor in
            await session.run {
                producer.yield(())
                do { try await Task.sleep(for: .seconds(15)) } catch {}
                // A physical input can release asynchronously after cancellation.
                await Task.yield()
                didRelease = true
            }
        }
        var iterator = events.makeAsyncIterator()
        _ = await iterator.next()
        await session.stopAndWait()
        XCTAssertTrue(didRelease)
        await preview.value
        producer.finish()
    }

    private func pcmSample(amplitude: Float) throws -> CMSampleBuffer {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let audio = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 128))
        audio.frameLength = 128
        let channels = try XCTUnwrap(audio.floatChannelData)
        for i in 0..<128 {
            channels[0][i] = 0
            channels[1][i] = i.isMultiple(of: 2) ? amplitude : -amplitude
        }
        var result: CMSampleBuffer?
        XCTAssertEqual(CMAudioSampleBufferCreateWithPacketDescriptions(allocator: kCFAllocatorDefault, dataBuffer: nil,
            dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription,
            sampleCount: 128, presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &result), noErr)
        let buffer = try XCTUnwrap(result)
        XCTAssertEqual(CMSampleBufferSetDataBufferFromAudioBufferList(buffer, blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0, bufferList: audio.audioBufferList), noErr)
        XCTAssertEqual(CMSampleBufferSetDataReady(buffer), noErr)
        return buffer
    }
}

@MainActor final class SoundCheckSelector: CaptureSetupSelectorPresenting {
    var onDisplaySelect: ((CaptureDisplay, CaptureSelectionToken) -> Void)?
    var onDisplayStart: ((CaptureDisplay, CaptureSelectionToken) -> Void)?
    var onDisplayCancel: ((CaptureSelectionToken) -> Void)?
    var onWindowSelect: ((CaptureWindowInfo, CaptureSelectionToken) -> Void)?
    var onWindowUnlock: ((CaptureSelectionToken) -> Void)?
    var onWindowStart: ((CaptureWindowInfo, CaptureSelectionToken) -> Void)?
    var onWindowCancel: ((CaptureSelectionToken) -> Void)?
    var onDeviceSelect: ((CaptureDeviceInfo, CaptureSelectionToken) -> Void)?
    var onDeviceStart: ((CaptureDeviceInfo, CaptureSelectionToken) -> Void)?
    var onDeviceCancel: ((CaptureSelectionToken) -> Void)?
    var onDeviceRefresh: (() -> Void)?
    var onAreaSelectionChanged: ((NormalizedRect) -> Void)?
    func startDisplay(displays: [CaptureDisplay], token: CaptureSelectionToken) {}
    func startWindow(token: CaptureSelectionToken) {}
    func startArea(displayID: UInt32?, token: CaptureSelectionToken, completion: @escaping (CaptureSelectionToken, CaptureAreaSelectionOutcome) -> Void) {}
    func startDevice(devices: [CaptureDeviceInfo], displayID: UInt32?, token: CaptureSelectionToken) {}
    func updateScreenDevices(_ devices: [CaptureDeviceInfo]) {}
    func stopAll() {}
    func beginRecordingPresentation(configuration: CaptureConfiguration) {}
    func updateWindowRecordingGeometry(_ geometry: CaptureWindowGeometry?) {}
}
