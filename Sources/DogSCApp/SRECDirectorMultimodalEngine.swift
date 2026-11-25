import AVFoundation
import CoreGraphics
import Foundation
import RecorderCore
import Vision

// MARK: - 1. Vision Screen UI & Button Analyzer

struct SRECDirectorVisualClickEvidence: Codable, Equatable, Sendable {
    var id: String
    var time: Double
    var clickLocation: RecorderCore.NormalizedPoint
    var recognizedLabel: String
    var labelBounds: NormalizedOverlayRect?
    var confidence: Double
}

enum SRECDirectorVisionAnalyzer {
    /// Extracts on-screen UI button/control text around the most salient pointer clicks
    /// using Apple's on-device Vision OCR (`VNRecognizeTextRequest`).
    @MainActor
    static func analyzeClickedControls(
        project: RecorderProject,
        media: EditorPreparedMedia,
        pointerEvents: [PointerEventRecord],
        maxSamples: Int = 6
    ) async -> [SRECDirectorVisualClickEvidence] {
        let clicks = pointerEvents.filter { $0.kind == .leftClick || $0.kind == .rightClick }
        guard !clicks.isEmpty else { return [] }

        // Deduplicate clicks within 2.2s so we sample distinct interaction moments
        var selectedClicks: [PointerEventRecord] = []
        for click in clicks {
            if let last = selectedClicks.last, abs(click.time - last.time) < 2.2 { continue }
            selectedClicks.append(click)
            if selectedClicks.count >= maxSamples { break }
        }
        guard !selectedClicks.isEmpty else { return [] }

        let frameReader = PausedPreviewFrameRequest(
            media.composition.primaryComposition,
            videoComposition: media.composition.primaryVideoComposition,
            maximumSize: CGSize(width: 1280, height: 720)
        )
        defer { frameReader.cancel() }

        var results: [SRECDirectorVisualClickEvidence] = []
        for (idx, click) in selectedClicks.enumerated() {
            if Task.isCancelled { break }
            let cmTime = CMTime(seconds: max(click.time, 0), preferredTimescale: 600)
            guard let cgImage = try? await frameReader.image(at: cmTime) else { continue }
            if let hit = recognizeNearestControl(in: cgImage, near: click.location) {
                results.append(
                    SRECDirectorVisualClickEvidence(
                        id: "vision-\(idx + 1)",
                        time: click.time,
                        clickLocation: click.location,
                        recognizedLabel: hit.label,
                        labelBounds: hit.rect,
                        confidence: hit.confidence
                    )
                )
            }
        }
        return results
    }

    /// Runs Vision OCR on a single CGImage (also reusable by `⌘K` Canvas Point-to-Edit!).
    static func recognizeNearestControl(
        in cgImage: CGImage,
        near normalizedPoint: RecorderCore.NormalizedPoint,
        searchRadius: Double = 0.16
    ) -> (label: String, rect: NormalizedOverlayRect, confidence: Double)? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false

        // Crop a generous ROI around the click in Vision bottom-left coordinates for 4x speed
        let vx = min(max(normalizedPoint.x, 0), 1)
        let vy = min(max(1.0 - normalizedPoint.y, 0), 1)
        let roiW = min(searchRadius * 2.4, 1.0)
        let roiH = min(searchRadius * 2.0, 1.0)
        let roiX = min(max(vx - roiW / 2, 0), 1.0 - roiW)
        let roiY = min(max(vy - roiH / 2, 0), 1.0 - roiH)
        request.regionOfInterest = CGRect(x: roiX, y: roiY, width: roiW, height: roiH)

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observations = request.results, !observations.isEmpty else { return nil }

