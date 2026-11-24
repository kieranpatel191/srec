import CoreImage
import CoreGraphics
import ImageIO
import RecorderCore
import Vision

/// The same image operation is used by live preview, the editor and export.
/// Each playback/capture stream owns its tracking state; still images use frame-local detection.
enum CameraBeautyRenderer {
    /// Feature points in image-normalized coordinates. Vision exposes each
    /// region as a small contour, which is more useful for local warps than a
    /// single bounding box. The arrays stay optional in practice because
    /// older frames and rectangle-only fallback observations have no mesh.
    struct FacialMesh {
        var leftEye: [CGPoint] = []
        var rightEye: [CGPoint] = []
        var leftEyebrow: [CGPoint] = []
        var rightEyebrow: [CGPoint] = []
        var nose: [CGPoint] = []
        var noseCrest: [CGPoint] = []
        var lips: [CGPoint] = []
        var contour: [CGPoint] = []
        /// Dense provider mesh in normalized image coordinates. MediaPipe
        /// Face Landmarker normally supplies 478 points.
        var densePoints: [CGPoint] = []

        var isEmpty: Bool {
            leftEye.isEmpty && rightEye.isEmpty && leftEyebrow.isEmpty &&
            rightEyebrow.isEmpty && nose.isEmpty && noseCrest.isEmpty &&
            lips.isEmpty && contour.isEmpty && densePoints.isEmpty
        }
    }

    struct FaceRegion {
        var bounds: CGRect
        var protectedRegions: [CGRect] = []
        var landmarks: [CGRect] = []
        /// Face contour points in image-normalized coordinates. Keeping the
        /// polygon alongside the box lets masks follow the jaw and cheeks.
        var faceContour: [CGPoint] = []
        /// Optional expression coefficients from a high-density provider.
        /// Vision regions leave this empty, while MediaPipe supplies the
        /// normalized ARKit blendshape channels for diagnostics and future
        /// expression-aware warps.
        var blendShapes: [String: Double] = [:]
        /// Full normalized mesh points when the provider exposes them.
        /// MediaPipe Face Landmarker supplies 478 points. Vision keeps this
        /// empty and continues to use the feature-specific mesh below.
        var landmarkPoints: [CGPoint] = []
        var opacity: Double = 1
        var mesh: FacialMesh = .init()

        init(bounds: CGRect,
             protectedRegions: [CGRect] = [],
             landmarks: [CGRect] = [],
             faceContour: [CGPoint] = [],
             blendShapes: [String: Double] = [:],
             landmarkPoints: [CGPoint] = [],
             opacity: Double = 1,
             mesh: FacialMesh = .init()) {
            self.bounds = bounds
            self.protectedRegions = protectedRegions
            self.landmarks = landmarks
            self.faceContour = faceContour
            self.blendShapes = blendShapes
            self.landmarkPoints = landmarkPoints
            self.opacity = opacity
            self.mesh = mesh
        }
    }

    private final class FaceMasks: @unchecked Sendable {
        final class Entry {
            let image: CIImage?
            init(_ image: CIImage?) { self.image = image }
        }
        let cache = NSCache<CIImage, Entry>()
        let context = CIContext(options: [.cacheIntermediates: false])

        init() { cache.countLimit = 3 }

        func mask(for source: CIImage) -> CIImage? {
            if let entry = cache.object(forKey: source) { return entry.image }
            let extent = source.extent
            let regions = detectFaces(in: analysisImage(source), context: context)
            let mask = faceMask(extent: extent, regions: regions)
            cache.setObject(Entry(mask), forKey: source)
            return mask
        }
    }

