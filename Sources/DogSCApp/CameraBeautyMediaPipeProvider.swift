import CoreImage
import CoreVideo
import Foundation
import MediaPipeTasksVisionFaceLandmarker

enum CameraBeautyFaceProviderMode: String, Sendable {
    case automatic
    case vision
    case mediapipe
}

/// Provider selection is explicit so QA can compare the paths without
/// changing the renderer. `automatic` prefers MediaPipe when its model and
/// native slice are available, then falls back to Vision. `vision` keeps the
/// existing path. `mediapipe` also falls back when initialization fails.
enum CameraBeautyFaceProviderFactory {
    static func make(mode: CameraBeautyFaceProviderMode? = nil) -> CameraBeautyFaceProvider? {
        let environment = ProcessInfo.processInfo.environment["SREC_FACE_PROVIDER"]
        let configured = environment
            ?? UserDefaults.standard.string(forKey: "camera.face-provider")
            ?? CameraBeautyFaceProviderMode.automatic.rawValue
        let selected = mode ?? CameraBeautyFaceProviderMode(
            rawValue: configured.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        ) ?? .vision
        guard selected != .vision else { return nil }
        let provider = CameraBeautyMediaPipeProvider()
        return provider.isAvailable ? provider : nil
    }
}

/// Optional high-density face provider. The package is loaded with the app,
/// but Vision remains the fallback whenever the native Apple Silicon slice or
/// the MediaPipe model cannot be initialized.
final class CameraBeautyMediaPipeProvider: CameraBeautyFaceProvider, @unchecked Sendable {
    let name = "MediaPipe Face Mesh · 478"
    private let lock = NSLock()
    private var tracker: (any FaceLandmarkTracking)?

    var isAvailable: Bool {
        lock.lock(); defer { lock.unlock() }
        return tracker != nil && MediaPipeFaceTrackingSupport.isAvailable
    }

    init() {
        guard MediaPipeFaceTrackingSupport.isAvailable else { return }
        tracker = try? MediaPipeFaceTrackingFactory.makeTracker(configuration: .init(
            numberOfFaces: 1,
            minimumDetectionConfidence: 0.55,
            minimumPresenceConfidence: 0.55,
            minimumTrackingConfidence: 0.55,
            outputsBlendShapes: true,
            outputsTransform: true,
            inferenceBackend: .cpu
        ))
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        guard MediaPipeFaceTrackingSupport.isAvailable else {
            tracker = nil
            return
        }
        tracker = try? MediaPipeFaceTrackingFactory.makeTracker(configuration: .init(
            numberOfFaces: 1,
            minimumDetectionConfidence: 0.55,
            minimumPresenceConfidence: 0.55,
            minimumTrackingConfidence: 0.55,
            outputsBlendShapes: true,
            outputsTransform: true,
            inferenceBackend: .cpu
        ))
    }

    func detect(in image: CIImage, context: CIContext, time: TimeInterval)
        -> [CameraBeautyRenderer.FaceRegion] {
        guard time.isFinite, isAvailable else { return [] }
        let extent = image.extent.integral
        guard extent.width > 1, extent.height > 1 else { return [] }
        var pixelBuffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:],
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(extent.width),
            Int(extent.height),
            kCVPixelFormatType_32BGRA,
            attributes as CFDictionary,
            &pixelBuffer
        ) == kCVReturnSuccess, let pixelBuffer else { return [] }
        context.render(
            image,
            to: pixelBuffer,
            bounds: extent,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        lock.lock()
        guard let tracker else {
            lock.unlock()
            return []
        }
        let result = try? tracker.detect(
            in: pixelBuffer,
            timestampInMilliseconds: Int((time * 1000).rounded())
        )
        lock.unlock()
        return result?.faces.compactMap(makeRegion) ?? []
    }

    private func makeRegion(_ face: DetectedFace) -> CameraBeautyRenderer.FaceRegion? {
        guard face.landmarks.count >= 468 else { return nil }
        func point(_ index: Int) -> CGPoint? {
            guard face.landmarks.indices.contains(index) else { return nil }
            let value = face.landmarks[index]
            guard value.x.isFinite, value.y.isFinite else { return nil }
            // MediaPipe uses a top-left normalized image origin. SREC's
            // renderer uses Vision/Core Image's bottom-left normalized origin.
            return CGPoint(x: CGFloat(value.x), y: 1 - CGFloat(value.y))
        }
        func points(_ indices: [Int]) -> [CGPoint] {
            indices.compactMap(point)
        }
        func rect(_ values: [CGPoint]) -> CGRect {
            guard let first = values.first else { return .null }
            var result = CGRect(origin: first, size: .zero)
            for value in values.dropFirst() { result = result.union(CGRect(origin: value, size: .zero)) }
            return result
        }
        func clamp(_ value: CGFloat) -> CGFloat { min(max(value, 0), 1) }
        func faceRect(_ values: [CGPoint]) -> CGRect {
            let raw = rect(values)
            guard !raw.isNull else { return raw }
            let expanded = raw.insetBy(dx: -0.018, dy: -0.024)
            let minX = clamp(expanded.minX), minY = clamp(expanded.minY)
            let maxX = clamp(expanded.maxX), maxY = clamp(expanded.maxY)
            return CGRect(x: minX, y: minY, width: max(maxX - minX, 0.001), height: max(maxY - minY, 0.001))
        }

        let all = face.landmarks.compactMap { value -> CGPoint? in
            guard value.x.isFinite, value.y.isFinite else { return nil }
            return CGPoint(x: CGFloat(value.x), y: 1 - CGFloat(value.y))
        }
        let bounds = faceRect(all)
        guard !bounds.isNull, bounds.width > 0.05, bounds.height > 0.05 else { return nil }

        let leftEye = points([33, 7, 163, 144, 145, 153, 154, 155, 133, 173, 157, 158, 159, 160, 161, 246])
        let rightEye = points([362, 382, 381, 380, 374, 373, 390, 249, 263, 466, 388, 387, 386, 385, 384, 398])
        let leftBrow = points([70, 63, 105, 66, 107])
        let rightBrow = points([336, 296, 334, 293, 300])
        let nose = points([1, 2, 98, 327, 168, 6, 197, 5, 4, 195, 94, 326, 97])
        let noseCrest = points([168, 6, 197, 195, 5])
        let lips = points([61, 146, 91, 181, 84, 17, 314, 405, 321, 375, 291, 308, 324, 318, 402, 317, 14, 87, 178, 88, 95])
        let contour = points([10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148, 176, 149, 150, 136, 172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109])
        let blendShapes = face.blendShapes.reduce(into: [String: Double]()) { result, entry in
            result[entry.key.rawValue] = Double(entry.value)
        }
        return CameraBeautyRenderer.FaceRegion(
            bounds: bounds,
            protectedRegions: [leftEye, rightEye, leftBrow, rightBrow, lips].map(rect),
            landmarks: [rect(nose), rect(noseCrest)],
            faceContour: contour,
            blendShapes: blendShapes,
            landmarkPoints: all,
            mesh: .init(leftEye: leftEye, rightEye: rightEye,
                        leftEyebrow: leftBrow, rightEyebrow: rightBrow,
                        nose: nose, noseCrest: noseCrest, lips: lips, contour: contour,
                        densePoints: all)
        )
    }
}