        var best: (label: String, rect: NormalizedOverlayRect, confidence: Double, distance: Double)?
        for obs in observations {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let clean = candidate.string
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.count >= 2, clean.count <= 26,
                  clean.contains(where: { $0.isLetter || $0.isNumber }) else { continue }

            // Map ROI-local boundingBox back to full-frame top-left normalized coordinates
            let box = obs.boundingBox
            let fullVisionX = roiX + Double(box.minX) * roiW
            let fullVisionY = roiY + Double(box.minY) * roiH
            let fullW = Double(box.width) * roiW
            let fullH = Double(box.height) * roiH
            let topY = 1.0 - (fullVisionY + fullH)
            let centerX = fullVisionX + fullW / 2
            let centerY = topY + fullH / 2
            let dist = hypot(centerX - normalizedPoint.x, centerY - normalizedPoint.y)
            guard dist <= searchRadius else { continue }

            let overlayRect = NormalizedOverlayRect(
                x: fullVisionX,
                y: topY,
                width: max(fullW, 0.04),
                height: max(fullH, 0.03)
            ).clamped()
            let conf = Double(candidate.confidence)
            if best == nil || dist < best!.distance {
                best = (clean, overlayRect, max(conf, 0.68), dist)
            }
        }
        return best.map { ($0.label, $0.rect, $0.confidence) }
    }
}

// MARK: - 2. Retake Slayer, Standalone Filler Detector & Jump-Cut Camouflage

enum SpeechDisfluencyKind: String, Codable, Equatable, Sendable {
    case retake
    case filler
}

struct RetakeCutProposal: Equatable, Identifiable, Sendable {
    var id: UUID = UUID()
    var kind: SpeechDisfluencyKind
    var cutRange: MediaTimeRange
    var removedText: String
    var keptText: String
    var confidence: Double
}

enum RetakeAndFillerDetector {
    private static let standaloneFillers: Set<String> = [
        "嗯", "啊", "呃", "哦", "噢", "额", "那个", "就是", "就是说", "然后呢", "呃那个", "嗯那个",
        "um", "uh", "erm", "ah", "like", "youknow",
    ]

    private static let leadingFillerPrefixPattern = #"^(?:嗯+|啊+|呃+|哦+|额+|那个|就是说?)\s*"#

    static func analyze(
        narration: [SOPCCardNarration],
        pointerEvents: [PointerEventRecord],
        duration: Double
    ) -> [RetakeCutProposal] {
        guard narration.count >= 1, duration > 0.5 else { return [] }
        let sorted = narration.sorted { $0.start < $1.start }
        var proposals: [RetakeCutProposal] = []
        var consumedIndices = Set<Int>()

        func normalizeTokens(_ raw: String) -> String {
            let stripped = raw.replacingOccurrences(
                of: leadingFillerPrefixPattern,
                with: "",
                options: .regularExpression
            )
            return String(stripped.lowercased().filter { $0.isLetter || $0.isNumber })
        }

        func hasActiveClickOrDrag(in start: Double, _ end: Double) -> Bool {
            pointerEvents.contains { event in
                event.time >= start && event.time <= end && event.kind != .move
            }
        }

        // Pass 1: Detect Retakes (aborted prefix restart or high bigram overlap within 4.2s)
        if sorted.count >= 2 {
            for i in 0..<(sorted.count - 1) where !consumedIndices.contains(i) {
                let first = sorted[i]
                let second = sorted[i + 1]
                let gap = second.start - first.end
                guard gap >= -0.05, gap <= 4.2 else { continue }
                let normA = normalizeTokens(first.text)
                let normB = normalizeTokens(second.text)
                guard normA.count >= 3, normB.count >= 4 else { continue }

                let sharedPrefixCount = zip(normA, normB).prefix(while: { $0 == $1 }).count
                let isPrefixRestart = sharedPrefixCount >= 3 && normB.count >= normA.count
                let similarity = diceBigramSimilarity(normA, normB)
                let isRetake = isPrefixRestart || (similarity >= 0.58 && normA.count <= normB.count + 4)

                guard isRetake else { continue }
                // Leave 45ms breath margin before the clean second take so onset is never clipped
                let cutStart = max(0, first.start - 0.02)
                let cutEnd = min(duration, max(first.end + 0.02, second.start - 0.045))
                guard cutEnd - cutStart >= 0.25,
                      !hasActiveClickOrDrag(in: cutStart, cutEnd),
                      let range = MediaTimeRange(start: cutStart, duration: cutEnd - cutStart) else {
                    continue
                }
                proposals.append(
                    RetakeCutProposal(
                        kind: .retake,
                        cutRange: range,
                        removedText: first.text,
                        keptText: second.text,
                        confidence: isPrefixRestart ? 0.90 : 0.82
                    )
                )
                consumedIndices.insert(i)
            }
        }

        // Pass 2: Detect isolated standalone filler utterances ("嗯", "呃", "那个", "um", "uh")
        for (i, cue) in sorted.enumerated() where !consumedIndices.contains(i) {
            let compact = String(cue.text.lowercased().filter { $0.isLetter || $0.isNumber })
            guard !compact.isEmpty, standaloneFillers.contains(compact) else { continue }
            let cueDur = cue.end - cue.start
            guard cueDur >= 0.16, cueDur <= 1.8 else { continue }
            let cutStart = max(0, cue.start - 0.015)
            let cutEnd = min(duration, cue.end + 0.015)
            guard !hasActiveClickOrDrag(in: cutStart, cutEnd),
                  let range = MediaTimeRange(start: cutStart, duration: cutEnd - cutStart) else {
                continue
            }
            proposals.append(
                RetakeCutProposal(
                    kind: .filler,
                    cutRange: range,
                    removedText: cue.text,
                    keptText: "",
                    confidence: 0.84
                )
            )
            consumedIndices.insert(i)
        }

        return proposals.sorted { $0.cutRange.start < $1.cutRange.start }
    }

