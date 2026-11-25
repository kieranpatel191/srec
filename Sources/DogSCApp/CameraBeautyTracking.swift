import CoreImage
import Foundation
import Vision

/// A face provider owns its own temporal model and converts analysis frames
/// into the normalized `FaceRegion` representation used by the renderer.
/// Vision remains the zero-dependency default. MediaPipe implements this same
/// boundary so provider A/B tests never fork the rendering or recording path.
protocol CameraBeautyFaceProvider: AnyObject, Sendable {
    var name: String { get }
    var isAvailable: Bool { get }
    func detect(in image: CIImage, context: CIContext, time: TimeInterval)
        -> [CameraBeautyRenderer.FaceRegion]
    func reset()
}

struct CameraBeautyFrame: Sendable {
    struct Identity: Equatable, Sendable {
        let sourceID: UUID?
        let mediaGeneration: UInt64
        let discontinuityID: UInt64
    }
    let tracker: CameraBeautyTracker
    let time: TimeInterval
    var sourceID: UUID? = nil
    var mediaGeneration: UInt64 = 0
    var discontinuityID: UInt64 = 0
    var identity: Identity {
        Identity(sourceID: sourceID, mediaGeneration: mediaGeneration, discontinuityID: discontinuityID)
    }
}

/// Geometry and strength only: never blend successive image recipes, which
/// would retain a growing chain of camera buffers and blur moving faces.
struct CameraBeautyContinuity {
    struct Track {
        let id: UUID
        var region: CameraBeautyRenderer.FaceRegion
        var target: CameraBeautyRenderer.FaceRegion
        var lastDetection: TimeInterval
    }
    private(set) var tracks: [Track] = []
    private var lastTime: TimeInterval?

    mutating func update(at time: TimeInterval, detected: [CameraBeautyRenderer.FaceRegion]?,
                         tracked: [UUID: CGRect] = [:]) -> [Track] {
        let firstFrame = lastTime == nil
        let dt = max(time - (lastTime ?? time - 1.0 / 30), 0)
        lastTime = time
        for index in tracks.indices {
            if let bounds = tracked[tracks[index].id] {
                tracks[index].target = Self.remap(tracks[index].target, to: bounds)
            }
        }
        var unmatched = Set(tracks.indices)
        for region in detected ?? [] {
            let match = unmatched.min { Self.distance(tracks[$0].target.bounds, region.bounds)
                < Self.distance(tracks[$1].target.bounds, region.bounds) }
            if let index = match, Self.distance(tracks[index].target.bounds, region.bounds) < 0.9 {
                unmatched.remove(index)
                var next = Self.remap(tracks[index].target, to: region.bounds)
                for slot in region.protectedRegions.indices {
                    let feature = region.protectedRegions[slot]
                    if slot >= next.protectedRegions.count { next.protectedRegions.append(feature) }
                    else if !feature.isNull { next.protectedRegions[slot] = feature }
                }
                next.landmarks = region.landmarks
                next.faceContour = region.faceContour
                next.landmarkPoints = region.landmarkPoints
                next.mesh = region.mesh
                tracks[index].target = next
                tracks[index].lastDetection = time
            } else {
                var next = region
                // A fresh paused/seek frame must show the requested strength
                // immediately; only a later reacquisition needs a fade-in.
                next.opacity = firstFrame ? 1 : 0
                tracks.append(Track(id: UUID(), region: next, target: region, lastDetection: time))
            }
        }
        for index in tracks.indices {
            tracks[index].region = Self.stabilize(tracks[index].region, toward: tracks[index].target, dt: dt)
            // Keep through a single-frame blink (~60 ms), then fade rapidly so
            // occlusion or leaving the frame never leaves a ghost face mesh.
            let age = time - tracks[index].lastDetection
            let target = min(max(1 - (age - 0.06) / 0.08, 0), 1)
            let current = tracks[index].region.opacity
            let step = target >= current ? dt / 0.045 : dt / 0.065
            tracks[index].region.opacity = current + min(max(target - current, -step), step)
        }
        tracks.removeAll { time - $0.lastDetection > 0.15 && $0.region.opacity < 0.18 }
        return tracks
    }

