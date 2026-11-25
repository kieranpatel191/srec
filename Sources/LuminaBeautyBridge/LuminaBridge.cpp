#include "lumina_bridge.h"

#include <CoreFoundation/CoreFoundation.h>
#include <algorithm>
#include <chrono>
#include <cstring>
#include <vector>

namespace {

int ClampByte(int v) {
    return v < 0 ? 0 : (v > 255 ? 255 : v);
}

void InferColorSpace(CVPixelBufferRef src, OSType fmt, int height, int& outMatrix, int& outFullRange) {
    outFullRange = (fmt == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || fmt == kCVPixelFormatType_32BGRA) ? 1 : 0;
    outMatrix = (height >= 720 || fmt == kCVPixelFormatType_32BGRA) ? 709 : 601;

    CFTypeRef matrixAttachment = CVBufferCopyAttachment(src, kCVImageBufferYCbCrMatrixKey, nullptr);
    if (matrixAttachment) {
        if (CFEqual(matrixAttachment, kCVImageBufferYCbCrMatrix_ITU_R_709_2)) {
            outMatrix = 709;
        } else if (CFEqual(matrixAttachment, kCVImageBufferYCbCrMatrix_ITU_R_601_4)) {
            outMatrix = 601;
        }
        CFRelease(matrixAttachment);
    }
}

// Fast BT.709 full-range BGRA <-> I420 conversion for 32BGRA buffers (offline fixtures & editor).
void BgraToI420Bt709Full(
    const uint8_t* bgra,
    int bgraStride,
    int width,
    int height,
    uint8_t* yPlane,
    uint8_t* uPlane,
    uint8_t* vPlane
) {
    for (int y = 0; y < height; ++y) {
        const uint8_t* row = bgra + static_cast<size_t>(y) * bgraStride;
        uint8_t* yOut = yPlane + static_cast<size_t>(y) * width;
        for (int x = 0; x < width; ++x) {
            const int b = row[x * 4 + 0];
            const int g = row[x * 4 + 1];
            const int r = row[x * 4 + 2];
            // BT.709 full range: Y = 0.2126 R + 0.7152 G + 0.0722 B
            yOut[x] = static_cast<uint8_t>(ClampByte((54 * r + 183 * g + 19 * b + 128) >> 8));
        }
    }
    const int halfW = width / 2;
    const int halfH = height / 2;
    for (int cy = 0; cy < halfH; ++cy) {
        const uint8_t* row0 = bgra + static_cast<size_t>(cy * 2) * bgraStride;
        const uint8_t* row1 = bgra + static_cast<size_t>(cy * 2 + 1) * bgraStride;
        uint8_t* uOut = uPlane + static_cast<size_t>(cy) * halfW;
        uint8_t* vOut = vPlane + static_cast<size_t>(cy) * halfW;
        for (int cx = 0; cx < halfW; ++cx) {
            const int x0 = (cx * 2) * 4;
            const int x1 = (cx * 2 + 1) * 4;
            const int b = (row0[x0 + 0] + row0[x1 + 0] + row1[x0 + 0] + row1[x1 + 0] + 2) >> 2;
            const int g = (row0[x0 + 1] + row0[x1 + 1] + row1[x0 + 1] + row1[x1 + 1] + 2) >> 2;
            const int r = (row0[x0 + 2] + row0[x1 + 2] + row1[x0 + 2] + row1[x1 + 2] + 2) >> 2;
            // BT.709 full range Cb/Cr
            uOut[cx] = static_cast<uint8_t>(ClampByte(((-29 * r - 99 * g + 128 * b + 128) >> 8) + 128));
            vOut[cx] = static_cast<uint8_t>(ClampByte(((128 * r - 116 * g - 12 * b + 128) >> 8) + 128));
        }
    }
}

void I420Bt709FullToBgra(
    const uint8_t* yPlane,
    const uint8_t* uPlane,
    const uint8_t* vPlane,
    const uint8_t* srcBgra,
    int srcStride,
    int width,
    int height,
    uint8_t* dstBgra,
    int dstStride
) {
    const int halfW = width / 2;
    for (int y = 0; y < height; ++y) {
        const uint8_t* yRow = yPlane + static_cast<size_t>(y) * width;
        const uint8_t* uRow = uPlane + static_cast<size_t>(y / 2) * halfW;
        const uint8_t* vRow = vPlane + static_cast<size_t>(y / 2) * halfW;
        const uint8_t* srcRow = srcBgra + static_cast<size_t>(y) * srcStride;
        uint8_t* dstRow = dstBgra + static_cast<size_t>(y) * dstStride;
        for (int x = 0; x < width; ++x) {
            const int yy = yRow[x];
            const int cb = static_cast<int>(uRow[x / 2]) - 128;
            const int cr = static_cast<int>(vRow[x / 2]) - 128;
            const int r = ClampByte(yy + ((403 * cr + 128) >> 8));
            const int g = ClampByte(yy - ((48 * cb + 120 * cr + 128) >> 8));
            const int b = ClampByte(yy + ((475 * cb + 128) >> 8));
            dstRow[x * 4 + 0] = static_cast<uint8_t>(b);
            dstRow[x * 4 + 1] = static_cast<uint8_t>(g);
            dstRow[x * 4 + 2] = static_cast<uint8_t>(r);
            dstRow[x * 4 + 3] = srcRow ? srcRow[x * 4 + 3] : 255;
        }
    }
}

thread_local std::vector<uint8_t> tls_i420In;
thread_local std::vector<uint8_t> tls_i420Out;

} // namespace

