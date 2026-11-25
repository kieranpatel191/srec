#ifndef SREC_LUMINA_BRIDGE_H
#define SREC_LUMINA_BRIDGE_H

#include <CoreVideo/CoreVideo.h>
#include <stdint.h>
#include "lumina/lumina.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct LuminaBridgeFrameStats {
    int succeeded;
    int face_count;
    int needed_face;
    int detector_ready;
    int segmenter_ready;
    int color_matrix;
    int full_range;
    double detect_ms;
    double render_ms;
    double total_ms;
} LuminaBridgeFrameStats;

/**
 * Process a CoreVideo pixel buffer (supports 420v, 420f NV12 and 32BGRA)
 * into a pre-allocated destination CVPixelBuffer of matching dimensions and format.
 * Must be called on the single dedicated thread owning `engine`.
 * @return 1 on success, 0 on failure.
 */
int lumina_bridge_process_pixel_buffer(
    lumina_engine* engine,
    CVPixelBufferRef src,
    CVPixelBufferRef dst,
    LuminaBridgeFrameStats* out_stats
);

#ifdef __cplusplus
}
#endif

#endif /* SREC_LUMINA_BRIDGE_H */