    private static func stabilize(_ old: CameraBeautyRenderer.FaceRegion,
                                  toward target: CameraBeautyRenderer.FaceRegion, dt: Double) -> CameraBeautyRenderer.FaceRegion {
        let a = old.bounds, b = target.bounds
        let size = max(a.width, a.height, 0.001)
        let movement = hypot(a.midX - b.midX, a.midY - b.midY)
        let positionAlpha = 1 - exp(-dt / (0.055 / (1 + movement / size * 30)))
        let sizeAlpha = 1 - exp(-dt / 0.18)
        func approach(_ from: Double, _ to: Double, alpha: Double, tolerance: Double) -> Double {
            abs(to - from) <= tolerance ? from : from + (to - from) * alpha
        }
        let width = approach(a.width, b.width, alpha: sizeAlpha, tolerance: a.width * 0.01)
        let height = approach(a.height, b.height, alpha: sizeAlpha, tolerance: a.height * 0.01)
        let x = approach(a.midX, b.midX, alpha: positionAlpha, tolerance: size * 0.004)
        let y = approach(a.midY, b.midY, alpha: positionAlpha, tolerance: size * 0.004)
        let bounds = CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
        var result = remap(old, to: bounds)
        let previousMapped = result.protectedRegions
        // Landmark slots are stable (left eye, right eye, brows, lips). Smooth
        // in face-local coordinates so translating a face cannot pull its
        // feature protection toward a different feature or behind the face.
        let featureAlpha = 1 - exp(-dt / 0.09)
        result.protectedRegions = target.protectedRegions.enumerated().map { slot, feature in
            let previous = slot < old.protectedRegions.count ? old.protectedRegions[slot] : .null
            guard !feature.isNull else {
                return slot < previousMapped.count ? previousMapped[slot] : .null
            }
            func local(_ rect: CGRect, in face: CGRect) -> CGRect {
                CGRect(x: (rect.minX - face.minX) / face.width, y: (rect.minY - face.minY) / face.height,
                       width: rect.width / face.width, height: rect.height / face.height)
            }
            var value = local(feature, in: b)
            if !previous.isNull {
                let oldValue = local(previous, in: a)
                value = CGRect(
                    x: approach(oldValue.minX, value.minX, alpha: featureAlpha, tolerance: 0.008),
                    y: approach(oldValue.minY, value.minY, alpha: featureAlpha, tolerance: 0.008),
                    width: approach(oldValue.width, value.width, alpha: featureAlpha, tolerance: 0.008),
                    height: approach(oldValue.height, value.height, alpha: featureAlpha, tolerance: 0.008))
            }
            return CGRect(x: bounds.minX + value.minX * bounds.width, y: bounds.minY + value.minY * bounds.height,
                          width: value.width * bounds.width, height: value.height * bounds.height)
        }
        result.landmarks = target.landmarks.map { feature in
            guard !feature.isNull else { return .null }
            let value = CGRect(x: (feature.minX - b.minX) / b.width,
                               y: (feature.minY - b.minY) / b.height,
                               width: feature.width / b.width,
                               height: feature.height / b.height)
            return CGRect(x: bounds.minX + value.minX * bounds.width,
                          y: bounds.minY + value.minY * bounds.height,
                          width: value.width * bounds.width,
                          height: value.height * bounds.height)
        }
        result.faceContour = target.faceContour.map { point in
            CGPoint(x: bounds.minX + (point.x - b.minX) / b.width * bounds.width,
                    y: bounds.minY + (point.y - b.minY) / b.height * bounds.height)
        }
        result.landmarkPoints = blendPoints(old.landmarkPoints, target.landmarkPoints,
                                            oldBounds: a, targetBounds: b,
                                            resultBounds: bounds, alpha: featureAlpha)
        result.mesh = stabilizeMesh(old.mesh, target: target.mesh,
                                    oldBounds: a, targetBounds: b, resultBounds: bounds,
                                    alpha: featureAlpha)
        result.blendShapes = target.blendShapes
        return result
    }

    private static func stabilizeMesh(_ old: CameraBeautyRenderer.FacialMesh,
                                      target: CameraBeautyRenderer.FacialMesh,
                                      oldBounds: CGRect, targetBounds: CGRect,
                                      resultBounds: CGRect, alpha: Double)
        -> CameraBeautyRenderer.FacialMesh {
        func blend(_ previous: [CGPoint], _ next: [CGPoint]) -> [CGPoint] {
            guard !next.isEmpty else { return remapPoints(previous, from: oldBounds, to: resultBounds) }
            guard !previous.isEmpty else { return remapPoints(next, from: targetBounds, to: resultBounds) }
            guard previous.count == next.count else {
                return remapPoints(next, from: targetBounds, to: resultBounds)
            }
            let remappedPrevious = remapPoints(previous, from: oldBounds, to: targetBounds)
            let blended = zip(remappedPrevious, next).map { lhs, rhs in
                CGPoint(x: lhs.x + (rhs.x - lhs.x) * alpha,
                        y: lhs.y + (rhs.y - lhs.y) * alpha)
            }
            return remapPoints(blended, from: targetBounds, to: resultBounds)
        }
        return CameraBeautyRenderer.FacialMesh(
            leftEye: blend(old.leftEye, target.leftEye),
            rightEye: blend(old.rightEye, target.rightEye),
            leftEyebrow: blend(old.leftEyebrow, target.leftEyebrow),
            rightEyebrow: blend(old.rightEyebrow, target.rightEyebrow),
            nose: blend(old.nose, target.nose),
            noseCrest: blend(old.noseCrest, target.noseCrest),
            lips: blend(old.lips, target.lips),
            contour: blend(old.contour, target.contour),
            densePoints: blendPoints(old.densePoints, target.densePoints,
                                     oldBounds: oldBounds, targetBounds: targetBounds,
                                     resultBounds: resultBounds, alpha: alpha))
    }

