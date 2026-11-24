import AVFoundation
import CoreImage
import RecorderCore

/// Applies the selected camera look without blocking AVCapture's callback queue.
/// Vision analysis runs in a one-slot worker. The writer callback only reuses
/// the newest mesh result and renders the current frame. If analysis is late,
/// the current frame passes through unchanged rather than stalling capture.
final class CameraBeautyRecordingProcessor: @unchecked Sendable {
    private let settings: CameraBeautySettings
    private let analysisWorker: CameraBeautyAnalysisWorker
    private let lock = NSLock()
    private var pool: CVPixelBufferPool?
    private var poolSize = CGSize.zero
    private lazy var profile = try? CoreImageFrameColorProfile(contract: .sdrDesktop)
    private lazy var context = profile?.makeContext(cacheIntermediates: false)

    init(settings: CameraBeautySettings, provider: CameraBeautyFaceProvider? = nil) {
        self.settings = settings
        self.analysisWorker = CameraBeautyAnalysisWorker(maxResultAge: 0.15, provider: provider)
    }

    func process(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard settings.isEnabled,
              let source = CMSampleBufferGetImageBuffer(sample),
              let profile,
              let context else { return nil }
        let size = CGSize(width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source))
        lock.lock()
        defer { lock.unlock() }
        if pool == nil || poolSize != size {
            pool = nil
            poolSize = size
            let attributes: [String: Any] = [
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess else {
                return nil
            }
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        for key in [kCVImageBufferCleanApertureKey, kCVImageBufferPixelAspectRatioKey] {
            if let value = CVBufferCopyAttachment(source, key, nil) {
                CVBufferSetAttachment(buffer, key, value, .shouldPropagate)
            }
        }
        profile.applyAttachments(to: buffer)
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        analysisWorker.enqueue(sample, time: time)
        let regions = analysisWorker.latestRegions(for: CIImage(cvPixelBuffer: source).extent, time: time)
        let image = CameraBeautyRenderer.apply(
            to: CIImage(cvPixelBuffer: source),
            settings: settings,
            regions: regions
        )
        context.render(
            image,
            to: buffer,
            bounds: CGRect(origin: .zero, size: size),
            colorSpace: profile.outputColorSpace
        )
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: nil,
            imageBuffer: buffer,
            formatDescriptionOut: &format
        ) == noErr, let format else { return nil }
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing) == noErr else { return nil }
        var output: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil,
            imageBuffer: buffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &output
        ) == noErr else { return nil }
        return output
    }
}
