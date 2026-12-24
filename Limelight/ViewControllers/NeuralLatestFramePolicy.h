#ifndef MOONLIGHT_NEURAL_LATEST_FRAME_H
#define MOONLIGHT_NEURAL_LATEST_FRAME_H
#include <stdbool.h>
#include <math.h>

// At most one recent frame may wait, and only if it is newer than the
// last submitted frame. All time values are in the same monotonic clock.
static inline bool NeuralLatestFrameFresh(double now, double source, double lastSubmitted) {
    return isfinite(now) && isfinite(source) && isfinite(lastSubmitted) &&
           source>0 && source>lastSubmitted && source<=now &&
           now-source<=0.030;
}
static inline bool NeuralLatestFrameShouldReplace(double now, double source, double lastSubmitted, double pendingSource) {
    return NeuralLatestFrameFresh(now,source,lastSubmitted) &&
           isfinite(pendingSource) && source>pendingSource;
}
#endif
