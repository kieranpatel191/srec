import XCTest
@testable import SRECApp

@available(macOS 15, *)
final class CaptureStartupTests: XCTestCase {
    func testMissingStartCallbackAndFirstFrameReturnByDeadline() async throws {
        let monitor = NativeScreenFrameMonitor(target: .fps30)
        do {
            _ = try await monitor.waitForFirstFrame(timeout: 0.02)
            XCTFail("没有屏幕帧时不能进入录制")
        } catch ScreenRecorderError.noFrames {}
    }

    func testStartFailureReachesPendingAndSubsequentFrameWaiters() async throws {
        let monitor = NativeScreenFrameMonitor(target: .fps30)
        let first = Task { try await monitor.waitForFirstFrame(timeout: 5) }
        await Task.yield()
        let expected = NSError(domain: "SRECCaptureStartupTest", code: 4097)
        monitor.failStartup(with: expected)
        let second = Task { try await monitor.waitForFirstFrame(timeout: 5) }
        for waiter in [first, second] {
            do {
                _ = try await waiter.value
                XCTFail("系统启动失败时应唤醒首帧等待者")
            } catch {
                XCTAssertEqual(error as NSError, expected)
            }
        }
    }
}
