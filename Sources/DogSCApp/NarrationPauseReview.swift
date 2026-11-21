import AVFoundation
import Foundation
import RecorderCore

struct NarrationPauseCandidate: Identifiable, Sendable {
    let cut: MediaTimeRange
    var preserve: Bool
    var id: Double { cut.start }
}

/// Keeps the analysed mix available for an audition without changing the
/// editor, or accidentally playing another window's recording.
final class NarrationPauseReview {
    let candidates: [NarrationPauseCandidate]
    let duration: Double
    private let directory: URL
    private var audioURL: URL { directory.appendingPathComponent("narration.m4a") }

    private init(directory: URL, duration: Double, candidates: [NarrationPauseCandidate]) {
        self.directory = directory
        self.duration = duration
        self.candidates = candidates
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    @MainActor
    static func analyze(project: RecorderProject, media: EditorPreparedMedia) async throws -> NarrationPauseReview {
        let audible = audibleRecordingRanges(in: media.plan, project: project)
        guard !audible.isEmpty else { throw VideoExporterError.noAudioToExport }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("srec-pauses-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            let url = directory.appendingPathComponent("narration.m4a")
            try await AudioOnlyExportPipeline(media: media.composition, outputURL: url, project: project, voiceOnly: true, progressHandler: nil).run()
            let gaps = try await AutoEditorEngine.quietRanges(audioURL: url, duration: media.outputDuration)
            var candidates = proposals(gaps: gaps, audible: audible, plan: media.plan, timeline: project.timeline)
            let frames = PausedPreviewFrameRequest(media.composition.primaryComposition,
                videoComposition: media.composition.primaryVideoComposition, maximumSize: .init(width: 160, height: 90))
            for index in candidates.indices where !candidates[index].preserve {
                try Task.checkCancellation()
                candidates[index].preserve = try await screenChanges(in: candidates[index].cut, generator: frames)
            }
            try Task.checkCancellation()
            return NarrationPauseReview(directory: directory, duration: media.outputDuration, candidates: candidates)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    static func audibleRecordingRanges(in plan: ProjectTimelineMediaPlan, project: RecorderProject) -> [MediaTimeRange] {
        plan.timelineMap.segments.flatMap { segment -> [MediaTimeRange] in
            guard !segment.isInserted else { return [] }
            let overrides = project.timeline.primarySegmentAudioOverrides[segment.id]
            var ranges: [TimelineMediaSlice] = []
            if !(overrides?.isSystemMuted ?? project.audio.isSystemMuted),
               (overrides?.systemVolume ?? project.audio.systemVolume) > 0 {
                ranges += plan.systemAudio?.slices.filter { $0.segmentID == segment.id } ?? []
            }
            if !(overrides?.isMicrophoneMuted ?? project.audio.isMicrophoneMuted),
               (overrides?.microphoneVolume ?? project.audio.microphoneVolume) > 0 {
                ranges += plan.microphone?.slices.filter { $0.segmentID == segment.id } ?? []
            }
            // Both microphones and system sound may cover the same time, or
            // one may start late. An empty leading track is not a pause.
            var merged: [MediaTimeRange] = []
            for slice in ranges.sorted(by: { $0.outputStart < $1.outputStart }) {
                if let last = merged.last, last.end >= slice.outputStart {
                    merged[merged.count - 1] = MediaTimeRange(start: last.start, duration: max(last.end, slice.outputEnd) - last.start)!
                } else if let range = MediaTimeRange(start: slice.outputStart, duration: slice.duration) { merged.append(range) }
            }
            return merged
        }
    }

    static func proposals(gaps: [MediaTimeRange], audible: [MediaTimeRange], plan: ProjectTimelineMediaPlan,
                          timeline: ProjectTimeline) -> [NarrationPauseCandidate] {
        // Intersect with genuine recording audio only. Keep 150 ms at each
        // edge so noise-floor classification cannot shave off a quiet onset.
        var results: [NarrationPauseCandidate] = []
        for gap in gaps {
            for span in audible where gap.start < span.end && gap.end > span.start {
                let start = max(gap.start, span.start), end = min(gap.end, span.end)
                guard end - start >= 1.0,
                      end - start < span.duration - 0.05,
                      let cut = MediaTimeRange(start: start + 0.15, duration: end - start - 0.30) else { continue }
                let caption = timeline.subtitleCues.contains { $0.timing.startTime < cut.end && $0.timing.endTime > cut.start }
                let pointer = plan.pointer.segments.first { $0.outputRange.start <= cut.start && $0.outputRange.end >= cut.end }
                let interaction = pointer.map { hasOperation(in: cut, events: $0.track.events) } ?? false
                results.append(.init(cut: cut, preserve: caption || interaction))
            }
        }
        return results.sorted { $0.cut.start < $1.cut.start }
    }

    private static func hasOperation(in range: MediaTimeRange, events: [PointerEventRecord]) -> Bool {
        var low = 0, high = events.count
        while low < high {
            let middle = (low + high) / 2
            if events[middle].time < range.start { low = middle + 1 } else { high = middle }
        }
        var origin = low > 0 ? events[low - 1].location : nil
        for event in events[low...] {
            if event.time > range.end { break }
            if event.kind != .move { return true }
            if let origin, hypot(event.location.x - origin.x, event.location.y - origin.y) > 0.012 { return true }
            if origin == nil { origin = event.location }
        }
        return false
    }

    private static func screenChanges(in range: MediaTimeRange, generator: PausedPreviewFrameRequest) async throws -> Bool {
        let count = min(16, max(3, Int(ceil(min(7.5, range.duration) * 2)) + 1))
        var previous: [UInt8]?
        for n in 0..<count {
            try Task.checkCancellation()
            let time = range.start + range.duration * Double(n) / Double(count - 1)
            let image: CGImage
            do {
                image = try await withTaskCancellationHandler {
                    try await generator.image(at: CMTime(seconds: time, preferredTimescale: 60_000))
                } onCancel: { generator.cancel() }
            } catch {
                try Task.checkCancellation()
                return true // insufficient evidence; leave the interval for manual review
            }
            let width = 96, height = 54
            var pixels = [UInt8](repeating: 0, count: width * height)
            let rendered = pixels.withUnsafeMutableBytes { bytes in
                guard let ctx = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                ctx.interpolationQuality = .medium
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard rendered else { return true }
            if let previous {
                let changed = zip(previous, pixels).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 18 ? 1 : 0) }
                if changed > pixels.count / 120 { return true }
            }
            previous = pixels
        }
        return false
    }

    /// Listen to the actual rendered recording mix on both sides of the seam;
    /// the two clips join on an AVComposition clock without a timer or seek gap.
    @MainActor
    func audition(_ candidate: NarrationPauseCandidate, shortened: Bool) async throws -> AVPlayerItem {
        let asset = AVURLAsset(url: audioURL)
        guard let source = try await asset.loadTracks(withMediaType: .audio).first else { throw VideoExporterError.noAudioToExport }
        let bounds = try await source.load(.timeRange)
        let start = max(0, candidate.cut.start - 1.1), end = min(duration, candidate.cut.end + 1.1)
        let segments = shortened ? [(start, candidate.cut.start), (candidate.cut.end, end)] : [(start, end)]
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw VideoExporterError.cannotCreateSession }
        for (a, b) in segments where b > a {
            let window = CMTimeRange(start: CMTime(seconds: a, preferredTimescale: 48_000),
                                     end: CMTime(seconds: b, preferredTimescale: 48_000))
            let available = CMTimeRangeGetIntersection(window, otherRange: bounds)
            if available.duration > .zero { try track.insertTimeRange(available, of: source, at: composition.duration) }
        }
        return AVPlayerItem(asset: composition)
    }
}
