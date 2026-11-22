import Foundation
import XCTest
import RecorderCore
@testable import SRECApp

final class LongRecordingReliabilityTests: XCTestCase {
    func testStorageHealthLeavesHealthyHeadroomForLongTake() {
        let health = RecordingStorageHealth.evaluate(
            availableBytes: 10 * 1024 * 1024 * 1024,
            estimatedBytesPerMinute: 200 * 1024 * 1024
        )

        XCTAssertEqual(health.level, .healthy)
        XCTAssertFalse(health.shouldStop)
        XCTAssertEqual(health.estimatedRemainingMinutes ?? 0, 51.2, accuracy: 0.001)
    }

    func testStorageHealthWarnsBeforeTheWriterRunsOutOfSpace() {
        let health = RecordingStorageHealth.evaluate(
            availableBytes: 450 * 1024 * 1024,
            estimatedBytesPerMinute: 200 * 1024 * 1024
        )

        XCTAssertEqual(health.level, .warning)
        XCTAssertFalse(health.shouldStop)
        XCTAssertTrue(health.userMessage?.contains("0.0") == false)
    }

    func testStorageHealthStopsBeforeDiskFullAndClampsNegativeCapacity() {
        let health = RecordingStorageHealth.evaluate(
            availableBytes: 0,
            estimatedBytesPerMinute: 200 * 1024 * 1024
        )
        XCTAssertEqual(health.level, .critical)
        XCTAssertTrue(health.shouldStop)
        XCTAssertEqual(health.availableBytes, 0)

        let negative = RecordingStorageHealth.evaluate(
            availableBytes: -1,
            estimatedBytesPerMinute: 1
        )
        XCTAssertEqual(negative.availableBytes, 0)
        XCTAssertEqual(negative.level, .critical)
    }

    func testStorageHealthKeepsRecordingWhenCapacityCannotBeRead() {
        let health = RecordingStorageHealth.evaluate(
            availableBytes: nil,
            estimatedBytesPerMinute: 200 * 1024 * 1024
        )

        XCTAssertEqual(health.level, .unavailable)
        XCTAssertFalse(health.shouldStop)
        XCTAssertNil(health.userMessage)
        XCTAssertNil(health.estimatedRemainingMinutes)
    }

    func testStorageHealthRecognizesWrappedOutOfSpaceErrors() {
        let underlying = NSError(
            domain: NSPOSIXErrorDomain,
            code: Int(ENOSPC),
            userInfo: nil
        )
        let wrapped = NSError(
            domain: NSCocoaErrorDomain,
            code: CocoaError.fileWriteUnknown.rawValue,
            userInfo: [NSUnderlyingErrorKey: underlying]
        )
        XCTAssertTrue(RecordingStorageHealth.isOutOfSpaceError(wrapped))
    }

    func testPerformanceSummaryRemainsCompactAcrossAFullTwoHourRun() {
        let first = RecordingPerformanceSample(
            elapsed: 0,
            processCPUPercent: 4,
            systemCPUPercent: 20,
            processResidentBytes: 100,
            availableDiskBytes: 10_000,
            thermalState: .nominal
        )
        var summary = RecordingPerformanceSummary(sample: first)
        for index in 1...3_599 {
            summary = summary.including(
                RecordingPerformanceSample(
                    elapsed: Double(index * 2),
                    processCPUPercent: Double(index % 80),
                    systemCPUPercent: 30,
                    processResidentBytes: UInt64(index),
                    availableDiskBytes: Int64(10_000 - index),
                    thermalState: index > 3_500 ? .fair : .nominal
                )
            )
        }

        XCTAssertEqual(summary.sampleCount, 3_600)
        XCTAssertEqual(summary.minimumAvailableDiskBytes, 6_401)
        XCTAssertEqual(summary.worstThermalState, .fair)
        XCTAssertEqual(summary.peakProcessResidentBytes, 3_599)
    }
}