    private static func blendPoints(_ old: [CGPoint], _ target: [CGPoint],
                                    oldBounds: CGRect, targetBounds: CGRect,
                                    resultBounds: CGRect, alpha: Double) -> [CGPoint] {
        guard !target.isEmpty else { return remapPoints(old, from: oldBounds, to: resultBounds) }
        guard !old.isEmpty, old.count == target.count else {
            return remapPoints(target, from: targetBounds, to: resultBounds)
        }
        let remappedOld = remapPoints(old, from: oldBounds, to: targetBounds)
        let blended = zip(remappedOld, target).map { lhs, rhs in
            CGPoint(x: lhs.x + (rhs.x - lhs.x) * alpha,
                    y: lhs.y + (rhs.y - lhs.y) * alpha)
        }
        return remapPoints(blended, from: targetBounds, to: resultBounds)
    }

    private static func remapPoints(_ points: [CGPoint], from old: CGRect, to new: CGRect) -> [CGPoint] {
        guard old.width > 0, old.height > 0 else { return points }
        return points.map { point in
            CGPoint(x: new.minX + (point.x - old.minX) / old.width * new.width,
                    y: new.minY + (point.y - old.minY) / old.height * new.height)
        }
    }

    private static func distance(_ a: CGRect, _ b: CGRect) -> Double {
        let size = max(a.width, a.height, b.width, b.height, 0.001)
        return hypot(a.midX - b.midX, a.midY - b.midY) / size
            + abs(log(max(b.width, 0.001) / max(a.width, 0.001))) * 0.3
    }

    private static func remap(_ region: CameraBeautyRenderer.FaceRegion, to bounds: CGRect) -> CameraBeautyRenderer.FaceRegion {
        let old = region.bounds
        guard old.width > 0, old.height > 0 else { return region }
        var result = region
        result.bounds = bounds
        result.protectedRegions = region.protectedRegions.map {
            guard !$0.isNull else { return .null }
            return CGRect(x: bounds.minX + ($0.minX - old.minX) / old.width * bounds.width,
                   y: bounds.minY + ($0.minY - old.minY) / old.height * bounds.height,
                   width: $0.width / old.width * bounds.width, height: $0.height / old.height * bounds.height)
        }
        result.landmarks = region.landmarks.map {
            guard !$0.isNull else { return .null }
            return CGRect(x: bounds.minX + ($0.minX - old.minX) / old.width * bounds.width,
                          y: bounds.minY + ($0.minY - old.minY) / old.height * bounds.height,
                          width: $0.width / old.width * bounds.width,
                          height: $0.height / old.height * bounds.height)
        }
        result.faceContour = region.faceContour.map {
            CGPoint(x: bounds.minX + ($0.x - old.minX) / old.width * bounds.width,
                    y: bounds.minY + ($0.y - old.minY) / old.height * bounds.height)
        }
        result.landmarkPoints = remapPoints(region.landmarkPoints, from: old, to: bounds)
        result.mesh = CameraBeautyRenderer.FacialMesh(
            leftEye: remapPoints(region.mesh.leftEye, from: old, to: bounds),
            rightEye: remapPoints(region.mesh.rightEye, from: old, to: bounds),
            leftEyebrow: remapPoints(region.mesh.leftEyebrow, from: old, to: bounds),
            rightEyebrow: remapPoints(region.mesh.rightEyebrow, from: old, to: bounds),
            nose: remapPoints(region.mesh.nose, from: old, to: bounds),
            noseCrest: remapPoints(region.mesh.noseCrest, from: old, to: bounds),
            lips: remapPoints(region.mesh.lips, from: old, to: bounds),
            contour: remapPoints(region.mesh.contour, from: old, to: bounds),
            densePoints: remapPoints(region.mesh.densePoints, from: old, to: bounds))
        return result
    }
}

