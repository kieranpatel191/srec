import AVFoundation
import CoreImage
import ImageIO
import XCTest
@testable import SRECApp
@testable import RecorderCore

final class CameraBeautyABDiagnosticTests: XCTestCase {
    func testRealCameraABDiagnostics() throws {
        guard let path = ProcessInfo.processInfo.environment["SREC_REAL_CAMERA_FIXTURE"], !path.isEmpty else {
            throw XCTSkip("SREC_REAL_CAMERA_FIXTURE required")
        }
        let asset = AVAsset(url: URL(fileURLWithPath: path))
        guard let track = asset.tracks(withMediaType: .video).first else { return XCTFail("no video") }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        let context = CIContext(options: [.cacheIntermediates: false])
        let tracker = CameraBeautyTracker()
        var source: CIImage?
        var regions: [CameraBeautyRenderer.FaceRegion] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(sample) else { continue }
            let image = CIImage(cvPixelBuffer: pb)
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let r = tracker.regions(for: image, frame: CameraBeautyFrame(tracker: tracker, time: time))
            if !r.isEmpty { source = image; regions = r; break }
        }
        guard let source, !regions.isEmpty else { return XCTFail("no detected frame") }
        let extent = source.extent
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("srec-real-camera-ab", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let mask = CameraBeautyRenderer.nasolabialMask(extent: extent, regions: regions, strength: 1) {
            guard let maskImage = context.createCGImage(mask, from: extent) else { return XCTFail("mask render failed") }
            try writePNG(maskImage, to: dir.appendingPathComponent("nasolabial-mask.png"))
        }
        let skinMask = CameraBeautyRenderer.skinColorMask(for: source)
        if let skinImage = context.createCGImage(skinMask, from: extent) {
            try writePNG(skinImage, to: dir.appendingPathComponent("skin-mask.png"))
        }
        let regionSummary = regions.map { region in
            ["bounds": String(describing: region.bounds),
             "lips": region.mesh.lips.map { String(describing: $0) },
             "nose": (region.mesh.nose + region.mesh.noseCrest).map { String(describing: $0) },
             "protected": region.protectedRegions.map { String(describing: $0) }] as [String: Any]
        }
        let cases: [(String, CameraBeautySettings)] = [
            ("original", CameraBeautySettings()),
            ("smoothing", CameraBeautySettings(captureMode: .beauty, smoothing: 1)),
            ("whitening", CameraBeautySettings(captureMode: .beauty, whitening: 1)),
            ("brightness", CameraBeautySettings(captureMode: .beauty, brightness: 1)),
            ("warmth", CameraBeautySettings(captureMode: .beauty, warmth: 1)),
            ("contrast", CameraBeautySettings(captureMode: .beauty, contrast: 1)),
            ("clarity", CameraBeautySettings(captureMode: .beauty, clarity: 1)),
            ("nasolabial", CameraBeautySettings(captureMode: .beauty, nasolabialSoftening: 1)),
            ("face-slimming", CameraBeautySettings(captureMode: .beauty, faceSlimming: 1)),
            ("jawline", CameraBeautySettings(captureMode: .beauty, jawline: 1)),
            ("eye-enlarge", CameraBeautySettings(captureMode: .beauty, eyeEnlarge: 1)),
            ("natural-preset", CameraBeautyPreset.natural.settings),
            ("camera-ready-preset", CameraBeautyPreset.cameraReady.settings),
            ("all", CameraBeautySettings(captureMode: .beauty, smoothing: 1, whitening: 1, brightness: 1, warmth: 1, contrast: 1, clarity: 1, faceSlimming: 1, jawline: 1, eyeEnlarge: 1, noseWidth: 1, lipFullness: 1, nasolabialSoftening: 1, browEyeDistance: 1, chinLength: 1))
        ]
        var rendered: [String: CGImage] = [:]
        for (name, settings) in cases {
            let out = CameraBeautyRenderer.apply(to: source, settings: settings, regions: regions)
            guard let cg = context.createCGImage(out, from: extent) else { return XCTFail("render failed \(name)") }
            rendered[name] = cg
            try writePNG(cg, to: dir.appendingPathComponent("\(name).png"))
        }
        guard let baseline = rendered["original"] else { return XCTFail("baseline") }
        var report: [String: Any] = ["extent": [extent.width, extent.height], "regionCount": regions.count,
                                     "regions": regionSummary]
        var diffs: [String: Any] = [:]
        for name in rendered.keys.sorted() where name != "original" {
            guard let image = rendered[name] else { continue }
            diffs[name] = difference(baseline, image)
        }
        XCTAssertGreaterThan((diffs["smoothing"] as? [String: Any])?["changedRatio"] as? Double ?? 0,
                             0.01, "磨皮参数没有改变真人帧")
        XCTAssertGreaterThan((diffs["nasolabial"] as? [String: Any])?["changedRatio"] as? Double ?? 0,
                             0.002, "法令纹柔化没有改变真人帧")
        XCTAssertGreaterThan((diffs["face-slimming"] as? [String: Any])?["changedRatio"] as? Double ?? 0,
                             0.002, "瘦脸参数没有改变真人帧")
        report["diffs"] = diffs
        let json = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try json.write(to: dir.appendingPathComponent("report.json"), options: .atomic)
        print(String(data: json, encoding: .utf8) ?? "")
    }

