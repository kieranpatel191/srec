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

    func testJianyingRetouchTearTroughAndNoseShrinkDirectionOnRealCamera() throws {
        guard let path = ProcessInfo.processInfo.environment["SREC_REAL_CAMERA_FIXTURE"], !path.isEmpty else {
            throw XCTSkip("SREC_REAL_CAMERA_FIXTURE required")
        }

        let samples = try decodeSamples(
            path: path,
            pixelFormat: kCVPixelFormatType_32BGRA,
            maxFrames: 12
        )
        let targetSample = try XCTUnwrap(samples.last)
        let srcBuf = try XCTUnwrap(CMSampleBufferGetImageBuffer(targetSample))
        let session = LuminaBeautySession(label: "test.lumina.jianying")

        // Warm up face detector on real sequence so landmark tracking locks steadily:
        let zeroBeauty = CameraBeautySettings(captureMode: .beauty, whitenTeeth: 0.002)
        for s in samples.dropLast() {
            _ = session.process(s, settings: zeroBeauty)
        }
        let baselineOut = try XCTUnwrap(session.process(targetSample, settings: zeroBeauty))
        XCTAssertGreaterThan(baselineOut.faceCount, 0, "真人测试帧应稳定检出 478 点人脸")

        // 1. Verify Tear Trough Removal ("祛鼻泪沟纹") works independently even with smoothing == 0:
        let tearTroughOnly = CameraBeautySettings(captureMode: .beauty, removeTearTrough: 0.85)
        let tearOut = try XCTUnwrap(session.process(targetSample, settings: tearTroughOnly))
        XCTAssertGreaterThan(tearOut.faceCount, 0)
        let tearDelta = bgraStatsDelta(baselineOut.pixelBuffer, tearOut.pixelBuffer)
        XCTAssertGreaterThan(tearDelta.changedPixels, 200, "祛鼻泪沟纹应在眼下泪沟区产生真实像素改善")
        XCTAssertGreaterThan(tearDelta.meanPositiveLumaLift, 0.8, "祛鼻泪沟纹应靶向提亮眼下暗沟阴影而非压暗肤色")
        XCTAssertEqual(tearDelta.cornerChangedPixels, 0, "祛鼻泪沟纹不得污染画面四角背景")

        // 2. Verify Nose Slider Direction ("精致瘦鼻" 往右拉 noseWidth=0.85 必须是缩小变窄，而不是变大):
        let noseSlimSettings = CameraBeautySettings(captureMode: .beauty, noseWidth: 0.85)
        let noseSlimOut = try XCTUnwrap(session.process(targetSample, settings: noseSlimSettings))
        let noseDelta = bgraStatsDelta(baselineOut.pixelBuffer, noseSlimOut.pixelBuffer)
        XCTAssertGreaterThan(noseDelta.changedPixels, 150, "精致瘦鼻往右拉应对鼻翼产生清晰形变")
        XCTAssertEqual(noseDelta.cornerChangedPixels, 0, "精致瘦鼻局部形变不得影响画面边缘背景")

        // Locate the actual warped nose ROI from changed pixels and verify horizontal inward contraction:
        let noseROI = try XCTUnwrap(changedBoundingBox(baselineOut.pixelBuffer, noseSlimOut.pixelBuffer))
        let baseNoseSpan = horizontalEdgeSpan(in: baselineOut.pixelBuffer, roi: noseROI)
        let slimNoseSpan = horizontalEdgeSpan(in: noseSlimOut.pixelBuffer, roi: noseROI)
        XCTAssertLessThan(slimNoseSpan, baseNoseSpan, "精致瘦鼻往右拉 (85%) 必须让鼻翼横向跨度变窄变小，而不是变大！")

        // 3. Verify full Jianying 35+ parameter combo runs in real time (<25 ms steady render):
        let fullCombo = CameraBeautySettings(
            captureMode: .beauty,
            smoothing: 0.52,
            whitening: 0.28,
            clarity: 0.14,
            faceSlimming: 0.36,
            jawline: 0.26,
            eyeEnlarge: 0.24,
            noseWidth: 0.42,
            lipFullness: 0.28,
            nasolabialSoftening: 0.48,
            sharpen: 0.10,
            whitenTeeth: 0.30,
            removePouch: 0.44,
            faceNarrow: 0.22,
            cheekbone: 0.24,
            shrinkHead: 0.14,
            removeTearTrough: 0.62,
            removeForeheadLines: 0.35,
            brightenEyes: 0.48,
            rosy: 0.24,
            evenSkin: 0.34,
            vFace: 0.32,
            templeFullness: 0.22,
            chinLengthAdjust: 0.18,
            noseBridge: 0.38,
            noseLengthAdjust: -0.16,
            innerEyeCorner: 0.20,
            eyeDistanceAdjust: -0.12,
            eyeAngleAdjust: 0.18,
            mouthShrink: 0.22,
            mouthSmile: 0.30,
            philtrumShorten: 0.20,
            filter: .porcelain,
            filterIntensity: 0.35
        )
        _ = session.process(targetSample, settings: fullCombo)
        let comboOut = try XCTUnwrap(session.process(targetSample, settings: fullCombo))
        XCTAssertLessThan(comboOut.renderMilliseconds, 25.0, "剪映级全参数同时开启时 GPU 渲染应保持毫秒级实时 (<25ms)")

        if ProcessInfo.processInfo.environment["SREC_EXPORT_JIANYING_PNGS"] == "1" {
            let outDir = URL(fileURLWithPath: "/tmp/srec-jianying-retouch-check", isDirectory: true)
            try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            try writePNG(srcBuf, to: outDir.appendingPathComponent("01_original.png"))
            try writePNG(tearOut.pixelBuffer, to: outDir.appendingPathComponent("02_tear_trough_85.png"))
            try writePNG(noseSlimOut.pixelBuffer, to: outDir.appendingPathComponent("03_nose_slim_right_85.png"))
            try writePNG(comboOut.pixelBuffer, to: outDir.appendingPathComponent("04_jianying_full_combo.png"))
        }
    }

    private func bgraStatsDelta(
        _ a: CVPixelBuffer,
        _ b: CVPixelBuffer
    ) -> (changedPixels: Int, cornerChangedPixels: Int, meanPositiveLumaLift: Double) {
        CVPixelBufferLockBaseAddress(a, .readOnly)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
            CVPixelBufferUnlockBaseAddress(a, .readOnly)
        }
        guard let pa = CVPixelBufferGetBaseAddress(a)?.assumingMemoryBound(to: UInt8.self),
              let pb = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else {
            return (0, 0, 0)
        }
        let w = min(CVPixelBufferGetWidth(a), CVPixelBufferGetWidth(b))
        let h = min(CVPixelBufferGetHeight(a), CVPixelBufferGetHeight(b))
        let sa = CVPixelBufferGetBytesPerRow(a)
        let sb = CVPixelBufferGetBytesPerRow(b)
        var changed = 0
        var cornerChanged = 0
        var lumaLiftSum = 0.0
        for y in 0..<h {
            for x in 0..<w {
                let ia = y * sa + x * 4
                let ib = y * sb + x * 4
                let db = abs(Int(pb[ib + 0]) - Int(pa[ia + 0]))
                let dg = abs(Int(pb[ib + 1]) - Int(pa[ia + 1]))
                let dr = abs(Int(pb[ib + 2]) - Int(pa[ia + 2]))
                if max(dr, max(dg, db)) > 2 {
                    changed += 1
                    let la = 0.299 * Double(pa[ia + 2]) + 0.587 * Double(pa[ia + 1]) + 0.114 * Double(pa[ia + 0])
                    let lb = 0.299 * Double(pb[ib + 2]) + 0.587 * Double(pb[ib + 1]) + 0.114 * Double(pb[ib + 0])
                    lumaLiftSum += (lb - la)
                    if (x < 40 || x >= w - 40) && (y < 40 || y >= h - 40) {
                        cornerChanged += 1
                    }
                }
            }
        }
        let meanLift = changed > 0 ? lumaLiftSum / Double(changed) : 0
        return (changed, cornerChanged, meanLift)
    }

    private func changedBoundingBox(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> CGRect? {
        CVPixelBufferLockBaseAddress(a, .readOnly)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
            CVPixelBufferUnlockBaseAddress(a, .readOnly)
        }
        guard let pa = CVPixelBufferGetBaseAddress(a)?.assumingMemoryBound(to: UInt8.self),
              let pb = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else {
            return nil
        }
        let w = min(CVPixelBufferGetWidth(a), CVPixelBufferGetWidth(b))
        let h = min(CVPixelBufferGetHeight(a), CVPixelBufferGetHeight(b))
        let sa = CVPixelBufferGetBytesPerRow(a)
        let sb = CVPixelBufferGetBytesPerRow(b)
        var minX = w, maxX = 0, minY = h, maxY = 0
        var count = 0
        for y in 0..<h {
            for x in 0..<w {
                let ia = y * sa + x * 4
                let ib = y * sb + x * 4
                let d = max(
                    abs(Int(pb[ib + 2]) - Int(pa[ia + 2])),
                    max(abs(Int(pb[ib + 1]) - Int(pa[ia + 1])), abs(Int(pb[ib + 0]) - Int(pa[ia + 0])))
                )
                if d > 2 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                    minY = min(minY, y)
                    maxY = max(maxY, y)
                    count += 1
                }
            }
        }
        guard count > 20, maxX > minX, maxY > minY else { return nil }
        let pad = 8
        let x0 = max(1, minX - pad)
        let y0 = max(1, minY - pad)
        let x1 = min(w - 2, maxX + pad)
        let y1 = min(h - 2, maxY + pad)
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    private func horizontalEdgeSpan(in buf: CVPixelBuffer, roi: CGRect) -> Double {
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        guard let p = CVPixelBufferGetBaseAddress(buf)?.assumingMemoryBound(to: UInt8.self) else {
            return 0
        }
        let stride = CVPixelBufferGetBytesPerRow(buf)
        let xMin = Int(roi.minX)
        let xMax = Int(roi.maxX)
        let yMin = Int(roi.minY)
        let yMax = Int(roi.maxY)
        let centerX = roi.midX
        var varianceSum = 0.0
        var weightSum = 0.0
        for y in yMin..<yMax {
            for x in xMin..<xMax {
                let iL = y * stride + (x - 1) * 4
                let iR = y * stride + (x + 1) * 4
                let lL = 0.299 * Double(p[iL + 2]) + 0.587 * Double(p[iL + 1]) + 0.114 * Double(p[iL + 0])
                let lR = 0.299 * Double(p[iR + 2]) + 0.587 * Double(p[iR + 1]) + 0.114 * Double(p[iR + 0])
                let gx = abs(lR - lL)
                if gx > 4.0 {
                    let dx = Double(x) - centerX
                    varianceSum += dx * dx * gx
                    weightSum += gx
                }
            }
        }
        guard weightSum > 0 else { return 0 }
        return sqrt(varianceSum / weightSum)
    }

    private func writePNG(_ pixelBuffer: CVPixelBuffer, to url: URL) throws {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let context = CIContext(options: [.useSoftwareRenderer: false])
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        try context.writePNGRepresentation(of: ciImage, to: url, format: .RGBA8, colorSpace: colorSpace)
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
