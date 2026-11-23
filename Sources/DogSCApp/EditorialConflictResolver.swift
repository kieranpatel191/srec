import Foundation
import RecorderCore

/// A small planning seam shared by tutorial packaging and automatic camera
/// motion. Full-screen scenes reserve their time before motion is committed so
/// a valid zoom never disappears underneath a chapter or outro.
enum EditorialConflictResolver {
    static let minimumMotionDuration = 1.2
    static let edgeEpsilon = 0.000_001

    /// Return a visible window for a candidate after reserved full-screen
    /// intervals are removed. A candidate may move just after a conflicting
    /// card, which is preferable to silently dropping a meaningful zoom.
    static func visibleMotion(
        _ candidate: ZoomAnimationClip,
        avoiding reserved: [OverlayTiming],
        duration: TimeInterval
    ) -> ZoomAnimationClip? {
        let originalStart = max(0, candidate.startTime)
        let requestedDuration = min(candidate.duration, duration)
        guard requestedDuration >= minimumMotionDuration else { return nil }

        var windows: [(start: TimeInterval, end: TimeInterval)] = [(0, duration)]
        for interval in reserved.sorted(by: { $0.startTime < $1.startTime }) {
            let start = max(0, interval.startTime)
            let end = min(duration, interval.endTime)
            guard end > start + edgeEpsilon else { continue }
            var next: [(start: TimeInterval, end: TimeInterval)] = []
            for window in windows {
                if end <= window.start + edgeEpsilon || start >= window.end - edgeEpsilon {
                    next.append(window)
                    continue
                }
                if start - window.start >= minimumMotionDuration { next.append((window.start, start)) }
                if window.end - end >= minimumMotionDuration { next.append((end, window.end)) }
            }
            windows = next
        }

        let choices = windows.compactMap { window -> (start: TimeInterval, end: TimeInterval)? in
            guard window.end - window.start >= minimumMotionDuration else { return nil }
            let proposedStart: TimeInterval
            if originalStart >= window.start && originalStart + requestedDuration <= window.end {
                proposedStart = originalStart
            } else if window.start >= originalStart {
                proposedStart = window.start
            } else {
                proposedStart = max(window.start, window.end - requestedDuration)
            }
            let proposedEnd = min(window.end, proposedStart + requestedDuration)
            guard proposedEnd - proposedStart >= minimumMotionDuration else { return nil }
            return (proposedStart, proposedEnd)
        }
        let originalEnd = originalStart + requestedDuration
        let originalIsBlocked = reserved.contains {
            $0.startTime < originalEnd - edgeEpsilon && originalStart < $0.endTime - edgeEpsilon
        }
        guard let selected = choices.sorted(by: {
            if originalIsBlocked {
                let leftIsAfter = $0.start >= originalEnd - edgeEpsilon
                let rightIsAfter = $1.start >= originalEnd - edgeEpsilon
                if leftIsAfter != rightIsAfter { return leftIsAfter }
            }
            let leftDistance = abs($0.start - originalStart)
            let rightDistance = abs($1.start - originalStart)
            if abs(leftDistance - rightDistance) > edgeEpsilon { return leftDistance < rightDistance }
            return ($0.end - $0.start) > ($1.end - $1.start)
        }).first else { return nil }

        var result = candidate
        result.startTime = selected.start
        result.endTime = selected.end
        result.enterDuration = min(candidate.enterDuration, result.duration * 0.42)
        result.exitDuration = min(candidate.exitDuration, result.duration * 0.42)
        result.preferredEnterDuration = candidate.preferredEnterDuration.map { min($0, result.duration * 0.42) }
        result.preferredExitDuration = candidate.preferredExitDuration.map { min($0, result.duration * 0.42) }
        result.transitionIntentVersion = max(candidate.transitionIntentVersion, 1)
        return result
    }

    /// Resolve a batch in source order. Existing motion is already protected
    /// by the caller and is therefore included in the reserved intervals.
    static func visibleMotions(
        _ candidates: [ZoomAnimationClip],
        avoiding reserved: [OverlayTiming],
        existing: [ZoomAnimationClip] = [],
        duration: TimeInterval
    ) -> [ZoomAnimationClip] {
        var occupied = reserved + existing.map { OverlayTiming(startTime: $0.startTime, duration: $0.duration) }
        var result: [ZoomAnimationClip] = []
        for candidate in candidates.sorted(by: { $0.startTime < $1.startTime }) {
            guard let resolved = visibleMotion(candidate, avoiding: occupied, duration: duration) else { continue }
            result.append(resolved)
            occupied.append(OverlayTiming(startTime: resolved.startTime, duration: resolved.duration))
        }
        return result
    }
}

/// Display cleanup stays separate from the recognizer evidence. The planner
/// can use the cleaned cues for the timeline while retaining raw narration for
/// audit, AI evidence and later subtitle review.
enum SubtitleQualityPass {
    static func normalize(_ cues: [SubtitleCue]) -> [SubtitleCue] {
        var result: [SubtitleCue] = []
        for original in SubtitleText.normalized(cues).sorted(by: { $0.timing.startTime < $1.timing.startTime }) {
            var cue = original
            cue.text = normalizedSpacing(cue.text)
            cue.secondaryText = cue.secondaryText.map(normalizedSpacing).flatMap { $0.isEmpty ? nil : $0 }
            guard !cue.text.isEmpty else { continue }

            if let previousIndex = result.indices.last,
               shouldMerge(result[previousIndex], cue) {
                let previous = result[previousIndex]
                let separator = previous.text.hasSuffix("，") || previous.text.hasSuffix(",") ? "" : " "
                result[previousIndex].text += separator + cue.text
                result[previousIndex].timing = OverlayTiming(
                    startTime: previous.timing.startTime,
                    duration: cue.timing.endTime - previous.timing.startTime
                )
                if let secondary = cue.secondaryText, !secondary.isEmpty {
                    let old = result[previousIndex].secondaryText ?? ""
                    result[previousIndex].secondaryText = old.isEmpty ? secondary : old + " " + secondary
                }
            } else {
                result.append(cue)
            }
        }
        return result
    }

    private static func normalizedSpacing(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func shouldMerge(_ previous: SubtitleCue, _ next: SubtitleCue) -> Bool {
        let gap = next.timing.startTime - previous.timing.endTime
        guard gap >= -0.02, gap <= 0.16 else { return false }
        guard previous.text.count < 58, next.text.count < 58 else { return false }
        if previous.text.hasSuffix("。") || previous.text.hasSuffix("！") || previous.text.hasSuffix("？") { return false }
        return !previous.text.hasSuffix("，") && !previous.text.hasSuffix(",")
    }
}