    /// Generates subtle jump-cut framing shifts (`1.13x` spring hold) across edited cut seams
    /// so removing retakes looks like an intentional two-shot editorial cut rather than a glitch.
    static func jumpCutCamouflageZooms(
        appliedCutsDescending: [(Double, Double)],
        resultingDuration: Double,
        existingZooms: [ZoomAnimationClip],
        occupiedOverlays: [OverlayTiming]
    ) -> [ZoomAnimationClip] {
        guard !appliedCutsDescending.isEmpty, resultingDuration >= 3.0 else { return [] }
        let ascending = appliedCutsDescending.sorted { $0.0 < $1.0 }
        var cumulativeRemoved = 0.0
        var seamTimes: [Double] = []
        for (start, end) in ascending where end > start {
            let seam = max(0, start - cumulativeRemoved)
            cumulativeRemoved += (end - start)
            if seam >= 0.6, seam <= resultingDuration - 1.6 {
                seamTimes.append(seam)
            }
        }

        var cams: [ZoomAnimationClip] = []
        for seam in seamTimes {
            let start = max(0, seam - 0.03)
            let end = min(resultingDuration, seam + 1.85)
            guard end - start >= 1.2 else { continue }
            let overlapsZoom = existingZooms.contains { $0.startTime < end && start < $0.endTime }
                || cams.contains { $0.startTime < end && start < $0.endTime }
            let overlapsCard = occupiedOverlays.contains { $0.startTime < end && start < $0.endTime }
            guard !overlapsZoom, !overlapsCard else { continue }
            cams.append(
                ZoomAnimationClip(
                    startTime: start,
                    endTime: end,
                    scale: 1.13,
                    focus: RecorderCore.NormalizedPoint(x: 0.5, y: 0.48),
                    origin: .automatic,
                    easing: .spring,
                    enterDuration: 0.20,
                    exitDuration: 0.45
                )
            )
            if cams.count >= 4 { break }
        }
        return cams
    }

    static func diceBigramSimilarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1.0 }
        let charsA = Array(a)
        let charsB = Array(b)
        guard charsA.count >= 2, charsB.count >= 2 else { return 0 }
        var bigramsA: [String: Int] = [:]
        for i in 0..<(charsA.count - 1) {
            bigramsA[String([charsA[i], charsA[i + 1]]), default: 0] += 1
        }
        var matches = 0
        for i in 0..<(charsB.count - 1) {
            let bg = String([charsB[i], charsB[i + 1]])
            if let count = bigramsA[bg], count > 0 {
                matches += 1
                bigramsA[bg] = count - 1
            }
        }
        return Double(2 * matches) / Double((charsA.count - 1) + (charsB.count - 1))
    }
}

