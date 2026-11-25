import AVFoundation
import CoreImage
import CoreVideo
import Darwin
import Foundation
import ImageIO
import XCTest
@testable import RecorderCore
@testable import SRECApp

final class CameraBeautyThreeEngineABAndStabilityTests: XCTestCase {
    func testThreeEngineSameSourceRealHumanABComparison() throws {
        guard let path = ProcessInfo.processInfo.environment["SREC_REAL_CAMERA_FIXTURE"], !path.isEmpty else {
            throw XCTSkip("SREC_REAL_CAMERA_FIXTURE required")
        }

        let bgraSamples = try decodeAllSamples(path: path, pixelFormat: kCVPixelFormatType_32BGRA)
        let nv12Samples = try decodeAllSamples(path: path, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        XCTAssertGreaterThanOrEqual(bgraSamples.count, 50)
        XCTAssertEqual(bgraSamples.count, nv12Samples.count)

        let baseRecipe = CameraBeautyPreset.cameraReady.settings
        var visionRecipe = baseRecipe
        visionRecipe.engineMode = .vision
        visionRecipe.filter = .none
        visionRecipe.filterIntensity = 0

        var mediaPipeRecipe = baseRecipe
        mediaPipeRecipe.engineMode = .mediapipe
        mediaPipeRecipe.filter = .none
        mediaPipeRecipe.filterIntensity = 0

        var luminaRecipe = baseRecipe
        luminaRecipe.engineMode = .lumina

        let visionMetrics = try runProcessorBenchmark(
            samples: bgraSamples,
            settings: visionRecipe,
            provider: nil
        )
        let mediaPipeMetrics = try runProcessorBenchmark(
            samples: bgraSamples,
            settings: mediaPipeRecipe,
            provider: CameraBeautyFaceProviderFactory.make(mode: .mediapipe)
        )
        let luminaNV12Metrics = try runLuminaDirectBenchmark(
            samples: nv12Samples,
            settings: luminaRecipe,
            label: "ab.lumina.nv12"
        )
        let luminaBGRAMetrics = try runLuminaDirectBenchmark(
            samples: bgraSamples,
            settings: luminaRecipe,
            label: "ab.lumina.bgra"
        )

        // Neutral color-space drift check on Lumina NV12:
        let neutralSettings = CameraBeautySettings(
            captureMode: .beauty,
            smoothing: 0.001,
            engineMode: .lumina
        )
        let neutralSession = LuminaBeautySession(label: "ab.lumina.neutral")
        let midIndex = nv12Samples.count / 2
        let neutralOut = try XCTUnwrap(neutralSession.process(nv12Samples[midIndex], settings: neutralSettings))
        let srcNV12 = try XCTUnwrap(CMSampleBufferGetImageBuffer(nv12Samples[midIndex]))
        let neutralLumaDrift = meanNV12LumaDelta(srcNV12, neutralOut.pixelBuffer)
        XCTAssertLessThan(neutralLumaDrift, 2.5, "Lumina NV12 BT.601/709 色彩空间映射不得产生明显亮度/肤色偏移")

        // Save visual A/B artifacts on middle frame
        let outDir = URL(fileURLWithPath: "/tmp/srec-three-engine-ab", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let ciContext = CIContext(options: [.cacheIntermediates: false])
        let midBGRA = try XCTUnwrap(CMSampleBufferGetImageBuffer(bgraSamples[midIndex]))
        try savePNG(midBGRA, to: outDir.appendingPathComponent("01-original.png"), context: ciContext)
        if let vSample = visionMetrics.sampleMidOutput {
            try savePNG(vSample, to: outDir.appendingPathComponent("02-vision.png"), context: ciContext)
        }
        if let mpSample = mediaPipeMetrics.sampleMidOutput {
            try savePNG(mpSample, to: outDir.appendingPathComponent("03-mediapipe.png"), context: ciContext)
        }
        if let lumNatural = LuminaBeautySession(label: "ab.lumina.nat").process(
            bgraSamples[midIndex],
            settings: CameraBeautyPreset.natural.settings.withEngine(.lumina)
        ) {
            try savePNG(lumNatural.pixelBuffer, to: outDir.appendingPathComponent("04-lumina-natural.png"), context: ciContext)
        }
        if let lumGlam = luminaBGRAMetrics.sampleMidOutput {
            try savePNG(lumGlam, to: outDir.appendingPathComponent("05-lumina-exaggerated.png"), context: ciContext)
        }

        let report: [String: Any] = [
            "fixture": path,
            "frameCount": bgraSamples.count,
            "neutralNV12MeanLumaDrift": neutralLumaDrift,
            "vision": visionMetrics.dictionary,
            "mediapipe": mediaPipeMetrics.dictionary,
            "luminaNV12": luminaNV12Metrics.dictionary,
            "luminaBGRA": luminaBGRAMetrics.dictionary,
        ]
        let json = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try json.write(to: outDir.appendingPathComponent("three-engine-ab-report.json"), options: .atomic)
        print(String(data: json, encoding: .utf8) ?? "")

        XCTAssertGreaterThan(luminaNV12Metrics.faceHitRate, 0.90, "Lumina NV12 真人命中率应 > 90%")
        XCTAssertLessThan(luminaNV12Metrics.totalP95Ms, 33.3, "Lumina NV12 p95 总耗时应满足 30fps 实时预算")
        XCTAssertGreaterThan(luminaBGRAMetrics.meanPixelDelta, 1.5, "Lumina 美颜应对真人画面产生真实可见修饰")
    }

    func testContinuousRecordingWithAudioMP4ExportAndMemoryStability() throws {
        guard let path = ProcessInfo.processInfo.environment["SREC_REAL_CAMERA_FIXTURE"], !path.isEmpty else {
            throw XCTSkip("SREC_REAL_CAMERA_FIXTURE required")
        }
        let sourceSamples = try decodeAllSamples(
            path: path,
            pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        )
        XCTAssertGreaterThanOrEqual(sourceSamples.count, 30)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("srec-lumina-rec-verify-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let outputMP4 = tempDir.appendingPathComponent("lumina-recorded-with-audio.mp4")
        let firstBuf = try XCTUnwrap(CMSampleBufferGetImageBuffer(sourceSamples[0]))
        let width = CVPixelBufferGetWidth(firstBuf)
        let height = CVPixelBufferGetHeight(firstBuf)

        let writer = try AVAssetWriter(outputURL: outputMP4, fileType: .mp4)
        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
            ]
        )
        videoInput.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        let audioInput = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 96_000,
            ]
        )
        audioInput.expectsMediaDataInRealTime = true
        writer.add(videoInput)
        writer.add(audioInput)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        let processor = CameraBeautyRecordingProcessor(settings: CameraBeautyPreset.natural.settings)
        let totalFrames = 300 // 10s @ 30fps continuous stream
        let startRSS = currentResidentMemoryMB()
        var appendedVideo = 0
        var lastPTS = -1.0
        var frameLatencies: [Double] = []

