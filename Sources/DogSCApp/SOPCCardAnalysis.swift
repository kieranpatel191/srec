import AVFoundation
import Foundation
import RecorderCore
import Vision

struct SOPCCardEvidence: Sendable {
    let narration: [SOPCCardNarration]
    let observations: [SOPCCardObservation]
    let narrationSource: String
}

enum SOPCCardAnalysis {
    typealias Progress = @MainActor @Sendable (String) -> Void

    private struct Sample: Sendable {
        let output: Double
        let asset: ImmutablePreviewAsset
        let assetTime: Double
        let key: String
    }

    @MainActor
    static func collect(project: RecorderProject, media: EditorPreparedMedia, language: String,
                        onProgress: @escaping Progress = { _ in }) async throws -> SOPCCardEvidence {
        try Task.checkCancellation()
        let map = media.plan.timelineMap
        let duration = map.outputDuration
        guard duration.isFinite, duration >= 0.25 else { throw SOPCComparisonError(appLocalized("录屏太短，无法挑选对照画面。")) }
        let existing = project.timeline.subtitleCues.compactMap { cue -> SOPCCardNarration? in
            let start = max(0, cue.timing.startTime), end = min(duration, cue.timing.endTime)
            let text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard start < end, map.sourcePosition(atOutputTime: start) != nil,
                  text.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
            return .init(start: start, end: end, text: text)
        }.sorted { $0.start < $1.start }
        var narration = existing
        var source = appLocalized("依据工程字幕和录屏画面")
        // Authored cues take precedence. A title or a couple of captions at
        // the beginning should not limit all suggestions to that interval.
        let uncovered = zip([0.0] + existing.map(\.end), existing.map(\.start) + [duration])
            .contains { $1 - $0 > min(16, max(5, duration * 0.22)) }
        if existing.isEmpty || uncovered {
            var failure: String?
            if media.composition.recordingAudioTracks.isEmpty {
                failure = appLocalized("这段录屏没有讲解音轨。")
            } else if #available(macOS 26, *) {
                onProgress(appLocalized("正在分析讲解…"))
                do {
                    let analysis = try await SpeechEditAnalysis.analyze(media: media.composition, project: project,
                                                                       language: language) { stage in
                        await onProgress(appLocalized(stage == .downloadingLanguage
                            ? "正在下载系统语音包，首次使用需要联网…" : "正在本机识别语音…"))
                    }
                    let additions = LocalCaptionDraft(analysis).cues.compactMap { cue -> SOPCCardNarration? in
                        let start = cue.timing.startTime, end = cue.timing.endTime
                        guard map.sourcePosition(atOutputTime: start) != nil,
                              !existing.contains(where: { $0.end > start && $0.start < end }) else { return nil }
                        return .init(start: start, end: end, text: cue.text)
                    }
                    narration = (existing + additions).sorted { $0.start < $1.start }
                    if !additions.isEmpty {
                        source = appLocalized(existing.isEmpty ? "依据本机识别的讲解和录屏画面" : "依据工程字幕、本机补充识别的讲解和录屏画面")
                    } else if narration.isEmpty { failure = appLocalized("未识别到讲解，请检查字幕设置中的录音语言和原声音量。") }
                } catch {
                    try Task.checkCancellation()
                    if case VideoExporterError.noAudioToExport = error {
                        failure = appLocalized("目前没有可听的讲解，请检查录音轨道的音量和静音设置。")
                    } else {
                        failure = String(format: appLocalized("本机讲解识别未完成（%@）。"), appErrorDescription(error))
                    }
                }
            } else { failure = appLocalized("本机语音识别需要 macOS 26 或更新版本。") }
            if narration.isEmpty {
                throw SOPCComparisonError([failure ?? appLocalized("未识别到讲解。"),
                                           appLocalized("可先添加讲解字幕，或手动选帧。")].joined(separator: " "))
            }
        }
        try Task.checkCancellation()
        // Work in programme time, reading only original recording frames.
        // This uses the same source offsets and cuts as the actual inspector.
        let times = sampleTimes(map: map, narration: narration)
        let samples = times.compactMap { time -> Sample? in
            guard map.sourcePosition(atOutputTime: time) != nil,
                  let input = media.screenFrameInput(at: time) else { return nil }
            return Sample(output: time, asset: input.asset, assetTime: input.assetTime, key: input.cacheKey)
        }
        let frames = try await observe(samples, language: language, progress: onProgress)
        guard frames.count >= 2 else { throw SOPCComparisonError(appLocalized("未读到足够的录屏画面，可改用手动取帧。")) }
        return .init(narration: narration, observations: frames, narrationSource: source)
    }

    static func sampleTimes(map: TimelineMap, narration: [SOPCCardNarration]) -> [Double] {
        let duration = map.outputDuration, count = min(96, max(4, Int(ceil(min(duration, 300) / 1.8))))
        var times = (0..<count).map { (Double($0) + 0.5) * duration / Double(count) }
        // Fill short retained shots and gaps between grid points with views
        // sampled while the narrator is actually speaking.
        let cueTimes = narration.filter { $0.end - $0.start > 0.35 }.map {
            $0.start + min(0.65, ($0.end - $0.start) * 0.5)
        }
        if duration > 240, cueTimes.count > 48 {
            // Keep nearby before/after frames across the whole programme, even
            // when the regular grid is tens of seconds apart in a long lesson.
            let windows = min(48, max(24, Int(ceil(min(duration, 3600) / 60))))
            let width = duration / Double(windows)
            let indicesByWindow = Dictionary(grouping: cueTimes.indices) { min(windows - 1, Int(cueTimes[$0] / width)) }
            for (window, indices) in indicesByWindow {
                let centre = (Double(window) + 0.5) * width
                let localPairs = indices.filter { i in
                    i + 1 < cueTimes.count && (0.55...12).contains(cueTimes[i + 1] - cueTimes[i])
                }
                let choices = localPairs.isEmpty ? indices : localPairs
                guard let i = choices.min(by: { abs(cueTimes[$0] - centre) < abs(cueTimes[$1] - centre) }) else { continue }
                times.append(cueTimes[i])
                if !localPairs.isEmpty { times.append(cueTimes[i + 1]) }
            }
        } else {
            let step = max(1, Int(ceil(Double(cueTimes.count) / 48)))
            for i in cueTimes.indices where i.isMultiple(of: step) { times.append(cueTimes[i]) }
        }
        let recordings = map.segments.filter { !$0.isInserted }
        let segmentStride = max(1, Int(ceil(Double(recordings.count) / 32)))
        for (i, segment) in recordings.enumerated() where i.isMultiple(of: segmentStride) {
            times.append(segment.outputStart + min(0.35, segment.outputDuration / 2))
        }
        var result: [Double] = []
        for time in times.sorted() where map.sourcePosition(atOutputTime: time) != nil {
            if let last = result.last, time - last < min(0.45, duration / 6) { continue }
            result.append(time)
        }
        return result
    }

    private static func observe(_ samples: [Sample], language: String, progress: Progress) async throws -> [SOPCCardObservation] {
        var previousKey: String?
        var decoder: PausedPreviewFrameRequest?
        var previousOCRSignature: [UInt8] = []
        var previousWords: [String] = []
        var previousImage: CGImage?
        var result: [SOPCCardObservation] = []
        let languages = ([language, "zh-Hans", "en-US"]).reduce(into: [String]()) { values, locale in
            let canonical = Locale(identifier: locale).language.languageCode?.identifier
            let name = canonical == "zh" ? (locale.contains("Hant") || locale.contains("TW") ? "zh-Hant" : "zh-Hans") : locale
            if !values.contains(name) { values.append(name) }
        }
        for (i, sample) in samples.enumerated() {
            try Task.checkCancellation()
            await progress(String(format: appLocalized("正在挑选画面 %d/%d…"), i + 1, samples.count))
            if sample.key != previousKey {
                decoder = PausedPreviewFrameRequest(sample.asset.asset)
                previousKey = sample.key
                previousOCRSignature = []
            }
            guard let decoder else { continue }
            let time = CMTime(seconds: sample.assetTime, preferredTimescale: 60000)
            let image: CGImage
            do {
                image = try await withTaskCancellationHandler { try await decoder.image(at: time) } onCancel: { decoder.cancel() }
            } catch {
                try Task.checkCancellation()
                continue
            }
            try Task.checkCancellation()
            guard let signature = spatialRGB(image) else { continue }
            // Only fully identical samples share OCR. Small text changes can
            // matter even if most of an app window stays stationary.
            let words: [String]
            if signature == previousOCRSignature, let previousImage,
               autoreleasepool(invoking: { identicalPixels(image, previousImage) }) {
                words = previousWords
            } else {
                words = autoreleasepool { recognize(image, languages: languages) }
                previousOCRSignature = signature
                previousWords = words
            }
            previousImage = image
            result.append(.init(time: sample.output, words: words, signature: signature))
        }
        return result
    }

    private static func identicalPixels(_ a: CGImage, _ b: CGImage) -> Bool {
        guard a.width == b.width, a.height == b.height, a.bitmapInfo == b.bitmapInfo,
              let first = a.dataProvider?.data, let second = b.dataProvider?.data else { return false }
        return CFEqual(first, second)
    }

    private static func spatialRGB(_ image: CGImage) -> [UInt8]? {
        let width = 24, height = 14
        var raster = [UInt8](repeating: 0, count: width * height * 4)
        let success = raster.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard success else { return nil }
        var signature: [UInt8] = []
        signature.reserveCapacity(width * height * 3)
        for i in stride(from: 0, to: raster.count, by: 4) { signature += raster[i...i+2] }
        return signature
    }

    private static func recognize(_ image: CGImage, languages: [String]) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let preferred = languages.filter { supported.contains($0) }
        if !preferred.isEmpty { request.recognitionLanguages = preferred }
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.008
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        var seen = Set<String>()
        return (request.results ?? []).compactMap { line in
            guard let text = line.topCandidates(1).first, text.confidence >= 0.32 else { return nil }
            let value = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.count >= 2, value.contains(where: { $0.isLetter || $0.isNumber }), seen.insert(value).inserted else { return nil }
            return value
        }
    }
}