// MARK: - 3. Smart Camera PiP Avoidance, Speaker Breathing & 3D Screen Choreography

enum SmartCameraChoreographer {
    /// Plans magnetic pointer-avoiding PiP glides + pure-narration speaker prominence framing.
    static func planCameraMotions(
        project: RecorderProject,
        duration: Double,
        narration: [SOPCCardNarration],
        pointerEvents: [PointerEventRecord],
        existingClips: [CameraMotionClip]
    ) -> [CameraMotionClip] {
        let hasCameraSource = project.media?.camera != nil
            || project.sources.contains(where: { $0.media.camera != nil })
        guard hasCameraSource, !project.camera.isHidden, duration >= 2.5 else { return [] }

        let basePos = project.camera.position
        let baseSize = project.camera.size
        let baseShape = project.camera.shape
        let baseRoundness = project.camera.roundness
        let collisionRadius = max(baseSize * 0.68, 0.22)

        var proposed: [CameraMotionClip] = []

        func isFree(_ start: Double, _ end: Double) -> Bool {
            let all = existingClips + proposed
            return !all.contains { clip in
                start < clip.timing.effectEndTime + 0.15 && end > clip.timing.startTime - 0.15
            }
        }

        // A. Magnetic Pointer Avoidance: when pointer enters camera PiP zone, glide to safe corner
        var idx = 0
        while idx < pointerEvents.count {
            let ev = pointerEvents[idx]
            let dist = hypot(ev.location.x - basePos.x, ev.location.y - basePos.y)
            if dist <= collisionRadius {
                let clusterStart = max(0, ev.time - 0.28)
                var clusterEnd = ev.time + 0.85
                var scan = idx + 1
                while scan < pointerEvents.count {
                    let next = pointerEvents[scan]
                    let nextDist = hypot(next.location.x - basePos.x, next.location.y - basePos.y)
                    if nextDist <= collisionRadius * 1.12, next.time - clusterEnd <= 1.4 {
                        clusterEnd = max(clusterEnd, next.time + 0.85)
                        idx = scan
                    } else if next.time > clusterEnd {
                        break
                    }
                    scan += 1
                }
                let clippedEnd = min(duration, clusterEnd)
                let holdDur = clippedEnd - clusterStart
                if holdDur >= 0.75, isFree(clusterStart, clippedEnd + 0.45) {
                    let safeCorner = safestAvoidanceCorner(from: basePos, pointerEvents: pointerEvents, start: clusterStart, end: clippedEnd)
                    let timing = TransitionTiming(
                        startTime: clusterStart,
                        duration: holdDur,
                        leadInDuration: min(0.38, holdDur * 0.45),
                        easing: .spring,
                        returnDuration: min(0.45, max(duration - clippedEnd, 0))
                    )
                    let target = CameraMotionState(
                        layout: .shape(baseShape),
                        position: safeCorner,
                        size: max(baseSize * 0.92, 0.18),
                        roundness: baseRoundness,
                        opacity: 1.0
                    )
                    proposed.append(CameraMotionClip(timing: timing, target: target))
                }
            }
            idx += 1
        }

        // B. Speaker Narrative Breathing: enlarge speaker during sustained pure talking-head moments (>3.4s without clicks)
        for cue in narration {
            let span = cue.end - cue.start
            guard span >= 3.4 else { continue }
            let hasScreenInteraction = pointerEvents.contains { ev in
                ev.time >= cue.start - 0.2 && ev.time <= cue.end + 0.2 && ev.kind != .move
            }
            guard !hasScreenInteraction else { continue }
            let start = max(0, cue.start)
            let hold = min(span - 0.3, 5.2)
            guard hold >= 1.8, isFree(start, start + hold + 0.5) else { continue }

            let inwardX = basePos.x > 0.5 ? max(basePos.x - 0.08, 0.68) : min(basePos.x + 0.08, 0.32)
            let inwardY = basePos.y > 0.5 ? max(basePos.y - 0.07, 0.66) : min(basePos.y + 0.07, 0.34)
            let timing = TransitionTiming(
                startTime: start,
                duration: hold,
                leadInDuration: 0.52,
                easing: .spring,
                returnDuration: min(0.50, max(duration - (start + hold), 0))
            )
            let target = CameraMotionState(
                layout: .shape(baseShape),
                position: RecorderCore.NormalizedPoint(x: inwardX, y: inwardY),
                size: min(baseSize * 1.28, 0.48),
                roundness: baseRoundness,
                opacity: 1.0
            )
            proposed.append(CameraMotionClip(timing: timing, target: target))
            if proposed.count >= 6 { break }
        }

        return proposed.sorted { $0.timing.startTime < $1.timing.startTime }
    }