        for idx in 0..<totalFrames {
            let ptsSeconds = Double(idx) / 30.0
            let template = sourceSamples[idx % sourceSamples.count]
            let pb = try XCTUnwrap(CMSampleBufferGetImageBuffer(template))
            let retimed = try retimeSample(pb, seconds: ptsSeconds)

            let t0 = CACurrentMediaTime()
            let processed = processor.process(retimed)
            frameLatencies.append((CACurrentMediaTime() - t0) * 1000)

            let finalPB = processed.flatMap(CMSampleBufferGetImageBuffer) ?? pb
            while !videoInput.isReadyForMoreMediaData {
                Thread.sleep(forTimeInterval: 0.001)
            }
            XCTAssertGreaterThan(ptsSeconds, lastPTS)
            lastPTS = ptsSeconds
            XCTAssertTrue(adaptor.append(finalPB, withPresentationTime: CMTime(seconds: ptsSeconds, preferredTimescale: 90_000)))
            appendedVideo += 1

            if let audioSample = try makeSineAudioSample(frameIndex: idx, sampleRate: 48_000, framesPerChunk: 1600) {
                while !audioInput.isReadyForMoreMediaData {
                    Thread.sleep(forTimeInterval: 0.001)
                }
                XCTAssertTrue(audioInput.append(audioSample))
            }
        }

        videoInput.markAsFinished()
        audioInput.markAsFinished()
        let finished = expectation(description: "AVAssetWriter finishWriting")
        writer.finishWriting {
            finished.fulfill()
        }
        wait(for: [finished], timeout: 15.0)
        XCTAssertEqual(writer.status, .completed, "带声音与实时 Lumina 美颜的 MP4 封装必须成功")

