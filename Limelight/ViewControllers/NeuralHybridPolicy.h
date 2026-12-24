#ifndef NeuralHybridPolicy_h
#define NeuralHybridPolicy_h
#include <math.h>
#include <stdbool.h>

// The fixed mode keeps its original 100 ms window. Adaptive mode may extend
// confident visual estimates, but never across a lengthy gap or beyond 200 ms.
static inline bool NeuralHybridMayTrackWithLimit(double seed, double last, double frame, double limit) {
    return isfinite(seed) && isfinite(last) && isfinite(frame) && isfinite(limit) &&
           limit>0 && limit<=0.20 && seed>0 && last>=seed && frame>last &&
           frame-last<=0.10 && frame-seed<limit;
}
static inline bool NeuralHybridMayTrack(double seed, double last, double frame) {
    return NeuralHybridMayTrackWithLimit(seed,last,frame,0.10);
}
// This is an experimental display heuristic, not object identity evidence.
static inline double NeuralHybridAdaptiveLimit(double confidence, bool geometryStable, unsigned stableFrames) {
    if (!isfinite(confidence) || confidence<0.65 || confidence>1.0) return 0;
    if (!geometryStable) return 0.075;
    if (confidence<0.80 || stableFrames==0) return 0.10;
    return stableFrames==1 ? 0.15 : 0.20;
}
#endif