    /// Plans 1–2 tasteful Apple-Keynote style 3D perspective spotlight moments on key demo beats.
    static func plan3DScreenHighlights(
        visualClicks: [SRECDirectorVisualClickEvidence],
        duration: Double,
        existing3D: [ScreenMotionClip],
        occupiedOverlays: [OverlayTiming],
        maxCount: Int = 2
    ) -> [ScreenMotionClip] {
        guard duration >= 5.0, maxCount > 0, !visualClicks.isEmpty else { return [] }
        var clips: [ScreenMotionClip] = []
        for hit in visualClicks {
            let start = max(0, hit.time - 0.35)
            let hold = min(2.6, duration - start - 0.55)
            guard hold >= 1.4 else { continue }
            let effectEnd = start + hold + 0.50
            let collides3D = existing3D.contains { start < $0.timing.effectEndTime && effectEnd > $0.timing.startTime }
                || clips.contains { start < $0.timing.effectEndTime && effectEnd > $0.timing.startTime }
            let collidesFullCard = occupiedOverlays.contains { start < $0.endTime && effectEnd > $0.startTime }
            guard !collides3D, !collidesFullCard else { continue }

            let tiltY = hit.clickLocation.x < 0.5 ? 6.5 : -6.5
            let tiltX = hit.clickLocation.y < 0.5 ? -3.0 : 3.0
            var focus = FocusEffect()
            focus.shape = .radial
            focus.target = .animation
            focus.size = 0.46
            focus.blur = 0.28
            focus.softness = 0.55
            focus.dimming = 0.16

            let timing = TransitionTiming(
                startTime: start,
                duration: hold,
                leadInDuration: 0.52,
                easing: .spring,
                returnDuration: 0.50
            )
            let state = ScreenMotionState(
                position: hit.clickLocation.constrained(to: 0),
                scale: 1.18,
                rotationX: tiltX,
                rotationY: tiltY,
                rotationZ: 0,
                perspective: 0.68
            )
            clips.append(ScreenMotionClip(timing: timing, target: state, focusEffect: focus))
            if clips.count >= maxCount { break }
        }
        return clips
    }

    private static func safestAvoidanceCorner(
        from base: RecorderCore.NormalizedPoint,
        pointerEvents: [PointerEventRecord],
        start: Double,
        end: Double
    ) -> RecorderCore.NormalizedPoint {
        let candidates = [
            RecorderCore.NormalizedPoint(x: base.x > 0.5 ? 0.86 : 0.14, y: 0.18),
            RecorderCore.NormalizedPoint(x: base.x > 0.5 ? 0.14 : 0.86, y: 0.82),
            RecorderCore.NormalizedPoint(x: base.x > 0.5 ? 0.14 : 0.86, y: 0.18),
            RecorderCore.NormalizedPoint(x: base.x > 0.5 ? 0.86 : 0.14, y: 0.82),
        ]
        let windowEvents = pointerEvents.filter { $0.time >= start && $0.time <= end }
        guard !windowEvents.isEmpty else { return candidates[0] }
        return candidates.max { a, b in
            let minDistA = windowEvents.map { hypot($0.location.x - a.x, $0.location.y - a.y) }.min() ?? 1
            let minDistB = windowEvents.map { hypot($0.location.x - b.x, $0.location.y - b.y) }.min() ?? 1
            return minDistA < minDistB
        } ?? candidates[0]
    }
}