    func testRecordingProcessorProducesProcessedCameraSample() throws {
        guard let path = ProcessInfo.processInfo.environment["SREC_REAL_CAMERA_FIXTURE"], !path.isEmpty else {
            throw XCTSkip("SREC_REAL_CAMERA_FIXTURE required")
        }
        let asset = AVAsset(url: URL(fileURLWithPath: path))
        guard let track = asset.tracks(withMediaType: .video).first else { return XCTFail("no video") }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        let context = CIContext(options: [.cacheIntermediates: false])
        let processor = CameraBeautyRecordingProcessor(settings: CameraBeautyPreset.cameraReady.settings)
        var largestChange = 0.0
        var processedFrames = 0
        while let sample = output.copyNextSampleBuffer(), processedFrames < 12 {
            guard let sourceBuffer = CMSampleBufferGetImageBuffer(sample),
                  let processed = processor.process(sample),
                  let processedBuffer = CMSampleBufferGetImageBuffer(processed) else { continue }
            guard let original = context.createCGImage(CIImage(cvPixelBuffer: sourceBuffer),
                                                       from: CIImage(cvPixelBuffer: sourceBuffer).extent),
                  let beauty = context.createCGImage(CIImage(cvPixelBuffer: processedBuffer),
                                                     from: CIImage(cvPixelBuffer: processedBuffer).extent) else {
                return XCTFail("processor output render failed")
            }
            let metrics = difference(original, beauty)
            largestChange = max(largestChange, metrics["changedRatio"] as? Double ?? 0)
            processedFrames += 1
        }
        XCTAssertGreaterThan(processedFrames, 0, "录制处理器没有返回可写入的视频帧")
        XCTAssertGreaterThan(largestChange, 0.005, "录制处理器返回的画面与原始帧没有可见差异")
    }

    private func bytes(_ image: CGImage) -> [UInt8] {
        let count = image.width * image.height * 4
        var values = [UInt8](repeating: 0, count: count)
        let cs = CGColorSpaceCreateDeviceRGB()
        values.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(data: ptr.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return values
    }

    private func difference(_ a: CGImage, _ b: CGImage) -> [String: Any] {
        let pa = bytes(a), pb = bytes(b)
        let n = min(pa.count, pb.count)
        var sum = 0.0, maxValue = 0, changed = 0
        var minX = a.width, minY = a.height, maxX = -1, maxY = -1
        for i in stride(from: 0, to: n, by: 4) {
            let d = max(abs(Int(pa[i]) - Int(pb[i])), abs(Int(pa[i+1]) - Int(pb[i+1])), abs(Int(pa[i+2]) - Int(pb[i+2])))
            sum += Double(d)
            maxValue = max(maxValue, d)
            if d > 1 {
                changed += 1
                let p = i / 4
                let x = p % a.width, y = p / a.width
                minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
            }
        }
        let pixels = max(1, n / 4)
        return ["meanAbsMaxChannel": sum / Double(pixels), "maxAbsChannel": maxValue, "changedPixels": changed, "changedRatio": Double(changed) / Double(pixels), "bbox": [minX, minY, maxX, maxY]]
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { throw NSError(domain: "AB", code: 1) }
        CGImageDestinationAddImage(d, image, nil)
        guard CGImageDestinationFinalize(d) else { throw NSError(domain: "AB", code: 2) }
    }
}
