#ifndef NeuralHybridPolicy_h
#define NeuralHybridPolicy_h
#include <math.h>
#include <stdbool.h>

// A visual estimate must follow a real recent detection in source time.
static inline bool NeuralHybridMayTrack(double seed, double last, double frame) {
    return isfinite(seed) && isfinite(last) && isfinite(frame) &&
           seed>0 && last>=seed && frame>last &&
           frame-last<=0.10 && frame-seed<0.10;
}
#endif