        let endRSS = currentResidentMemoryMB()
        let rssDeltaMB = endRSS - startRSS
        let thermal = ProcessInfo.processInfo.thermalState.rawValue
        let p50 = percentile(frameLatencies, 0.50)
        let p95 = percentile(frameLatencies, 0.95)
        print(String(
            format: "Lumina 300-frame muxed MP4: videoFrames=%d p50=%.2fms p95=%.2fms rssStart=%.1fMB rssEnd=%.1fMB delta=%.1fMB thermal=%d",
            appendedVideo, p50, p95, startRSS, endRSS, rssDeltaMB, thermal
        ))

        let outAsset = AVAsset(url: outputMP4)
        XCTAssertEqual(outAsset.tracks(withMediaType: .video).count, 1)
        XCTAssertEqual(outAsset.tracks(withMediaType: .audio).count, 1)
        XCTAssertEqual(outAsset.duration.seconds, 10.0, accuracy: 0.25)
        XCTAssertLessThan(rssDeltaMB, 120.0, "连续流式处理不得出现无界内存泄漏")
    }

    func testFiveMinuteNineThousandFrameLuminaEnduranceAndAudioMP4() throws {
        guard ProcessInfo.processInfo.environment["SREC_RUN_5MIN_ENDURANCE"] == "1",
              let path = ProcessInfo.processInfo.environment["SREC_REAL_CAMERA_FIXTURE"], !path.isEmpty else {
            return
        }
        let sourceSamples = try decodeAllSamples(
            path: path,
            pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        )
        XCTAssertGreaterThanOrEqual(sourceSamples.count, 30)

        let outDir = URL(fileURLWithPath: "/tmp/srec-5min-lumina-endurance", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let outputMP4 = outDir.appendingPathComponent("srec-5min-lumina-human-audio.mp4")
        try? FileManager.default.removeItem(at: outputMP4)

        let firstBuf = try XCTUnwrap(CMSampleBufferGetImageBuffer(sourceSamples[0]))
        let width = CVPixelBufferGetWidth(firstBuf)
        let height = CVPixelBufferGetHeight(firstBuf)

        let writer = try AVAssetWriter(outputURL: outputMP4, fileType: .mp4)
        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
            ]
        )
        videoInput.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        let audioInput = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 96_000,
            ]
        )
        audioInput.expectsMediaDataInRealTime = true
        writer.add(videoInput)
        writer.add(audioInput)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        let processor = CameraBeautyRecordingProcessor(settings: CameraBeautyPreset.cameraReady.settings)
        let totalFrames = 9_000 // 300.0 seconds = 5 minutes @ 30 FPS
        let coldStartRSS = currentResidentMemoryMB()
        var warmSteadyRSS = coldStartRSS
        let startThermal = ProcessInfo.processInfo.thermalState.rawValue
        var peakRSS = coldStartRSS
        var maxThermal = startThermal
        var latencies: [Double] = []
        latencies.reserveCapacity(totalFrames)
        let wallStart = CACurrentMediaTime()

        for idx in 0..<totalFrames {
            try autoreleasepool {
                let ptsSeconds = Double(idx) / 30.0
                let template = sourceSamples[idx % sourceSamples.count]
                let pb = try XCTUnwrap(CMSampleBufferGetImageBuffer(template))
                let retimed = try retimeSample(pb, seconds: ptsSeconds)

                let t0 = CACurrentMediaTime()
                let processed = processor.process(retimed)
                latencies.append((CACurrentMediaTime() - t0) * 1000)

                let finalPB = processed.flatMap(CMSampleBufferGetImageBuffer) ?? pb
                while !videoInput.isReadyForMoreMediaData {
                    Thread.sleep(forTimeInterval: 0.0005)
                }
                XCTAssertTrue(adaptor.append(finalPB, withPresentationTime: CMTime(seconds: ptsSeconds, preferredTimescale: 90_000)))

                if let audioSample = try makeSineAudioSample(frameIndex: idx, sampleRate: 48_000, framesPerChunk: 1600) {
                    while !audioInput.isReadyForMoreMediaData {
                        Thread.sleep(forTimeInterval: 0.0005)
                    }
                    XCTAssertTrue(audioInput.append(audioSample))
                }

                if idx == 15 {
                    warmSteadyRSS = currentResidentMemoryMB()
                    peakRSS = warmSteadyRSS
                } else if idx > 15 && idx % 900 == 0 {
                    peakRSS = max(peakRSS, currentResidentMemoryMB())
                    maxThermal = max(maxThermal, ProcessInfo.processInfo.thermalState.rawValue)
                }
            }
        }

        videoInput.markAsFinished()
        audioInput.markAsFinished()
        let finished = expectation(description: "5min MP4 finishWriting")
        writer.finishWriting { finished.fulfill() }
        wait(for: [finished], timeout: 30.0)
        XCTAssertEqual(writer.status, .completed)

        let wallElapsed = CACurrentMediaTime() - wallStart
        let endRSS = currentResidentMemoryMB()
        let steadyDriftMB = endRSS - warmSteadyRSS
        let endThermal = ProcessInfo.processInfo.thermalState.rawValue
        maxThermal = max(maxThermal, endThermal)
        let snap = processor.diagnosticsSnapshot()

        let report: [String: Any] = [
            "videoFrames": totalFrames,
            "mediaDurationSeconds": 300.0,
            "wallClockProcessingSeconds": wallElapsed,
            "effectiveThroughputFPS": Double(totalFrames) / max(wallElapsed, 0.001),
            "appliedFrames": snap.appliedFrames,
            "bypassedFrames": snap.bypassedFrames,
            "latencyP50Milliseconds": percentile(latencies, 0.50),
            "latencyP95Milliseconds": percentile(latencies, 0.95),
            "rssColdStartMB": coldStartRSS,
            "rssWarmSteadyMB": warmSteadyRSS,
            "rssEndMB": endRSS,
            "rssPeakMB": peakRSS,
            "rssSteadyDriftMB": steadyDriftMB,
            "thermalStateStart": startThermal,
            "thermalStateMax": maxThermal,
            "thermalStateEnd": endThermal,
            "outputMP4": outputMP4.path,
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: outDir.appendingPathComponent("five-minute-endurance-report.json"), options: .atomic)
        print(String(data: data, encoding: .utf8) ?? "")

        let outAsset = AVAsset(url: outputMP4)
        XCTAssertEqual(outAsset.tracks(withMediaType: .video).count, 1)
        XCTAssertEqual(outAsset.tracks(withMediaType: .audio).count, 1)
        XCTAssertEqual(outAsset.duration.seconds, 300.0, accuracy: 0.5)
        XCTAssertLessThan(steadyDriftMB, 45.0, "5 分钟 9000 帧稳态运行不得发生内存泄漏")
    }

    // MARK: - Benchmark Helpers

    private struct EngineBenchmarkResult {
        let faceHitRate: Double
        let appliedFrames: Int
        let bypassedFrames: Int
        let analysisP50Ms: Double
        let analysisP95Ms: Double
        let renderP50Ms: Double
        let renderP95Ms: Double
        let totalP50Ms: Double
        let totalP95Ms: Double
        let resultAgeP95Ms: Double
        let meanPixelDelta: Double
        let sampleMidOutput: CVPixelBuffer?

        var dictionary: [String: Any] {
            [
                "faceHitRate": faceHitRate,
                "appliedFrames": appliedFrames,
                "bypassedFrames": bypassedFrames,
                "analysisP50Milliseconds": analysisP50Ms,
                "analysisP95Milliseconds": analysisP95Ms,
                "renderP50Milliseconds": renderP50Ms,
                "renderP95Milliseconds": renderP95Ms,
                "totalP50Milliseconds": totalP50Ms,
                "totalP95Milliseconds": totalP95Ms,
                "resultAgeP95Milliseconds": resultAgeP95Ms,
                "meanPixelDelta": meanPixelDelta,
            ]
        }
    }

    private func runProcessorBenchmark(
        samples: [CMSampleBuffer],
        settings: CameraBeautySettings,
        provider: CameraBeautyFaceProvider?
    ) throws -> EngineBenchmarkResult {
        let processor = CameraBeautyRecordingProcessor(settings: settings, provider: provider)
        var totals: [Double] = []
        var analyses: [Double] = []
        var renders: [Double] = []
        var ages: [Double] = []
        var hits = 0
        var pixelDeltas: [Double] = []
        var midOut: CVPixelBuffer?

        for (idx, sample) in samples.enumerated() {
            let t0 = CACurrentMediaTime()
            let out = processor.process(sample)
            totals.append((CACurrentMediaTime() - t0) * 1000)
            let snap = processor.diagnosticsSnapshot()
            analyses.append(snap.analysisMilliseconds)
            renders.append(snap.renderMilliseconds)
            ages.append(snap.resultAgeMilliseconds)
            if snap.faceCount > 0 { hits += 1 }
            if let src = CMSampleBufferGetImageBuffer(sample),
               let dst = out.flatMap(CMSampleBufferGetImageBuffer) {
                pixelDeltas.append(meanBGRADelta(src, dst))
                if idx == samples.count / 2 { midOut = dst }
            }
            Thread.sleep(forTimeInterval: 1.0 / 60.0)
        }
        let finalSnap = processor.diagnosticsSnapshot()
        return EngineBenchmarkResult(
            faceHitRate: Double(hits) / Double(max(samples.count, 1)),
            appliedFrames: finalSnap.appliedFrames,
            bypassedFrames: finalSnap.bypassedFrames,
            analysisP50Ms: percentile(analyses, 0.50),
            analysisP95Ms: percentile(analyses, 0.95),
            renderP50Ms: percentile(renders, 0.50),
            renderP95Ms: percentile(renders, 0.95),
            totalP50Ms: percentile(totals, 0.50),
            totalP95Ms: percentile(totals, 0.95),
            resultAgeP95Ms: percentile(ages, 0.95),
            meanPixelDelta: pixelDeltas.isEmpty ? 0 : pixelDeltas.reduce(0, +) / Double(pixelDeltas.count),
            sampleMidOutput: midOut
        )
    }

    private func runLuminaDirectBenchmark(
        samples: [CMSampleBuffer],
        settings: CameraBeautySettings,
        label: String
    ) throws -> EngineBenchmarkResult {
        let session = LuminaBeautySession(label: label)
        var totals: [Double] = []
        var analyses: [Double] = []
        var renders: [Double] = []
        var hits = 0
        var applied = 0
        var bypassed = 0
        var deltas: [Double] = []
        var midOut: CVPixelBuffer?

        for (idx, sample) in samples.enumerated() {
            guard let out = session.process(sample, settings: settings) else {
                bypassed += 1
                continue
            }
            totals.append(out.totalMilliseconds)
            analyses.append(out.detectMilliseconds)
            renders.append(out.renderMilliseconds)
            if out.faceCount > 0 {
                hits += 1
                applied += 1
            } else {
                bypassed += 1
            }
            if let src = CMSampleBufferGetImageBuffer(sample) {
                if CVPixelBufferGetPixelFormatType(src) == kCVPixelFormatType_32BGRA {
                    deltas.append(meanBGRADelta(src, out.pixelBuffer))
                } else {
                    deltas.append(meanNV12LumaDelta(src, out.pixelBuffer))
                }
            }
            if idx == samples.count / 2 {
                midOut = out.pixelBuffer
            }
        }
        return EngineBenchmarkResult(
            faceHitRate: Double(hits) / Double(max(samples.count, 1)),
            appliedFrames: applied,
            bypassedFrames: bypassed,
            analysisP50Ms: percentile(analyses, 0.50),
            analysisP95Ms: percentile(analyses, 0.95),
            renderP50Ms: percentile(renders, 0.50),
            renderP95Ms: percentile(renders, 0.95),
            totalP50Ms: percentile(totals, 0.50),
            totalP95Ms: percentile(totals, 0.95),
            resultAgeP95Ms: 0.0,
            meanPixelDelta: deltas.isEmpty ? 0 : deltas.reduce(0, +) / Double(deltas.count),
            sampleMidOutput: midOut
        )
    }

    private func decodeAllSamples(path: String, pixelFormat: OSType) throws -> [CMSampleBuffer] {
        let asset = AVAsset(url: URL(fileURLWithPath: path))
        let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var result: [CMSampleBuffer] = []
        while let s = output.copyNextSampleBuffer() {
            result.append(s)
        }
        return result
    }

    private func meanNV12LumaDelta(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(a, .readOnly)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
            CVPixelBufferUnlockBaseAddress(a, .readOnly)
        }
        guard let ya = CVPixelBufferGetBaseAddressOfPlane(a, 0)?.assumingMemoryBound(to: UInt8.self),
              let yb = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self) else {
            return 0
        }
        let w = min(CVPixelBufferGetWidthOfPlane(a, 0), CVPixelBufferGetWidthOfPlane(b, 0))
        let h = min(CVPixelBufferGetHeightOfPlane(a, 0), CVPixelBufferGetHeightOfPlane(b, 0))
        let sa = CVPixelBufferGetBytesPerRowOfPlane(a, 0)
        let sb = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        var sum = 0.0
        var count = 0
        for y in stride(from: 0, to: h, by: 2) {
            for x in stride(from: 0, to: w, by: 2) {
                sum += Double(abs(Int(ya[y * sa + x]) - Int(yb[y * sb + x])))
                count += 1
            }
        }
        return sum / Double(max(count, 1))
    }

    private func meanBGRADelta(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(a, .readOnly)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
            CVPixelBufferUnlockBaseAddress(a, .readOnly)
        }
        guard let pa = CVPixelBufferGetBaseAddress(a)?.assumingMemoryBound(to: UInt8.self),
              let pb = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else {
            return 0
        }
        let w = min(CVPixelBufferGetWidth(a), CVPixelBufferGetWidth(b))
        let h = min(CVPixelBufferGetHeight(a), CVPixelBufferGetHeight(b))
        let sa = CVPixelBufferGetBytesPerRow(a)
        let sb = CVPixelBufferGetBytesPerRow(b)
        var sum = 0.0
        var count = 0
        for y in stride(from: 0, to: h, by: 2) {
            let ra = pa + y * sa
            let rb = pb + y * sb
            for x in stride(from: 0, to: w, by: 2) {
                let i = x * 4
                let d = max(
                    abs(Int(ra[i]) - Int(rb[i])),
                    abs(Int(ra[i + 1]) - Int(rb[i + 1])),
                    abs(Int(ra[i + 2]) - Int(rb[i + 2]))
                )
                sum += Double(d)
                count += 1
            }
        }
        return sum / Double(max(count, 1))
    }

    private func savePNG(_ pb: CVPixelBuffer, to url: URL, context: CIContext) throws {
        let ci = CIImage(cvPixelBuffer: pb)
        guard let cg = context.createCGImage(ci, from: ci.extent),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            return
        }
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)
    }

    private func retimeSample(_ pb: CVPixelBuffer, seconds: TimeInterval) throws -> CMSampleBuffer {
        var fmt: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &fmt), noErr)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 90_000),
            decodeTimeStamp: .invalid
        )
        var out: CMSampleBuffer?
        XCTAssertEqual(
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: nil,
                imageBuffer: pb,
                formatDescription: try XCTUnwrap(fmt),
                sampleTiming: &timing,
                sampleBufferOut: &out
            ),
            noErr
        )
        return try XCTUnwrap(out)
    }

    private func makeSineAudioSample(frameIndex: Int, sampleRate: Int, framesPerChunk: Int) throws -> CMSampleBuffer? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var fmt: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(
            allocator: nil,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &fmt
        ) == noErr, let fmt else { return nil }

        let byteCount = framesPerChunk * 2
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: nil,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: nil,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &block
        ) == kCMBlockBufferNoErr, let block else { return nil }
        guard CMBlockBufferAssureBlockMemory(block) == kCMBlockBufferNoErr else { return nil }

        var samples = [Int16](repeating: 0, count: framesPerChunk)
        let startSample = frameIndex * framesPerChunk
        for i in 0..<framesPerChunk {
            let t = Double(startSample + i) / Double(sampleRate)
            samples[i] = Int16((sin(2.0 * .pi * 440.0 * t) * 8000.0).rounded())
        }
        samples.withUnsafeBytes { raw in
            _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
        }

        var sampleBuffer: CMSampleBuffer?
        let pts = CMTime(value: CMTimeValue(startSample), timescale: CMTimeScale(sampleRate))
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil,
            dataBuffer: block,
            formatDescription: fmt,
            sampleCount: framesPerChunk,
            presentationTimeStamp: pts,
            packetDescriptions: nil,
            sampleBufferOut: &sampleBuffer
        ) == noErr else { return nil }
        return sampleBuffer
    }

    private func currentResidentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kerr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return 0 }
        return Double(info.resident_size) / (1024.0 * 1024.0)
    }

    private func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p))]
    }
}

private extension CameraBeautySettings {
    func withEngine(_ mode: CameraBeautyEngineMode) -> CameraBeautySettings {
        var copy = self
        copy.engineMode = mode
        return copy
    }
}
