#ifndef NEURAL_OVERLAY_MATH_H
#define NEURAL_OVERLAY_MATH_H

#include <math.h>
#include <stdbool.h>

// Vision rectangles use a normalized lower-left origin. Only project a whole
// screen capture onto a full-screen overlay with the same aspect ratio.
typedef struct {
    double x, y, width, height;
} NeuralOverlayRect;

static inline bool NeuralOverlayAspectMatches(double imageWidth, double imageHeight,
                                               double viewWidth, double viewHeight) {
    if (!isfinite(imageWidth) || !isfinite(imageHeight) || !isfinite(viewWidth) || !isfinite(viewHeight) ||
        imageWidth <= 0 || imageHeight <= 0 || viewWidth <= 0 || viewHeight <= 0) return false;
    return fabs((imageWidth / imageHeight) / (viewWidth / viewHeight) - 1.0) <= 0.02;
}

static inline bool NeuralOverlayProject(NeuralOverlayRect normalized, double viewWidth, double viewHeight,
                                        NeuralOverlayRect *projected) {
    if (!projected || !isfinite(viewWidth) || !isfinite(viewHeight) || viewWidth <= 0 || viewHeight <= 0 ||
        !isfinite(normalized.x) || !isfinite(normalized.y) || !isfinite(normalized.width) ||
        !isfinite(normalized.height) || normalized.width <= 0 || normalized.height <= 0) return false;
    double left = fmax(0.0, normalized.x);
    double right = fmin(1.0, normalized.x + normalized.width);
    double bottom = fmax(0.0, normalized.y);
    double top = fmin(1.0, normalized.y + normalized.height);
    if (right <= left || top <= bottom) return false;
    *projected = (NeuralOverlayRect){left * viewWidth, (1.0 - top) * viewHeight,
                                    (right - left) * viewWidth, (top - bottom) * viewHeight};
    return true;
}

#endif