    static func analysisImage(_ source: CIImage) -> CIImage {
        let extent = source.extent
        let size = analysisSize(for: extent)
        return source.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: size.width / extent.width, y: size.height / extent.height))
    }

    static func detectFaces(in thumbnail: CIImage, context: CIContext) -> [FaceRegion] {
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(ciImage: thumbnail, orientation: .up, options: [.ciContext: context])
        let landmarkResults: [VNFaceObservation]
        do {
            try handler.perform([request])
            landmarkResults = request.results ?? []
        } catch {
            landmarkResults = []
        }
        let regions = landmarkResults.compactMap(faceRegion(from:))
        guard regions.count != landmarkResults.count || regions.isEmpty else { return regions }

        let rectangleRequest = VNDetectFaceRectanglesRequest()
        do { try handler.perform([rectangleRequest]) } catch { return regions }
        return mergeRectangleFallback(rectangleRequest.results?.map(\.boundingBox) ?? [], with: regions)
    }

    private static func faceRegion(from face: VNFaceObservation) -> FaceRegion? {
        let features = [face.landmarks?.leftEye, face.landmarks?.rightEye,
                        face.landmarks?.leftEyebrow, face.landmarks?.rightEyebrow,
                        face.landmarks?.outerLips]
        let geometryRegions = [face.landmarks?.nose, face.landmarks?.noseCrest]
        let contourRegion = face.landmarks?.faceContour
        let hasLandmarks = (features + geometryRegions + [contourRegion]).contains {
            guard let points = $0?.normalizedPoints else { return false }
            return !points.isEmpty
        }
        guard hasLandmarks else { return nil }
        func rect(for region: VNFaceLandmarkRegion2D?) -> CGRect {
            guard let points = region?.normalizedPoints, !points.isEmpty else { return .null }
            let xs = points.map(\.x), ys = points.map(\.y)
            let box = face.boundingBox
            return CGRect(x: box.minX + (xs.min() ?? 0) * box.width,
                          y: box.minY + (ys.min() ?? 0) * box.height,
                          width: ((xs.max() ?? 0) - (xs.min() ?? 0)) * box.width,
                          height: ((ys.max() ?? 0) - (ys.min() ?? 0)) * box.height)
                .insetBy(dx: -box.width * 0.035, dy: -box.height * 0.025)
        }
        let geometry = geometryRegions.map(rect(for:)).filter { !$0.isNull }
        func points(for region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            region?.normalizedPoints.map { point in
                CGPoint(x: face.boundingBox.minX + point.x * face.boundingBox.width,
                        y: face.boundingBox.minY + point.y * face.boundingBox.height)
            } ?? []
        }
        let contour = points(for: contourRegion)
        let mesh = FacialMesh(
            leftEye: points(for: face.landmarks?.leftEye),
            rightEye: points(for: face.landmarks?.rightEye),
            leftEyebrow: points(for: face.landmarks?.leftEyebrow),
            rightEyebrow: points(for: face.landmarks?.rightEyebrow),
            nose: points(for: face.landmarks?.nose),
            noseCrest: points(for: face.landmarks?.noseCrest),
            lips: points(for: face.landmarks?.outerLips),
            contour: contour)
        return FaceRegion(bounds: face.boundingBox,
                          protectedRegions: features.map(rect(for:)),
                          landmarks: geometry,
                          faceContour: contour,
                          mesh: mesh)
    }

    /// Adds rectangle-only observations for faces whose landmarks are
    /// temporarily unavailable. The overlap check prevents duplicate faces.
    static func mergeRectangleFallback(_ bounds: [CGRect], with regions: [FaceRegion]) -> [FaceRegion] {
        var merged = regions
        for bound in bounds where bound.width > 0 && bound.height > 0 {
            let duplicate = merged.contains { existing in
                let intersection = existing.bounds.intersection(bound)
                guard !intersection.isNull else { return false }
                let overlap = intersection.width * intersection.height
                let smaller = min(existing.bounds.width * existing.bounds.height,
                                  bound.width * bound.height)
                return smaller > 0 && overlap / smaller > 0.35
            }
            if !duplicate { merged.append(FaceRegion(bounds: bound)) }
        }
        return merged
    }

    private static let masks = FaceMasks()

    static func apply(to source: CIImage, settings: CameraBeautySettings, tracking: CameraBeautyFrame? = nil) -> CIImage {
        if let tracking {
            guard settings.isEnabled, valid(source.extent) else { return source }
            return apply(to: source, settings: settings, regions: tracking.tracker.regions(for: source, frame: tracking))
        }
        guard settings.isEnabled, valid(source.extent), let mask = masks.mask(for: source) else { return source }
        return apply(to: source, settings: settings, faceMask: mask, regions: [])
    }

    /// Explicit regions also let regression tests exercise skin/feature masking
    /// independently of the OS face model's recognition of a test picture.
    static func apply(to source: CIImage, settings: CameraBeautySettings, regions: [FaceRegion]) -> CIImage {
        guard settings.isEnabled, valid(source.extent),
              let mask = faceMask(extent: source.extent, regions: regions) else { return source }
        return apply(to: source, settings: settings, faceMask: mask, regions: regions)
    }

    private static func apply(to source: CIImage, settings: CameraBeautySettings, faceMask: CIImage,
                              regions: [FaceRegion]) -> CIImage {
        let extent = source.extent
        // The geometric face mask is the source of truth for the render. A
        // colour classifier can be useful as a confidence signal, but using
        // it as a hard gate makes ordinary webcam white balance turn every
        // beauty slider into a no-op. Edge protection below keeps eyes, brows
        // and lip lines intact without sacrificing visible adjustments. The
        // confidence image is clipped by the face boundary and used only for
        // edge-aware smoothing. Tonal and local effects still use the face
        // boundary as their final mask so they cannot disappear in mixed light.
        let skin = skinColorMask(for: source)
        let skinFloor = skin.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.45, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0.45, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0.45, w: 0),
            "inputBiasVector": CIVector(x: 0.55, y: 0.55, z: 0.55, w: 0)
        ]).cropped(to: extent)
        let black = CIImage(color: .black).cropped(to: extent)
        let skinMask = skinFloor.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: black,
            kCIInputMaskImageKey: faceMask
        ]).cropped(to: extent)
        let warped = applyGeometry(to: source, settings: settings, regions: regions)
        let geometryBase: CIImage
        if !regions.isEmpty,
           let fullFaceMask = Self.faceMask(extent: extent, regions: regions.map({
               FaceRegion(bounds: $0.bounds, faceContour: $0.faceContour, opacity: $0.opacity)
           })) {
            geometryBase = warped.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: source,
                kCIInputMaskImageKey: fullFaceMask
            ]).cropped(to: extent)
        } else {
            geometryBase = source
        }
        var adjusted = geometryBase
        if settings.smoothing > 0 {
            let smooth = frequencySeparatedSmooth(adjusted, strength: settings.smoothing, extent: extent)
            let protected = detailProtectedMask(skinMask, source: adjusted,
                                                strength: settings.smoothing, extent: extent)
            adjusted = smooth.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: adjusted, kCIInputMaskImageKey: protected
            ])
        }
        if settings.nasolabialSoftening > 0,
           let localMask = nasolabialMask(extent: extent, regions: regions, strength: settings.nasolabialSoftening) {
            let soft = frequencySeparatedSmooth(geometryBase, strength: settings.nasolabialSoftening, extent: extent)
            adjusted = soft.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: adjusted,
                kCIInputMaskImageKey: localMask
            ])
        }
        if settings.whitening > 0 {
            let w = settings.whitening
            adjusted = adjusted.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0),
                "inputPoint1": CIVector(x: 0.25, y: 0.25 + 0.075 * w),
                "inputPoint2": CIVector(x: 0.5, y: 0.5 + 0.10 * w),
                "inputPoint3": CIVector(x: 0.75, y: 0.75 + 0.055 * w),
                "inputPoint4": CIVector(x: 1, y: 1)
            ])
        }
        if settings.brightness > 0 || settings.warmth > 0 || settings.contrast > 0 {
            let tone = adjusted.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: settings.brightness * 0.12,
                kCIInputContrastKey: 1 + settings.contrast * 0.18,
                kCIInputSaturationKey: 1 + settings.warmth * 0.06,
            ])
            // A modest temperature shift gives a warmer, healthier look while
            // keeping the slider range normalized and avoiding neon skin tones.
            adjusted = tone.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0),
                "inputTargetNeutral": CIVector(x: 6500 - settings.warmth * 850, y: settings.warmth * 4),
            ])
        }
        if settings.clarity > 0 {
            adjusted = adjusted.applyingFilter("CISharpenLuminance", parameters: [
                kCIInputSharpnessKey: settings.clarity * 0.28,
                kCIInputRadiusKey: 1.0,
            ])
        }
        // Keep the geometry result as the background. The skin mask protects
        // eyes, brows and lips from tonal smoothing, while their geometry
        // remains visible instead of being painted back from the raw frame.
        // Keep the geometric face boundary as the final compositing mask. The
        // local treatment has already been composited into `adjusted`, and
        // using a confidence-only mask here would erase a valid local result
        // whenever the webcam's colour model is uncertain.
        let finalMask = faceMask
        return adjusted.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: geometryBase, kCIInputMaskImageKey: finalMask
        ]).cropped(to: extent)
    }

    /// Derives a soft edge-protection layer from the current image. The mask
    /// stays in the skin region, while eyes, brows, lip lines and hair edges
    /// retain more of their original detail. This is deliberately expressed
    /// with Core Image filters so preview, recording and export share it.
    private static func detailProtectedMask(_ baseMask: CIImage, source: CIImage,
                                            strength: Double, extent: CGRect) -> CIImage {
        let edges = source.clampedToExtent().applyingFilter("CIEdges", parameters: [
            kCIInputIntensityKey: 1.0 + strength * 0.2
        ]).cropped(to: extent)
        let inverted = edges.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: -0.34, y: -0.34, z: -0.34, w: 0),
            "inputGVector": CIVector(x: -0.34, y: -0.34, z: -0.34, w: 0),
            "inputBVector": CIVector(x: -0.34, y: -0.34, z: -0.34, w: 0),
            "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: 0)
        ]).applyingFilter("CIColorClamp", parameters: [
            "inputMinComponents": CIVector(x: 0.28 + (1 - strength) * 0.20,
                                             y: 0.28 + (1 - strength) * 0.20,
                                             z: 0.28 + (1 - strength) * 0.20,
                                             w: 1),
            "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
        ]).cropped(to: extent)
        return baseMask.applyingFilter("CIMultiplyCompositing", parameters: [
            kCIInputBackgroundImageKey: inverted
        ]).cropped(to: extent)
    }

    /// Builds a colour-only skin confidence map. The YCbCr cube is useful for
    /// separating neutral highlights from skin. The HSL-style cube keeps warm
    /// low-saturation tones that a single YCbCr window can reject under mixed
    /// lighting. Taking the maximum of both maps avoids punching holes into
    /// the face mask when a webcam changes exposure.
    static func skinColorMask(for source: CIImage) -> CIImage {
        let ycbcr = source.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": 32, "inputCubeData": skinCube
        ])
        let hsl = source.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": 32, "inputCubeData": hslSkinCube
        ])
        let merged = hsl.applyingFilter("CIScreenBlendMode", parameters: [
            kCIInputBackgroundImageKey: ycbcr
        ])
        return merged.cropped(to: source.extent)
    }

    /// Applies small, face-localized warps. Vision landmarks provide stable
    /// feature contours. Landmark frames use the native local mesh kernel,
    /// while rectangle-only fallback observations use CIBumpDistortion.
    private static func applyGeometry(to source: CIImage, settings: CameraBeautySettings,
                                      regions: [FaceRegion]) -> CIImage {
        guard !regions.isEmpty else { return source }
        var result = source
        for region in regions where region.opacity > 0.01 {
            let face = region.bounds
            let origin = source.extent.origin
            let width = source.extent.width
            let height = source.extent.height
            let facePixels = CGRect(x: origin.x + face.minX * width,
                                    y: origin.y + face.minY * height,
                                    width: face.width * width,
                                    height: face.height * height)
            func pixel(_ point: CGPoint) -> CGPoint {
                CGPoint(x: origin.x + point.x * width, y: origin.y + point.y * height)
            }
            func center(_ index: Int, fallback: CGPoint) -> CGPoint {
                guard index < region.protectedRegions.count else { return fallback }
                let rect = region.protectedRegions[index]
                return rect.isNull ? fallback : pixel(CGPoint(x: rect.midX, y: rect.midY))
            }
            func mean(_ points: [CGPoint], fallback: CGPoint) -> CGPoint {
                guard !points.isEmpty else { return fallback }
                let x = points.map(\.x).reduce(0, +) / CGFloat(points.count)
                let y = points.map(\.y).reduce(0, +) / CGFloat(points.count)
                return pixel(CGPoint(x: x, y: y))
            }
            func localRadius(_ points: [CGPoint], fallback: CGFloat) -> CGFloat {
                guard !points.isEmpty else { return fallback }
                let xs = points.map(\.x), ys = points.map(\.y)
                let xSpan = (xs.max() ?? 0) - (xs.min() ?? 0)
                let ySpan = (ys.max() ?? 0) - (ys.min() ?? 0)
                let radius = Swift.max(xSpan, ySpan)
                let imageScale = Swift.max(width, height)
                return Swift.max(fallback * 0.55, radius * imageScale * 1.8)
            }
            let facePoint = pixel(CGPoint(x: face.midX, y: face.midY))
            let leftEye = mean(region.mesh.leftEye,
                               fallback: center(0, fallback: CGPoint(x: facePoint.x - facePixels.width * 0.18,
                                                                      y: facePoint.y + facePixels.height * 0.08)))
            let rightEye = mean(region.mesh.rightEye,
                                fallback: center(1, fallback: CGPoint(x: facePoint.x + facePixels.width * 0.18,
                                                                       y: facePoint.y + facePixels.height * 0.08)))
            let lips = mean(region.mesh.lips,
                            fallback: center(4, fallback: CGPoint(x: facePoint.x,
                                                                   y: facePoint.y - facePixels.height * 0.16)))
            let leftBrow = mean(region.mesh.leftEyebrow,
                                fallback: center(2, fallback: CGPoint(x: leftEye.x,
                                                                       y: leftEye.y + facePixels.height * 0.12)))
            let rightBrow = mean(region.mesh.rightEyebrow,
                                 fallback: center(3, fallback: CGPoint(x: rightEye.x,
                                                                        y: rightEye.y + facePixels.height * 0.12)))
            let nosePoints = region.mesh.nose + region.mesh.noseCrest
            let noseFallback = CGPoint(x: facePoint.x, y: facePoint.y + facePixels.height * 0.02)
            let noseCenter = mean(nosePoints, fallback: region.landmarks.prefix(2).map {
                pixel(CGPoint(x: $0.midX, y: $0.midY))
            }.first ?? noseFallback)
            let contour = region.mesh.contour.isEmpty ? region.faceContour : region.mesh.contour
            func nearestContour(_ target: CGPoint, fallback: CGPoint) -> CGPoint {
                guard let point = contour.min(by: { lhs, rhs in
                    let ldx = lhs.x - target.x, ldy = lhs.y - target.y
                    let rdx = rhs.x - target.x, rdy = rhs.y - target.y
                    return ldx * ldx + ldy * ldy < rdx * rdx + rdy * rdy
                }) else { return fallback }
                return pixel(point)
            }
            let leftCheek = nearestContour(CGPoint(x: face.minX + face.width * 0.24,
                                                    y: face.minY + face.height * 0.48),
                                           fallback: CGPoint(x: facePixels.minX + facePixels.width * 0.23,
                                                             y: facePixels.minY + facePixels.height * 0.48))
            let rightCheek = nearestContour(CGPoint(x: face.minX + face.width * 0.76,
                                                     y: face.minY + face.height * 0.48),
                                            fallback: CGPoint(x: facePixels.minX + facePixels.width * 0.77,
                                                              y: facePixels.minY + facePixels.height * 0.48))
            let leftJaw = nearestContour(CGPoint(x: face.minX + face.width * 0.28,
                                                  y: face.minY + face.height * 0.27),
                                         fallback: CGPoint(x: facePixels.minX + facePixels.width * 0.28,
                                                           y: facePixels.minY + facePixels.height * 0.27))
            let rightJaw = nearestContour(CGPoint(x: face.minX + face.width * 0.72,
                                                   y: face.minY + face.height * 0.27),
                                          fallback: CGPoint(x: facePixels.minX + facePixels.width * 0.72,
                                                            y: facePixels.minY + facePixels.height * 0.27))
            func bump(_ point: CGPoint, radius: CGFloat, scale: CGFloat) {
                guard radius > 1, abs(scale) > 0.001 else { return }
                if !region.mesh.isEmpty,
                   let warped = localMeshWarp(result, center: point, radius: radius,
                                              displacement: CGPoint(
                                                // CIWarpKernel samples the source at
                                                // destination - displacement. Using the
                                                // outward vector here makes positive
                                                // feature amounts enlarge a feature, while
                                                // the existing negative cheek/jaw amounts
                                                // pull the face inward instead of pushing it
                                                // wider. The old sign inverted both paths.
                                                x: (point.x - facePoint.x) * scale * 0.85,
                                                y: (point.y - facePoint.y) * scale * 0.85)) {
                    result = warped
                    return
                }
                result = result.applyingFilter("CIBumpDistortion", parameters: [
                    "inputCenter": CIVector(x: point.x, y: point.y),
                    "inputRadius": radius,
                    "inputScale": scale
                ]).cropped(to: source.extent)
            }
            let faceRadius = max(facePixels.width * 0.58, facePixels.height * 0.48)
            let localFeatureRadius = faceRadius * 0.23
            let opacity = CGFloat(region.opacity)
            // Split slimming into cheek and jaw lobes. This keeps the eyes,
            // nose and mouth stable and avoids the rubber-sheet look of a
            // single full-face bump.
            bump(leftCheek, radius: faceRadius * 0.42,
                 scale: -0.15 * CGFloat(settings.faceSlimming) * opacity)
            bump(rightCheek, radius: faceRadius * 0.42,
                 scale: -0.15 * CGFloat(settings.faceSlimming) * opacity)
            bump(leftJaw, radius: faceRadius * 0.38,
                 scale: -0.12 * CGFloat(settings.jawline) * opacity)
            bump(rightJaw, radius: faceRadius * 0.38,
                 scale: -0.12 * CGFloat(settings.jawline) * opacity)
            bump(leftEye, radius: localRadius(region.mesh.leftEye, fallback: localFeatureRadius),
                 scale: 0.18 * CGFloat(settings.eyeEnlarge) * opacity)
            bump(rightEye, radius: localRadius(region.mesh.rightEye, fallback: localFeatureRadius),
                 scale: 0.18 * CGFloat(settings.eyeEnlarge) * opacity)
            bump(noseCenter, radius: localRadius(nosePoints, fallback: faceRadius * 0.19),
                 scale: 0.16 * CGFloat(settings.noseWidth) * opacity)
            bump(lips, radius: localRadius(region.mesh.lips, fallback: faceRadius * 0.20),
                 scale: 0.20 * CGFloat(settings.lipFullness) * opacity)
            bump(leftBrow, radius: localRadius(region.mesh.leftEyebrow, fallback: faceRadius * 0.15),
                 scale: 0.10 * CGFloat(settings.browEyeDistance) * opacity)
            bump(rightBrow, radius: localRadius(region.mesh.rightEyebrow, fallback: faceRadius * 0.15),
                 scale: 0.10 * CGFloat(settings.browEyeDistance) * opacity)
            let chin = nearestContour(CGPoint(x: face.midX, y: face.minY + face.height * 0.10),
                                      fallback: CGPoint(x: facePixels.midX,
                                                        y: facePixels.minY + facePixels.height * 0.10))
            bump(chin, radius: faceRadius * 0.28,
                 scale: 0.18 * CGFloat(settings.chinLength) * opacity)
        }
        return result
    }

    /// One GPU warp pass per landmark handle. This is the local mesh path for
    /// Vision landmark frames. Rectangle-only observations keep the older
    /// CIBumpDistortion fallback above, so camera startup remains resilient.
    private static let localMeshWarpKernel: CIWarpKernel? = CIWarpKernel(source: """
        kernel vec2 srecLocalMeshWarp(vec2 center, vec2 radius, vec2 displacement) {
            vec2 delta = destCoord() - center;
            vec2 normalized = delta / radius;
            float distance = length(normalized);
            float falloff = 1.0 - smoothstep(0.0, 1.0, distance);
            return destCoord() - displacement * falloff;
        }
        """)

    private static func localMeshWarp(_ image: CIImage, center: CGPoint, radius: CGFloat,
                                      displacement: CGPoint) -> CIImage? {
        guard let kernel = localMeshWarpKernel, radius.isFinite, radius > 1 else { return nil }
        let extent = image.extent
        let vectorRadius = CIVector(x: radius, y: radius)
        let vectorCenter = CIVector(x: center.x, y: center.y)
        let vectorDisplacement = CIVector(x: displacement.x, y: displacement.y)
        return kernel.apply(extent: extent, roiCallback: { _, rect in
            rect.insetBy(dx: -radius, dy: -radius)
        }, image: image, arguments: [vectorCenter, vectorRadius, vectorDisplacement])
    }

    /// Frequency-separated smoothing keeps a low-frequency skin base while
    /// restoring a controlled high-frequency detail layer. This avoids the
    /// waxy result of applying full-frame noise reduction directly.
    private static func frequencySeparatedSmooth(_ source: CIImage, strength: Double,
                                                 extent: CGRect) -> CIImage {
        let amount = min(max(strength, 0), 1)
        let base = source.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [
            kCIInputRadiusKey: 1.2 + amount * 2.8
        ]).cropped(to: extent)
        // Reconstruct a low-frequency base and put a measured amount of the
        // source's high-frequency texture back on top. This keeps pores and
        // fine hair visible without making the smoothing layer itself sharp.
        let highPass = source.clampedToExtent().applyingFilter("CIDifferenceBlendMode", parameters: [
            kCIInputBackgroundImageKey: base
        ]).cropped(to: extent)
        let texture = highPass.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.16 + (1 - amount) * 0.10, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0.16 + (1 - amount) * 0.10, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0.16 + (1 - amount) * 0.10, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)
        ]).cropped(to: extent)
        return texture.applyingFilter("CIAdditionCompositing", parameters: [
            kCIInputBackgroundImageKey: base
        ]).cropped(to: extent)
    }

    static func nasolabialMask(extent: CGRect, regions: [FaceRegion], strength: Double) -> CIImage? {
        guard !regions.isEmpty else { return nil }
        let size = analysisSize(for: extent)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        func pixel(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x * size.width, y: point.y * size.height)
        }
        func clamp(_ point: CGPoint, to face: CGRect) -> CGPoint {
            CGPoint(x: min(max(point.x, face.minX), face.maxX),
                    y: min(max(point.y, face.minY), face.maxY))
        }
        func mean(_ points: [CGPoint], fallback: CGPoint) -> CGPoint {
            guard !points.isEmpty else { return fallback }
            return CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count),
                           y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
        }
        let amount = CGFloat(min(max(strength, 0), 1))
        context.setStrokeColor(gray: amount, alpha: 1)
        context.setLineCap(.round)
        for region in regions {
            let face = region.bounds.insetBy(dx: -0.015, dy: -0.015)
            guard face.width > 0, face.height > 0 else { continue }
            var lips = region.mesh.lips
            if lips.isEmpty, region.protectedRegions.count > 4 {
                let rect = region.protectedRegions[4]
                if !rect.isNull, rect.width > 0, rect.height > 0 {
                    lips = [CGPoint(x: rect.minX, y: rect.midY),
                            CGPoint(x: rect.maxX, y: rect.midY)]
                }
            }
            guard !lips.isEmpty else { continue }
            var nose = region.mesh.nose + region.mesh.noseCrest
            if nose.isEmpty, let landmark = region.landmarks.first, !landmark.isNull {
                nose = [CGPoint(x: landmark.midX, y: landmark.midY)]
            }
            let mouthCenter = mean(lips, fallback: CGPoint(x: face.midX, y: face.midY))
            let noseCenter = mean(nose, fallback: CGPoint(x: face.midX,
                                                            y: mouthCenter.y + face.height * 0.18))
            let leftMouth = lips.min(by: { $0.x < $1.x }) ?? mouthCenter
            let rightMouth = lips.max(by: { $0.x < $1.x }) ?? mouthCenter
            let verticalSpan = max(abs(noseCenter.y - mouthCenter.y), face.height * 0.18)
            let upperY = max(noseCenter.y, mouthCenter.y)
            let lowerY = min(noseCenter.y, mouthCenter.y)
            let startY = upperY - verticalSpan * 0.10
            let endY = lowerY + verticalSpan * 0.08
            let noseHalfWidth = max(face.width * 0.055, abs(rightMouth.x - leftMouth.x) * 0.13)
            let leftStart = clamp(CGPoint(x: noseCenter.x - noseHalfWidth, y: startY), to: face)
            let rightStart = clamp(CGPoint(x: noseCenter.x + noseHalfWidth, y: startY), to: face)
            let leftEnd = clamp(CGPoint(x: leftMouth.x + face.width * 0.045, y: endY), to: face)
            let rightEnd = clamp(CGPoint(x: rightMouth.x - face.width * 0.045, y: endY), to: face)
            let leftControl = CGPoint(x: (leftStart.x + leftEnd.x) * 0.5 - face.width * 0.035,
                                      y: (leftStart.y + leftEnd.y) * 0.5)
            let rightControl = CGPoint(x: (rightStart.x + rightEnd.x) * 0.5 + face.width * 0.035,
                                       y: (rightStart.y + rightEnd.y) * 0.5)
            context.setLineWidth(max(4, min(16, face.width * size.width * 0.035)))
            context.beginPath()
            context.move(to: pixel(leftStart))
            context.addQuadCurve(to: pixel(leftEnd), control: pixel(leftControl))
            context.strokePath()
            context.beginPath()
            context.move(to: pixel(rightStart))
            context.addQuadCurve(to: pixel(rightEnd), control: pixel(rightControl))
            context.strokePath()

            // The fold continues upward beside the nose for some faces. Add a
            // lighter inner-eye-to-nose stroke so the same control also covers
            // the under-eye/nasojugal groove without touching the eye itself.
            let leftEye = region.mesh.leftEye
            let rightEye = region.mesh.rightEye
            guard !leftEye.isEmpty, !rightEye.isEmpty else { continue }
            let leftInner = leftEye.max(by: { $0.x < $1.x }) ?? mouthCenter
            let rightInner = rightEye.min(by: { $0.x < $1.x }) ?? mouthCenter
            let leftEyeLowerY = leftEye.map(\.y).min() ?? leftInner.y
            let rightEyeLowerY = rightEye.map(\.y).min() ?? rightInner.y
            let eyeLineStrength = amount * 0.55
            context.setStrokeColor(gray: eyeLineStrength, alpha: 1)
            context.setLineWidth(max(3, min(12, face.width * size.width * 0.024)))
            let leftUnderEyeStart = clamp(
                CGPoint(x: leftInner.x - face.width * 0.012,
                        y: leftEyeLowerY - face.height * 0.025), to: face)
            let rightUnderEyeStart = clamp(
                CGPoint(x: rightInner.x + face.width * 0.012,
                        y: rightEyeLowerY - face.height * 0.025), to: face)
            let leftUnderEyeEnd = clamp(
                CGPoint(x: noseCenter.x - noseHalfWidth * 1.15,
                        y: min(leftEyeLowerY, noseCenter.y) + verticalSpan * 0.18), to: face)
            let rightUnderEyeEnd = clamp(
                CGPoint(x: noseCenter.x + noseHalfWidth * 1.15,
                        y: min(rightEyeLowerY, noseCenter.y) + verticalSpan * 0.18), to: face)
            context.beginPath()
            context.move(to: pixel(leftUnderEyeStart))
            context.addQuadCurve(
                to: pixel(leftUnderEyeEnd),
                control: pixel(CGPoint(x: (leftUnderEyeStart.x + leftUnderEyeEnd.x) * 0.5,
                                       y: (leftUnderEyeStart.y + leftUnderEyeEnd.y) * 0.5)))
            context.strokePath()
            context.beginPath()
            context.move(to: pixel(rightUnderEyeStart))
            context.addQuadCurve(
                to: pixel(rightUnderEyeEnd),
                control: pixel(CGPoint(x: (rightUnderEyeStart.x + rightUnderEyeEnd.x) * 0.5,
                                       y: (rightUnderEyeStart.y + rightUnderEyeEnd.y) * 0.5)))
            context.strokePath()
        }
        guard let image = context.makeImage() else { return nil }
        return CIImage(cgImage: image).clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(size.width, size.height) * 0.008])
            .cropped(to: CGRect(origin: .zero, size: size))
            .transformed(by: CGAffineTransform(scaleX: extent.width / size.width, y: extent.height / size.height))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
    }

    private static func valid(_ extent: CGRect) -> Bool {
        !extent.isNull && !extent.isInfinite && extent.width > 1 && extent.height > 1
    }

    private static func analysisSize(for extent: CGRect) -> CGSize {
        let scale = min(1, 640 / max(extent.width, extent.height))
        return CGSize(width: max(2, (extent.width * scale).rounded()),
                      height: max(2, (extent.height * scale).rounded()))
    }

    private static func faceMask(extent: CGRect, regions: [FaceRegion]) -> CIImage? {
        guard !regions.isEmpty else { return nil }
        let size = analysisSize(for: extent)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        func pixels(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX * size.width, y: rect.minY * size.height,
                   width: rect.width * size.width, height: rect.height * size.height)
        }
        for region in regions {
            context.setFillColor(gray: min(max(region.opacity, 0), 1), alpha: 1)
            if region.faceContour.count >= 3 {
                let path = CGMutablePath()
                for (index, point) in region.faceContour.enumerated() {
                    let pixel = CGPoint(x: point.x * size.width, y: point.y * size.height)
                    if index == 0 { path.move(to: pixel) }
                    else { path.addLine(to: pixel) }
                }
                path.closeSubpath()
                context.addPath(path)
                context.fillPath()
            } else {
                let face = pixels(region.bounds)
                context.fillEllipse(in: face.insetBy(dx: face.width * 0.04, dy: 0))
            }
            context.setFillColor(gray: 0, alpha: 1)
            for feature in region.protectedRegions where !feature.isNull { context.fillEllipse(in: pixels(feature)) }
        }
        guard let image = context.makeImage() else { return nil }
        return CIImage(cgImage: image).clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(size.width, size.height) * 0.006])
            .cropped(to: CGRect(origin: .zero, size: size))
            .transformed(by: CGAffineTransform(scaleX: extent.width / size.width, y: extent.height / size.height))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
    }

    private static let skinCube: Data = {
        let dimension = 32
        var values = [Float]()
        values.reserveCapacity(dimension * dimension * dimension * 4)
        func display(_ linear: Double) -> Double {
            linear <= 0.0031308 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055
        }
        func ramp(_ lo: Double, _ hi: Double, _ x: Double) -> Double {
            let t = min(max((x - lo) / (hi - lo), 0), 1)
            return t * t * (3 - 2 * t)
        }
        for b in 0..<dimension { for g in 0..<dimension { for r in 0..<dimension {
            let red = display(Double(r) / 31), green = display(Double(g) / 31), blue = display(Double(b) / 31)
            let cb = 0.5 - 0.168736 * red - 0.331264 * green + 0.5 * blue
            let cr = 0.5 + 0.5 * red - 0.418688 * green - 0.081312 * blue
            let weight = Float(ramp(0.25, 0.32, cb) * (1 - ramp(0.53, 0.60, cb))
                * ramp(0.50, 0.55, cr) * (1 - ramp(0.78, 0.86, cr)))
            values.append(contentsOf: [weight, weight, weight, 1])
        } } }
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }()

    /// HSL companion confidence cube. It complements the YCbCr thresholds for
    /// warm low-contrast webcam lighting while remaining a soft mask.
    private static let hslSkinCube: Data = {
        let dimension = 32
        var values = [Float]()
        values.reserveCapacity(dimension * dimension * dimension * 4)
        func smooth(_ lo: Double, _ hi: Double, _ value: Double) -> Double {
            let t = min(max((value - lo) / max(hi - lo, 0.0001), 0), 1)
            return t * t * (3 - 2 * t)
        }
        func hueDistance(_ a: Double, _ b: Double) -> Double {
            let distance = abs(a - b)
            return min(distance, 1 - distance)
        }
        func hue(_ red: Double, _ green: Double, _ blue: Double) -> Double {
            let maximum = max(red, green, blue)
            let minimum = min(red, green, blue)
            let delta = maximum - minimum
            guard delta > 0.0001 else { return 0 }
            var value: Double
            if maximum == red { value = (green - blue) / delta }
            else if maximum == green { value = 2 + (blue - red) / delta }
            else { value = 4 + (red - green) / delta }
            value /= 6
            return value < 0 ? value + 1 : value
        }
        for b in 0..<dimension { for g in 0..<dimension { for r in 0..<dimension {
            let red = Double(r) / Double(dimension - 1)
            let green = Double(g) / Double(dimension - 1)
            let blue = Double(b) / Double(dimension - 1)
            let maximum = max(red, green, blue)
            let minimum = min(red, green, blue)
            let delta = maximum - minimum
            let lightness = (maximum + minimum) * 0.5
            let saturation = delta < 0.0001 ? 0 : delta / max(0.0001, 1 - abs(2 * lightness - 1))
            let warm = 1 - smooth(0.075, 0.16, hueDistance(hue(red, green, blue), 0.055))
            let saturationWeight = smooth(0.06, 0.18, saturation) * (1 - smooth(0.82, 0.95, saturation))
            let luma = 0.299 * red + 0.587 * green + 0.114 * blue
            let lumaWeight = smooth(0.06, 0.20, luma) * (1 - smooth(0.90, 0.99, luma))
            let confidence = Float(max(0, min(1, warm * saturationWeight * lumaWeight)))
            values.append(contentsOf: [confidence, confidence, confidence, 1])
        } } }
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }()

}