extern "C" int lumina_bridge_process_pixel_buffer(
    lumina_engine* engine,
    CVPixelBufferRef src,
    CVPixelBufferRef dst,
    LuminaBridgeFrameStats* out_stats
) {
    if (out_stats) {
        std::memset(out_stats, 0, sizeof(LuminaBridgeFrameStats));
    }
    if (!engine || !src || !dst) {
        return 0;
    }

    const auto totalStart = std::chrono::steady_clock::now();
    const OSType srcFmt = CVPixelBufferGetPixelFormatType(src);
    const OSType dstFmt = CVPixelBufferGetPixelFormatType(dst);
    const int width = static_cast<int>(CVPixelBufferGetWidth(src)) & ~1;
    const int height = static_cast<int>(CVPixelBufferGetHeight(src)) & ~1;
    if (srcFmt != dstFmt || width < 16 || height < 16 ||
        static_cast<int>(CVPixelBufferGetWidth(dst)) < width ||
        static_cast<int>(CVPixelBufferGetHeight(dst)) < height) {
        return 0;
    }

    int matrix = 709;
    int fullRange = 0;
    InferColorSpace(src, srcFmt, height, matrix, fullRange);
    lumina_set_color_space(engine, matrix, fullRange);

    if (CVPixelBufferLockBaseAddress(src, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) {
        return 0;
    }
    if (CVPixelBufferLockBaseAddress(dst, 0) != kCVReturnSuccess) {
        CVPixelBufferUnlockBaseAddress(src, kCVPixelBufferLock_ReadOnly);
        return 0;
    }

    int ok = 0;
    if (srcFmt == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
        srcFmt == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
        const auto* srcY = static_cast<const uint8_t*>(CVPixelBufferGetBaseAddressOfPlane(src, 0));
        const auto* srcUV = static_cast<const uint8_t*>(CVPixelBufferGetBaseAddressOfPlane(src, 1));
        auto* dstY = static_cast<uint8_t*>(CVPixelBufferGetBaseAddressOfPlane(dst, 0));
        auto* dstUV = static_cast<uint8_t*>(CVPixelBufferGetBaseAddressOfPlane(dst, 1));
        const int srcYStride = static_cast<int>(CVPixelBufferGetBytesPerRowOfPlane(src, 0));
        const int srcUVStride = static_cast<int>(CVPixelBufferGetBytesPerRowOfPlane(src, 1));
        const int dstYStride = static_cast<int>(CVPixelBufferGetBytesPerRowOfPlane(dst, 0));
        const int dstUVStride = static_cast<int>(CVPixelBufferGetBytesPerRowOfPlane(dst, 1));
        if (srcY && srcUV && dstY && dstUV) {
            ok = lumina_process_nv12(
                engine,
                width,
                height,
                srcY,
                srcYStride,
                srcUV,
                srcUVStride,
                dstY,
                dstYStride,
                dstUV,
                dstUVStride
            );
        }
    } else if (srcFmt == kCVPixelFormatType_32BGRA) {
        const auto* srcBgra = static_cast<const uint8_t*>(CVPixelBufferGetBaseAddress(src));
        auto* dstBgra = static_cast<uint8_t*>(CVPixelBufferGetBaseAddress(dst));
        const int srcStride = static_cast<int>(CVPixelBufferGetBytesPerRow(src));
        const int dstStride = static_cast<int>(CVPixelBufferGetBytesPerRow(dst));
        if (srcBgra && dstBgra) {
            const size_t ySize = static_cast<size_t>(width) * height;
            const size_t cSize = static_cast<size_t>(width / 2) * (height / 2);
            tls_i420In.resize(ySize + cSize * 2);
            tls_i420Out.resize(ySize + cSize * 2);
            uint8_t* inY = tls_i420In.data();
            uint8_t* inU = inY + ySize;
            uint8_t* inV = inU + cSize;
            BgraToI420Bt709Full(srcBgra, srcStride, width, height, inY, inU, inV);
            ok = lumina_process_i420(engine, width, height, tls_i420In.data(), tls_i420Out.data());
            if (ok) {
                const uint8_t* outY = tls_i420Out.data();
                const uint8_t* outU = outY + ySize;
                const uint8_t* outV = outU + cSize;
                I420Bt709FullToBgra(outY, outU, outV, srcBgra, srcStride, width, height, dstBgra, dstStride);
            }
        }
    }

    CVPixelBufferUnlockBaseAddress(dst, 0);
    CVPixelBufferUnlockBaseAddress(src, kCVPixelBufferLock_ReadOnly);

    if (ok) {
        CVBufferPropagateAttachments(src, dst);
    }

    const auto totalEnd = std::chrono::steady_clock::now();
    if (out_stats) {
        out_stats->succeeded = ok;
        out_stats->face_count = lumina_get_last_face_count(engine);
        out_stats->needed_face = lumina_get_last_need_face(engine);
        out_stats->detector_ready = lumina_is_detector_ready(engine);
        out_stats->segmenter_ready = lumina_is_segmenter_ready(engine);
        out_stats->color_matrix = matrix;
        out_stats->full_range = fullRange;
        out_stats->detect_ms = lumina_get_last_detect_ms(engine);
        out_stats->render_ms = lumina_get_last_render_ms(engine);
        out_stats->total_ms = std::chrono::duration<double, std::milli>(totalEnd - totalStart).count();
    }
    return ok;
}
