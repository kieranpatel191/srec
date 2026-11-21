import Foundation
import RecorderCore

enum TimelineRangeRemoval {
    /// Callers validate and merge their ranges before passing them in reverse
    /// programme order. Every track ripples through the native editing rules.
    static func apply(descending ranges: [(Double, Double)], to original: RecorderProject, durations full: [UUID: Double]) throws
        -> (timeline: ProjectTimeline, count: Int, removed: Double, duration: Double, applied: [(Double, Double)]) {
        var timeline = original.timeline
        var removed = 0, removedSeconds = 0.0
        var appliedRanges: [(Double, Double)] = []
        let transition = original.motion.defaultZoomTransitionDuration
        for (start, end) in ranges {
            try Task.checkCancellation()
            for edge in [end, start] {
                let currentMap = try TimelineMap(sourceSequence: timeline.sourceSequence, sourceDurations: full)
                if currentMap.segments.contains(where: { edge > $0.outputStart + 1.0 / 120_000 && edge < $0.outputEnd - 1.0 / 120_000 }) {
                    timeline = try ProjectTimelineEditing.splitPrimarySegment(
                        in: timeline, atOutputTime: edge, newRightSegmentID: UUID(), sourceDurations: full)
                }
            }
            let after = try TimelineMap(sourceSequence: timeline.sourceSequence, sourceDurations: full)
            let inside = after.segments.filter {
                $0.outputStart >= start - 1.0 / 120_000 && $0.outputEnd <= end + 1.0 / 120_000
            }
            if let first = inside.first, let last = inside.last {
                appliedRanges.append((first.outputStart, last.outputEnd))
            }
            for segment in inside.reversed() {
                try Task.checkCancellation()
                timeline = try ProjectTimelineEditing.removePrimarySegment(
                    from: timeline, segmentID: segment.id, sourceDurations: full, defaultTransitionDuration: transition)
            }
            if !inside.isEmpty { removed += 1; removedSeconds += inside.reduce(0) { $0 + $1.outputDuration } }
        }
        let duration = try TimelineMap(sourceSequence: timeline.sourceSequence, sourceDurations: full).outputDuration
        return (timeline, removed, removedSeconds, duration, appliedRanges)
    }
}
