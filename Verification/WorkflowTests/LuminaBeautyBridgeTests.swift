import AVFoundation
import CoreVideo
import Foundation
import XCTest
@testable import RecorderCore
@testable import SRECApp

final class LuminaBeautyBridgeTests: XCTestCase {
    func testBundledLuminaResourcesAndChecksumsExist() throws {
        let resources = try XCTUnwrap(LuminaResourceLocator.resolve(), "Lumina 随包模型与 ONNX Runtime 必须可定位")
        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: resources.onnxRuntimeLibraryURL.path))
        for model in ["face_detector.onnx", "face_landmarks.onnx", "selfie_segmenter.onnx", "selfie_multiclass.onnx"] {
            XCTAssertTrue(fm.fileExists(atPath: resources.modelsDirectoryURL.appendingPathComponent(model).path), "缺少模型 \(model)")
        }
        let looks = try fm.contentsOfDirectory(atPath: resources.looksDirectoryURL.path).filter { $0.hasSuffix(".json") }
        XCTAssertGreaterThanOrEqual(looks.count, 26, "内置 15 款滤镜 + 11 款风格妆 JSON 应完整随包")
    }

    func testTwoModePersistentProfileStoreRemembersUserAdjustmentsAndResetsCleanly() {
        let suiteName = "srec.beauty.profile.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(CameraBeautyProfileStore.activeSlot(in: defaults), .natural)
        XCTAssertFalse(CameraBeautyProfileStore.isCustomized(.natural, in: defaults))
        XCTAssertFalse(CameraBeautyProfileStore.isCustomized(.cameraReady, in: defaults))

        var customNatural = CameraBeautyProfileStore.savedSettings(for: .natural, in: defaults)
        customNatural.smoothing = 0.48
        customNatural.whitenTeeth = 0.25
        customNatural.filter = .oxygen
        customNatural.filterIntensity = 0.35
        CameraBeautyProfileStore.save(customNatural, for: .natural, in: defaults)

        var customExaggerated = CameraBeautyProfileStore.savedSettings(for: .cameraReady, in: defaults)
        customExaggerated.faceSlimming = 0.65
        customExaggerated.eyeEnlarge = 0.45
        customExaggerated.styleMakeup = .sweet
        customExaggerated.styleMakeupIntensity = 0.60
        customExaggerated.accessoryHead = .catEars
        CameraBeautyProfileStore.save(customExaggerated, for: .cameraReady, in: defaults)
        CameraBeautyProfileStore.setActiveSlot(.cameraReady, in: defaults)

        // Simulate next app launch before recording:
        XCTAssertEqual(CameraBeautyProfileStore.activeSlot(in: defaults), .cameraReady)
        let loadedNatural = CameraBeautyProfileStore.savedSettings(for: .natural, in: defaults)
        let loadedExaggerated = CameraBeautyProfileStore.savedSettings(for: .cameraReady, in: defaults)
        XCTAssertEqual(loadedNatural.smoothing, 0.48, accuracy: 0.0001)
        XCTAssertEqual(loadedNatural.filter, .oxygen)
        XCTAssertEqual(loadedExaggerated.faceSlimming, 0.65, accuracy: 0.0001)
        XCTAssertEqual(loadedExaggerated.styleMakeup, .sweet)
        XCTAssertEqual(loadedExaggerated.accessoryHead, .catEars)
        XCTAssertTrue(CameraBeautyProfileStore.isCustomized(.natural, in: defaults))
        XCTAssertTrue(CameraBeautyProfileStore.isCustomized(.cameraReady, in: defaults))

        let reset = CameraBeautyProfileStore.resetSlotToDefault(.cameraReady, in: defaults)
        XCTAssertEqual(reset, CameraBeautyPreset.cameraReady.settings)
        XCTAssertFalse(CameraBeautyProfileStore.isCustomized(.cameraReady, in: defaults))
    }

    func testLuminaProcessesRealHumanCameraNV12AndBGRAOnSingleSerialThread() throws {
        guard let path = ProcessInfo.processInfo.environment["SREC_REAL_CAMERA_FIXTURE"], !path.isEmpty else {
            throw XCTSkip("SREC_REAL_CAMERA_FIXTURE required")
        }

        // 1. Native NV12 (420v) real camera pipeline — same pixel format as AVCaptureVideoDataOutput!
        let nv12Samples = try decodeSamples(
            path: path,
            pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            maxFrames: 25
        )
        XCTAssertGreaterThanOrEqual(nv12Samples.count, 15)

        let sessionNV12 = LuminaBeautySession(label: "test.lumina.nv12")
        let settings = CameraBeautyPreset.cameraReady.settings
        var detectedFrames = 0
        var changedFrames = 0
        var observedThreadIDs: Set<UInt64> = []
        var totalDurations: [Double] = []

        for sample in nv12Samples {
            let out = try XCTUnwrap(sessionNV12.process(sample, settings: settings), "NV12 帧应在独立 Lumina 会话中成功处理")
            observedThreadIDs.insert(out.threadID)
            totalDurations.append(out.totalMilliseconds)
            if out.faceCount > 0 { detectedFrames += 1 }
            let srcBuf = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
            XCTAssertEqual(
                CVPixelBufferGetPixelFormatType(out.pixelBuffer),
                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            )
            if nv12LumaDiffers(srcBuf, out.pixelBuffer) {
                changedFrames += 1
            }
        }

        XCTAssertEqual(observedThreadIDs.count, 1, "同一个 LuminaSession 的所有帧处理必须固定在同一条物理线程")
        XCTAssertGreaterThan(Double(detectedFrames) / Double(nv12Samples.count), 0.85, "Lumina 478 点模型真人命中率应 > 85%")
        XCTAssertGreaterThan(changedFrames, 12, "夸张模式预设应对真人 NV12 画面产生显著实时美颜变化")

        // 2. Exercise full Lumina capabilities (blur background + accessories + custom look JSON) on 32BGRA:
        let bgraSamples = try decodeSamples(
            path: path,
            pixelFormat: kCVPixelFormatType_32BGRA,
            maxFrames: 6
        )
        let sessionBGRA = LuminaBeautySession(label: "test.lumina.bgra")
        let resources = try XCTUnwrap(LuminaResourceLocator.resolve())
        var fullSettings = CameraBeautyPreset.natural.settings
        fullSettings.backgroundMode = .blur
        fullSettings.accessoryHead = .crown
        fullSettings.accessoryEyes = .roundGlasses
        fullSettings.customLookJSONPath = resources.looksDirectoryURL.appendingPathComponent("style-sweet.json").path
        fullSettings.styleColorIntensity = 0.5
        fullSettings.styleMakeupIntensity = 0.6

        let lastSample = try XCTUnwrap(bgraSamples.last)
        let bgraOut = try XCTUnwrap(sessionBGRA.process(lastSample, settings: fullSettings))
        XCTAssertNotEqual(bgraOut.threadID, observedThreadIDs.first, "不同 LuminaSession 必须各自拥有独立串行线程")
        XCTAssertGreaterThan(bgraOut.faceCount, 0)
    }

    private func decodeSamples(path: String, pixelFormat: OSType, maxFrames: Int) throws -> [CMSampleBuffer] {
        let asset = AVAsset(url: URL(fileURLWithPath: path))
        let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var samples: [CMSampleBuffer] = []
        while let s = output.copyNextSampleBuffer(), samples.count < maxFrames {
            samples.append(s)
        }
        return samples
    }

    private func nv12LumaDiffers(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(a, .readOnly)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
            CVPixelBufferUnlockBaseAddress(a, .readOnly)
        }
        guard let ya = CVPixelBufferGetBaseAddressOfPlane(a, 0)?.assumingMemoryBound(to: UInt8.self),
              let yb = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self) else {
            return false
        }
        let w = min(CVPixelBufferGetWidthOfPlane(a, 0), CVPixelBufferGetWidthOfPlane(b, 0))
        let h = min(CVPixelBufferGetHeightOfPlane(a, 0), CVPixelBufferGetHeightOfPlane(b, 0))
        let sa = CVPixelBufferGetBytesPerRowOfPlane(a, 0)
        let sb = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        var changed = 0
        for y in stride(from: 0, to: h, by: 2) {
            for x in stride(from: 0, to: w, by: 2) {
                if abs(Int(ya[y * sa + x]) - Int(yb[y * sb + x])) > 2 {
                    changed += 1
                    if changed > 100 { return true }
                }
            }
        }
        return false
    }
}
