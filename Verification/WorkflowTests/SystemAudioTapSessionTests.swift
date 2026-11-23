import Foundation
import XCTest
@testable import SRECApp

@available(macOS 14.2, *)
final class SystemAudioTapSessionTests: XCTestCase {
    func testAudioPreflightRequiresSignalForEveryEnabledInput() {
        let waiting = RecorderAudioPreflight(
            system: RecorderAudioEvidence(), microphone: RecorderAudioEvidence(),
            recordsSystemAudio: true, recordsMicrophone: true,
            selfPlaybackExcluded: true
        )
        XCTAssertEqual(waiting.readiness, .waitingForSignal)
        XCTAssertFalse(waiting.isReady)

        let signal = RecorderAudioEvidence(
            receivedAt: 1, writtenAt: 1, measuredAt: 1, level: 0.18
        )
        let ready = RecorderAudioPreflight(
            system: signal, microphone: signal,
            recordsSystemAudio: true, recordsMicrophone: true,
            selfPlaybackExcluded: true
        )
        XCTAssertEqual(ready.readiness, .ready)
        XCTAssertTrue(ready.isReady)
    }

    func testAudioPreflightSurfacesSelfPlaybackRiskBeforeRecording() {
        let signal = RecorderAudioEvidence(
            receivedAt: 1, writtenAt: 1, measuredAt: 1, level: 0.18
        )
        let preflight = RecorderAudioPreflight(
            system: signal, microphone: signal,
            recordsSystemAudio: true, recordsMicrophone: true,
            selfPlaybackExcluded: false
        )
        XCTAssertEqual(preflight.readiness, .selfPlaybackRisk)
        XCTAssertFalse(preflight.isReady)
    }

    func testSelfCaptureProtectionCoversFormalAndDevelopmentBundles() {
        XCTAssertTrue(CoreAudioSystemAudioTap.selfCaptureBundleIdentifiers.contains("local.srec.app"))
        XCTAssertTrue(CoreAudioSystemAudioTap.selfCaptureBundleIdentifiers.contains("local.srec.app.dev"))
    }

    @MainActor func testCancellingWhileDeviceWaitsForTCCReturnsBeforePermissionAndDrainsLateStart() async throws {
        let session = SystemAudioTapSession()
        let (started, startEvents) = AsyncStream<Bool>.makeStream()
        let (stopped, stopEvents) = AsyncStream<Bool>.makeStream()
        let release = DispatchSemaphore(value: 0)
        let tap = TestTap(start: {
            startEvents.yield(Thread.isMainThread)
            _ = release.wait(timeout: .now() + 5)
        }, stop: { stopEvents.yield(Thread.isMainThread) })
        let pending = Task { try await session.start { tap } }
        var starts = started.makeAsyncIterator()
        let startWasOnMainThread = await starts.next()
        XCTAssertEqual(startWasOnMainThread, false)
        let cancelTime = ContinuousClock.now
        pending.cancel()
        do {
            try await pending.value
            XCTFail("Cancelled preparation reported a running tap")
        } catch is CancellationError {}
        try await session.stop()
        XCTAssertLessThan(ContinuousClock.now - cancelTime, .seconds(1))
        release.signal()
        var stops = stopped.makeAsyncIterator()
        let stopWasOnMainThread = await stops.next()
        XCTAssertEqual(stopWasOnMainThread, false)
        startEvents.finish()
        stopEvents.finish()
    }

    @MainActor func testCancellingBlockedConstructionNeverStartsResolvedDevice() async throws {
        let session = SystemAudioTapSession()
        let release = DispatchSemaphore(value: 0)
        let (events, report) = AsyncStream<String>.makeStream()
        let pending = Task {
            try await session.start {
                report.yield("constructing")
                _ = release.wait(timeout: .now() + 5)
                return TestTap(start: { report.yield("started") }, stop: {}, onRelease: { report.yield("released") })
            }
        }
        var iterator = events.makeAsyncIterator()
        let startup = await iterator.next()
        XCTAssertEqual(startup, "constructing")
        try await session.stop()
        do {
            try await pending.value
            XCTFail("Stopped construction reported a running tap")
        } catch is CancellationError {}
        release.signal()
        let last = await iterator.next()
        XCTAssertEqual(last, "released")
        report.finish()
    }

    @MainActor func testSoundDisabledDoesNotWaitForUnresponsivePreviewBackend() async {
        let preview = WindowSoundCheckSession()
        let (events, signal) = AsyncStream<Void>.makeStream()
        let (release, unlocked) = AsyncStream<Void>.makeStream()
        let backend = Task { @MainActor in
            await preview.run {
                signal.yield(())
                // An unstructured system operation that ignores caller cancellation.
                let driver = Task { var iterator = release.makeAsyncIterator(); _ = await iterator.next() }
                await driver.value
            }
        }
        var iterator = events.makeAsyncIterator()
        _ = await iterator.next()
        let start = ContinuousClock.now
        await preview.stopAndWait(waitForTeardown: false)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(1))
        unlocked.yield(())
        await backend.value
        unlocked.finish()
        signal.finish()
    }
}

private final class TestTap: SystemAudioTapDevice, Sendable {
    let onStart: @Sendable () -> Void
    let onStop: @Sendable () -> Void
    let onRelease: @Sendable () -> Void
    init(start: @escaping @Sendable () -> Void, stop: @escaping @Sendable () -> Void,
         onRelease: @escaping @Sendable () -> Void = {}) {
        self.onStart = start
        self.onStop = stop
        self.onRelease = onRelease
    }
    func start() throws { onStart() }
    func stop() throws { onStop() }
    deinit { onRelease() }
}