/// One owner per live processor, preview surface or export job. All Vision
/// state is serialized; source changes and seeks cannot borrow another face.
final class CameraBeautyTracker: @unchecked Sendable {
    private let lock = NSLock()
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private var sequence = VNSequenceRequestHandler()
    private var requests: [UUID: VNTrackObjectRequest] = [:]
    private var trackingBounds: [UUID: CGRect] = [:]
    private var continuity = CameraBeautyContinuity()
    private var identity: CameraBeautyFrame.Identity?
    private var extent = CGRect.zero
    private var lastTime: TimeInterval?
    private var lastDetection = -Double.infinity
    private var lastSource: CIImage?
    private var lastRegions: [CameraBeautyRenderer.FaceRegion] = []
    private let detect: (CIImage, CIContext) -> [CameraBeautyRenderer.FaceRegion]
    private let provider: CameraBeautyFaceProvider?

    init(detect: @escaping (CIImage, CIContext) -> [CameraBeautyRenderer.FaceRegion] = CameraBeautyRenderer.detectFaces) {
        self.detect = detect
        self.provider = nil
    }

    init(provider: CameraBeautyFaceProvider?) {
        self.detect = CameraBeautyRenderer.detectFaces
        self.provider = provider
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        clear()
    }

    private func clear() {
        sequence = VNSequenceRequestHandler()
        requests = [:]
        trackingBounds = [:]
        continuity = CameraBeautyContinuity()
        identity = nil
        lastTime = nil
        lastDetection = -.infinity
        lastSource = nil
        lastRegions = []
        provider?.reset()
    }

    var providerName: String { provider?.name ?? "Vision Face Mesh" }

    func regions(for source: CIImage, frame: CameraBeautyFrame) -> [CameraBeautyRenderer.FaceRegion] {
        lock.lock(); defer { lock.unlock() }
        guard frame.time.isFinite else { clear(); return [] }
        if identity != frame.identity || extent != source.extent
            || lastTime.map({ frame.time < $0 || frame.time - $0 > 0.3 }) == true {
            clear()
        }
        identity = frame.identity
        extent = source.extent
        lastTime = frame.time
        if lastSource === source { return lastRegions }
        let image = CameraBeautyRenderer.analysisImage(source)
        var tracked: [UUID: CGRect] = [:]
        if !requests.isEmpty {
            do {
                try sequence.perform(Array(requests.values), on: image, orientation: .up)
                for (id, request) in requests {
                    if let observation = request.results?.first as? VNDetectedObjectObservation, observation.confidence >= 0.5 {
                        // Object-tracker scale differs from the face detector's
                        // box. Use inter-frame translation only; face detection
                        // remains the authority for face size and landmarks.
                        let bounds = observation.boundingBox
                        if let previous = trackingBounds[id], let face = continuity.tracks.first(where: { $0.id == id }) {
                            let dx = bounds.midX - previous.midX, dy = bounds.midY - previous.midY
                            if hypot(dx, dy) < max(face.target.bounds.width, face.target.bounds.height) * 0.35 {
                                tracked[id] = face.target.bounds.offsetBy(dx: dx, dy: dy)
                            }
                        }
                        trackingBounds[id] = bounds
                        request.inputObservation = observation
                    }
                }
            } catch {
                sequence = VNSequenceRequestHandler()
                requests = [:]
                trackingBounds = [:]
            }
        }
        var detected: [CameraBeautyRenderer.FaceRegion]?
        let detectionInterval: TimeInterval = (provider?.isAvailable == true) ? 0.03 : 0.06
        if frame.time - lastDetection >= detectionInterval {
            if let provider, provider.isAvailable {
                let result = provider.detect(in: image, context: context, time: frame.time)
                // A provider can be initialized successfully and still return
                // no face for a frame. Vision remains the safety net for
                // transient model misses and camera changes.
                detected = result.isEmpty ? detect(image, context) : result
            } else {
                detected = detect(image, context)
            }
            lastDetection = frame.time
            if detected?.isEmpty == true {
                // Explicit detector miss (occlusion / left frame): stop generic
                // box tracking from following hands or background furniture.
                requests = [:]
                trackingBounds = [:]
                tracked = [:]
            }
        }
        let faces = continuity.update(at: frame.time, detected: detected, tracked: tracked)
        let ids = Set(faces.map(\.id))
        requests = requests.filter { ids.contains($0.key) }
        trackingBounds = trackingBounds.filter { ids.contains($0.key) }
        if detected?.isEmpty != true {
            for face in faces where requests[face.id] == nil && face.region.opacity > 0.05 {
                let request = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: face.region.bounds))
                request.trackingLevel = .accurate
                requests[face.id] = request
            }
        }
        lastSource = source
        lastRegions = faces.map(\.region)
        return lastRegions
    }
}
